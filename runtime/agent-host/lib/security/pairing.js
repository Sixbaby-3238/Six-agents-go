// QR Device Pairing, High-Entropy Bearer Token Auth, and Zero-LLM-Proxy Compliance Guard.
// Security invariants:
// 1. NEVER trust loopback IP alone (Tailscale Funnel forwards public traffic via 127.0.0.1).
// 2. Store only SHA-256 digests of issued device tokens on disk.
// 3. Pairing codes are short-lived, high-entropy, single-use (atomic claim).
// 4. Explicitly block any generic LLM proxy endpoints (`/v1/chat/completions`, `/v1/messages`, etc.).

import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

const FORBIDDEN_LLM_PROXY_PATHS = [
  /^\/v1\/chat\/completions(?:\/|$)/i,
  /^\/v1\/completions(?:\/|$)/i,
  /^\/v1\/messages(?:\/|$)/i,
  /^\/v1\/responses(?:\/|$)/i,
  /^\/v1\/embeddings(?:\/|$)/i,
  /^\/v1\/models(?:\/|$)/i,
  /^\/openai\/v1\//i,
  /^\/anthropic\/v1\//i,
];

function sha256Hex(value) {
  return createHash('sha256').update(String(value)).digest('hex');
}

function safeEqualHex(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  return timingSafeEqual(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8'));
}

function canonicalizePathname(pathname) {
  let current = String(pathname ?? '');
  for (let i = 0; i < 3; i += 1) {
    try {
      const decoded = decodeURIComponent(current);
      if (decoded === current) break;
      current = decoded;
    } catch {
      break;
    }
  }
  return current.replace(/\/{2,}/g, '/');
}

export function isForbiddenLlmProxyPath(pathname) {
  if (typeof pathname !== 'string') return false;
  const canonical = canonicalizePathname(pathname);
  return FORBIDDEN_LLM_PROXY_PATHS.some(rx => rx.test(pathname) || rx.test(canonical));
}

export class PairingAuthManager {
  #file;
  #ownerTokenHash;
  #writeSeq = 0;
  #writeQueue = Promise.resolve();
  #loaded = false;

  /** @type {Map<string, { codeHash: string, expiresAt: number, endpoint: string|null }>} */
  #pendingCodes = new Map();
  /** @type {Map<string, { deviceId: string, name: string, platform: string, tokenHash: string, createdAt: number, revokedAt: number|null }>} */
  #devices = new Map();
  #onRevoke;

  constructor({ dataRoot, ownerToken, onRevoke } = {}) {
    this.#file = join(dataRoot, 'security', 'paired-devices.json');
    this.#ownerTokenHash = ownerToken ? sha256Hex(ownerToken) : null;
    this.#onRevoke = onRevoke ?? (() => {});
  }

  async load() {
    if (this.#loaded) return;
    try {
      const raw = JSON.parse(await readFile(this.#file, 'utf8'));
      for (const dev of Array.isArray(raw?.devices) ? raw.devices : []) {
        if (dev?.deviceId && dev?.tokenHash) this.#devices.set(dev.deviceId, dev);
      }
    } catch { /* fresh store */ }
    this.#loaded = true;
  }

  #persist() {
    const op = this.#writeQueue.then(async () => {
      await mkdir(dirname(this.#file), { recursive: true, mode: 0o700 });
      const tmp = `${this.#file}.${process.pid}.${++this.#writeSeq}.tmp`;
      try {
        await writeFile(
          tmp,
          JSON.stringify({ version: 1, devices: [...this.#devices.values()] }, null, 2),
          { encoding: 'utf8', mode: 0o600 },
        );
        await rename(tmp, this.#file);
      } catch (error) {
        await unlink(tmp).catch(() => {});
        throw error;
      }
    });
    this.#writeQueue = op.catch(() => {});
    return op;
  }

  #pruneExpiredCodes(now = Date.now()) {
    for (const [id, entry] of this.#pendingCodes.entries()) {
      if (entry.expiresAt <= now) this.#pendingCodes.delete(id);
    }
  }

  /**
   * Creates a short-lived, single-use pairing code for QR display on PC.
   * Caller MUST already be authenticated as local owner.
   */
  createPairingCode({ endpoint = null, ttlMs = 180_000 } = {}) {
    this.#pruneExpiredCodes();
    const code = randomBytes(24).toString('base64url');
    const id = randomBytes(8).toString('hex');
    const numericTtl = Number(ttlMs);
    const boundedTtl = Number.isFinite(numericTtl) ? Math.max(15_000, Math.min(numericTtl, 600_000)) : 180_000;
    const expiresAt = Date.now() + boundedTtl;
    this.#pendingCodes.set(id, { codeHash: sha256Hex(code), expiresAt, endpoint: endpoint || null });
    return {
      pairingId: id,
      code,
      endpoint: endpoint || null,
      expiresAt,
    };
  }

  /**
   * Atomically consumes a single-use pairing code and issues a 32-byte device token once.
   */
  async claimPairingCode({ code, deviceName = 'Android Device', platform = 'android' } = {}) {
    await this.load();
    const now = Date.now();
    this.#pruneExpiredCodes(now);
    if (typeof code !== 'string' || !code.trim()) {
      throw Object.assign(new Error('pairing code is required'), { code: 'unauthorized', status: 401 });
    }
    const candidateHash = sha256Hex(code.trim());
    let matchedId = null;
    for (const [id, entry] of this.#pendingCodes.entries()) {
      if (safeEqualHex(entry.codeHash, candidateHash)) {
        matchedId = id;
        break;
      }
    }
    if (!matchedId) {
      throw Object.assign(new Error('invalid or expired pairing code'), { code: 'unauthorized', status: 401 });
    }
    // Single-use atomic burn
    this.#pendingCodes.delete(matchedId);

    const deviceId = `dev_${randomBytes(8).toString('hex')}`;
    const token = randomBytes(32).toString('base64url');
    const record = {
      deviceId,
      name: String(deviceName || 'Android Device').trim().slice(0, 60),
      platform: String(platform || 'android').trim().slice(0, 30),
      tokenHash: sha256Hex(token),
      createdAt: now,
      revokedAt: null,
    };
    this.#devices.set(deviceId, record);
    await this.#persist();
    return {
      deviceId,
      name: record.name,
      platform: record.platform,
      token, // returned ONCE; only SHA-256 digest is persisted
      createdAt: record.createdAt,
    };
  }

  /**
   * Authenticates an Authorization: Bearer <token> header.
   * Never grants implicit access based on loopback IP.
   */
  authenticateBearer(authHeader) {
    const match = typeof authHeader === 'string' ? authHeader.match(/^Bearer\s+([^\s]+)$/i) : null;
    if (!match) return null;
    const hash = sha256Hex(match[1]);

    if (this.#ownerTokenHash && safeEqualHex(this.#ownerTokenHash, hash)) {
      return { role: 'owner', deviceId: 'local-owner' };
    }
    for (const dev of this.#devices.values()) {
      if (dev.revokedAt !== null) continue;
      if (safeEqualHex(dev.tokenHash, hash)) {
        return { role: 'device', deviceId: dev.deviceId, name: dev.name, platform: dev.platform };
      }
    }
    return null;
  }

  listDevices() {
    return [...this.#devices.values()].map(({ tokenHash: _omit, ...pub }) => ({ ...pub }));
  }

  async revokeDevice(deviceId) {
    await this.load();
    const dev = this.#devices.get(deviceId);
    if (!dev) throw Object.assign(new Error(`device "${deviceId}" not found`), { code: 'not-found', status: 404 });
    const prevRevokedAt = dev.revokedAt;
    if (dev.revokedAt === null) dev.revokedAt = Date.now();
    // Always tear down live connections immediately and idempotently, even before persistence settles.
    try { this.#onRevoke(deviceId); } catch { /* ignore */ }
    try {
      await this.#persist();
    } catch (error) {
      if (prevRevokedAt === null) dev.revokedAt = null;
      throw error;
    }
    return { revoked: true, deviceId };
  }
}
