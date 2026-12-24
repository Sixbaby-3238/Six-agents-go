// Standalone Headless Six-agents-go Daemon (`startSixDaemon`).
// Strictly decoupled from any GUI window lifecycle (closing PC GUI leaves daemon untouched),
// exposes ONLY the versioned `/api/v1/*` thin-client API & `/api/v1/events` WebSocket,
// supervises managed drivers with zero-orphan process-tree cleanup,
// exposes shared memos to all agents via MemoMcpLender,
// and NEVER initializes or mounts any LLM API proxy gateway.

import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { dirname, join } from 'node:path';
import { createSixV1Router } from './api/v1.js';
import { AgyUsageReader } from './agents/agy-usage.js';
import { buildGenericContextInsight, reduceDshEventsToContextInsight } from './agents/context-insight.js';
import { AgentHub } from './agents/hub.js';
import { InternalRegistry } from './agents/internal-registry.js';
import { ModelCatalogService } from './agents/model-catalog.js';
import { PluginAdminService } from './agents/plugin-admin.js';
import { QueueController } from './agents/queue-controller.js';
import { ReadStateStore } from './agents/read-state.js';
import { createDsh } from './dsh.js';
import { MemoMcpLender } from './memo/mcp-server.js';
import { MemoStore } from './memo/store.js';
import { ProcessSupervisor } from './process/supervisor.js';
import { isForbiddenLlmProxyPath, PairingAuthManager } from './security/pairing.js';
import { acceptUpgrade } from './ws.js';

const WS_MAX_MESSAGE = 256 * 1024;

function createMemoryGroupMessageStore() {
  const map = new Map();
  return {
    list(groupId) {
      return [...(map.get(groupId) ?? [])];
    },
    append(groupId, msg) {
      const list = map.get(groupId) ?? [];
      list.push(msg);
      map.set(groupId, list);
    },
    clear(groupId) {
      map.delete(groupId);
    },
  };
}

async function readOrCreateOwnerToken(dataRoot) {
  const tokenFile = join(dataRoot, 'security', 'owner-token.json');
  try {
    const parsed = JSON.parse(await readFile(tokenFile, 'utf8'));
    if (typeof parsed?.token === 'string' && parsed.token.length >= 32) return parsed.token;
  } catch { /* generate fresh token */ }
  const token = randomBytes(32).toString('base64url');
  await mkdir(dirname(tokenFile), { recursive: true, mode: 0o700 });
  const tmp = `${tokenFile}.${process.pid}.tmp`;
  try {
    await writeFile(tmp, JSON.stringify({ version: 1, token, createdAt: Date.now() }, null, 2), { encoding: 'utf8', mode: 0o600 });
    await rename(tmp, tokenFile);
  } catch (error) {
    await unlink(tmp).catch(() => {});
    throw error;
  }
  return token;
}

function extractUpgradeBearer(req) {
  if (typeof req.headers.authorization === 'string' && req.headers.authorization.startsWith('Bearer ')) {
    return req.headers.authorization;
  }
  return '';
}

function rejectUpgrade(socket, status, text) {
  if (!socket.destroyed) {
    socket.end(`HTTP/1.1 ${status} ${text}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  }
}

export async function startSixDaemon({
  host = '127.0.0.1',
  port = 0,
  dataRoot,
  ownerToken = null,
  driverOps = {},
  queueAdapters = {},
  pluginAdapter = null,
  agyUsageRunner = null,
  enableLiveAdapters = false,
  logger = null,
} = {}) {
  if (!dataRoot) throw new Error('dataRoot is required for startSixDaemon');
  await mkdir(dataRoot, { recursive: true, mode: 0o700 });

  const resolvedOwnerToken = ownerToken || await readOrCreateOwnerToken(dataRoot);
  const registry = new InternalRegistry({ dataRoot });
  const readState = new ReadStateStore({ dataRoot });
  const memos = new MemoStore({ dataRoot });
  const memoMcp = new MemoMcpLender(memos, dataRoot);
  const pluginAdmin = new PluginAdminService({ dataRoot, adapter: pluginAdapter });
  const agyUsage = new AgyUsageReader({ runner: agyUsageRunner });
  const modelCatalog = new ModelCatalogService();
  const groupMessageStore = createMemoryGroupMessageStore();

  let router = null;
  const supervisor = new ProcessSupervisor({
    onHealthChange(entry) {
      router?.publishEvent('driver.health', entry.id, entry);
    },
  });

  // Optional live official CLI adapters (`dsh`, `codex`, `acp:agy`), with legacy LLM proxy gateway strictly disabled
  // and anti-hijack enabled unconditionally.
  let liveHub = null;
  let liveDsh = null;
  let liveDriverOps = {};
  let liveQueueAdapters = {};
  if (enableLiveAdapters) {
    liveDsh = createDsh({ dataRoot });
    liveHub = new AgentHub({
      dataRoot,
      logger: logger ?? undefined,
      disableGateway: true,
      antiHijack: true,
      mcpLenders: [memoMcp],
    });
    supervisor.registerDriver('dsh', {
      label: 'DSH',
      start: () => liveDsh.start(),
      stop: () => liveDsh.stop(),
      status: () => liveDsh.status(),
    });
    liveDriverOps = {
      async createSession(body) {
        const key = await liveHub.start({
          backendId: body.backend,
          target: { kind: 'create', cwd: body.workspacePath || process.cwd() },
        });
        if (body.model) await liveHub.setModel(key, body.model).catch(() => {});
        if (body.effort) await liveHub.setEffort(key, body.effort).catch(() => {});
        return { nativeHandle: key, model: body.model ?? null, effort: body.effort ?? null };
      },
      async deleteSession(session) {
        if (!session?.nativeHandle) return;
        await liveHub.close?.(session.nativeHandle);
      },
      async answerApproval(approvalId, body) {
        const session = body?.internalId ? registry.getSession(body.internalId) : null;
        if (!session?.nativeHandle) {
          throw Object.assign(new Error('target session handle not found for approval'), { code: 'not-found', status: 404 });
        }
        return liveHub.answerAsk(session.nativeHandle, approvalId, body.answer ?? body);
      },
    };
    liveQueueAdapters = {
      async dispatch(internalId, item) {
        const session = registry.getSession(internalId);
        if (!session?.nativeHandle) {
          throw Object.assign(new Error(`session "${internalId}" has no live native handle`), { code: 'driver_unavailable', status: 503 });
        }
        await liveHub.submit(session.nativeHandle, { text: item.text, clientMessageId: item.msgId }, 'followup');
      },
      async interruptTurn(internalId) {
        const session = registry.getSession(internalId);
        if (session?.nativeHandle) {
          await liveHub.cancel(session.nativeHandle, 'user');
        }
      },
    };
  }

  const queue = new QueueController({ ...liveQueueAdapters, ...queueAdapters });

  const effectiveDriverOps = {
    listDrivers: driverOps.listDrivers ?? (async () => supervisor.refreshHealth()),
    restartDriver: driverOps.restartDriver ?? (async id => supervisor.restartDriver(id)),
    listCommands: async session => modelCatalog.listCommandsForSession(session),
    getContextInsight: async session => {
      const windowLimitTokens = await modelCatalog.inferWindowLimitTokens(session.backend, session.model);
      if (session.backend === 'dsh') {
        const snap = reduceDshEventsToContextInsight({
          sessionInternalId: session.internalId,
          backend: 'dsh',
          events: [],
          windowLimitTokens,
        });
        snap.currentContext.windowLimitTokens = windowLimitTokens;
        return snap;
      }
      return buildGenericContextInsight({
        sessionInternalId: session.internalId,
        backend: session.backend,
        reported: { windowLimitTokens },
      });
    },
    ...liveDriverOps,
    ...driverOps,
  };

  const activeSockets = new Map(); // deviceId -> Set<WsConnection>
  const pairing = new PairingAuthManager({
    dataRoot,
    ownerToken: resolvedOwnerToken,
    onRevoke(deviceId) {
      const sockets = activeSockets.get(deviceId);
      if (sockets) {
        for (const ws of sockets) {
          try { ws.close(4001, 'device revoked'); } catch { /* ignore */ }
        }
        activeSockets.delete(deviceId);
      }
    },
  });

  await Promise.all([registry.load(), readState.load(), pairing.load(), memos.load()]);

  router = createSixV1Router({
    registry,
    readState,
    queue,
    pairing,
    memos,
    pluginAdmin,
    agyUsage,
    modelCatalog,
    driverOps: effectiveDriverOps,
    groupMessageStore,
    requireAdapters: Boolean(enableLiveAdapters),
  });

  const server = createServer((req, res) => {
    const rawPath = String(req.url || '/').split('?', 1)[0];
    // Hard zero-LLM-proxy block on raw path before URL parsing (prevents scheme-relative `//v1/...` tricks)
    if (isForbiddenLlmProxyPath(rawPath)) {
      res.writeHead(403, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
      res.end(JSON.stringify({
        error: {
          code: 'llm_proxy_forbidden',
          message: 'Six-agents-go strictly forbids LLM API proxying and exposes zero generic model endpoints.',
        },
      }));
      return;
    }

    let url;
    try {
      url = new URL(req.url || '/', 'http://localhost');
    } catch {
      res.writeHead(400, { 'content-type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({ error: { code: 'bad-request', message: 'invalid URL' } }));
      return;
    }

    // Hard zero-LLM-proxy block on parsed pathname as well
    if (isForbiddenLlmProxyPath(url.pathname)) {
      res.writeHead(403, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
      res.end(JSON.stringify({
        error: {
          code: 'llm_proxy_forbidden',
          message: 'Six-agents-go strictly forbids LLM API proxying and exposes zero generic model endpoints.',
        },
      }));
      return;
    }

    if (url.pathname === '/health' && req.method === 'GET') {
      res.writeHead(200, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
      res.end(JSON.stringify({ ok: true, service: 'six-agents-daemon' }));
      return;
    }

    void Promise.resolve(router.handle(req, res, url))
      .then(handled => {
        if (!handled && !res.headersSent) {
          res.writeHead(404, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
          res.end(JSON.stringify({ error: { code: 'not-found', message: 'route not found' } }));
        }
      })
      .catch(() => {
        if (!res.headersSent) {
          res.writeHead(500, { 'content-type': 'application/json; charset=utf-8' });
          res.end(JSON.stringify({ error: { code: 'failed', message: 'internal daemon error' } }));
        } else {
          res.destroy();
        }
      });
  });

  // Real-time `/api/v1/events` WebSocket stream with mandatory Bearer auth and revocation drop
  server.on('upgrade', (req, socket, head) => {
    const rawPath = String(req.url || '/').split('?', 1)[0];
    if (isForbiddenLlmProxyPath(rawPath)) {
      return rejectUpgrade(socket, 403, 'Forbidden');
    }
    let url;
    try {
      url = new URL(req.url || '/', 'http://localhost');
    } catch {
      return rejectUpgrade(socket, 400, 'Bad Request');
    }
    if (isForbiddenLlmProxyPath(url.pathname)) {
      return rejectUpgrade(socket, 403, 'Forbidden');
    }
    if (url.pathname !== '/api/v1/events') {
      return rejectUpgrade(socket, 404, 'Not Found');
    }
    const auth = pairing.authenticateBearer(extractUpgradeBearer(req));
    if (!auth) {
      return rejectUpgrade(socket, 401, 'Unauthorized');
    }
    const ws = acceptUpgrade(req, socket, head, { maxMessage: WS_MAX_MESSAGE });
    if (!ws) return;

    const deviceKey = auth.deviceId ?? 'owner';
    let set = activeSockets.get(deviceKey);
    if (!set) {
      set = new Set();
      activeSockets.set(deviceKey, set);
    }
    set.add(ws);

    const afterSeq = Number(url.searchParams.get('afterSeq') ?? 0) || 0;
    ws.send(JSON.stringify({
      type: 'connected',
      deviceId: auth.deviceId,
      role: auth.role,
      timestamp: Date.now(),
    }));
    for (const ev of router.recentEvents(afterSeq)) {
      ws.send(JSON.stringify(ev));
    }

    const unsubscribe = router.subscribeEvents(ev => {
      if (!ws.closed) ws.send(JSON.stringify(ev));
    });

    ws.on('message', raw => {
      try {
        const msg = JSON.parse(raw);
        if (msg?.type === 'ping') ws.send(JSON.stringify({ type: 'pong', timestamp: Date.now() }));
      } catch { /* ignore malformed client messages */ }
    });

    ws.on('close', () => {
      unsubscribe();
      const bucket = activeSockets.get(deviceKey);
      if (bucket) {
        bucket.delete(ws);
        if (bucket.size === 0) activeSockets.delete(deviceKey);
      }
    });
  });

  server.listen(port, host);
  await once(server, 'listening');
  const addr = server.address();
  const formattedHost = addr.family === 'IPv6' ? `[${addr.address}]` : addr.address;
  const baseUrl = `http://${formattedHost}:${addr.port}`;

  // Publish non-secret daemon location metadata for local PC thin client discovery
  const stateFile = join(dataRoot, 'daemon.json');
  await writeFile(
    stateFile,
    JSON.stringify({ version: 1, pid: process.pid, url: baseUrl, startedAt: Date.now() }, null, 2),
    { encoding: 'utf8', mode: 0o600 },
  );

  let closed = false;
  async function close() {
    if (closed) return;
    closed = true;
    for (const sockets of activeSockets.values()) {
      for (const ws of sockets) {
        try { ws.close(1001, 'daemon shutting down'); } catch { /* ignore */ }
      }
    }
    activeSockets.clear();
    await supervisor.disposeAll().catch(() => {});
    if (liveHub) await liveHub.dispose?.().catch(() => {});
    if (driverOps.disposeAll) {
      await driverOps.disposeAll().catch(() => {});
    }
    await memoMcp.close().catch(() => {});
    await new Promise(resolve => {
      server.close(() => resolve());
      server.closeAllConnections?.();
    });
    await unlink(stateFile).catch(() => {});
  }

  return {
    url: baseUrl,
    port: addr.port,
    ownerToken: resolvedOwnerToken,
    registry,
    readState,
    queue,
    pairing,
    memos,
    memoMcp,
    pluginAdmin,
    agyUsage,
    supervisor,
    router,
    close,
  };
}
