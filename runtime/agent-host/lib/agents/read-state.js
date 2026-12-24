// Cross-device unified Unread + Pending Approval red-dot state machine.
// Eliminates multi-device read desync: reading/replying or resolving approvals on
// ANY connected client immediately updates and broadcasts zeroed counts everywhere.

import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

export class ReadStateStore {
  #file;
  #writeSeq = 0;
  #writeQueue = Promise.resolve();
  #loaded = false;
  #listeners = new Set();

  /** @type {Map<string, { lastReadSeq: number, latestMessageSeq: number, pendingApprovalIds: Set<string>, revision: number }>} */
  #states = new Map();

  constructor({ dataRoot }) {
    this.#file = join(dataRoot, 'registry', 'read-state.json');
  }

  onChange(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #emit(internalId) {
    const snapshot = this.get(internalId);
    const totalBadge = this.totalBadge();
    for (const listener of this.#listeners) {
      try { listener({ type: 'read.changed', internalId, state: snapshot, totalBadge }); } catch { /* ignore */ }
    }
  }

  #ensure(internalId) {
    let entry = this.#states.get(internalId);
    if (!entry) {
      entry = { lastReadSeq: 0, latestMessageSeq: 0, pendingApprovalIds: new Set(), revision: 0 };
      this.#states.set(internalId, entry);
    }
    return entry;
  }

  async load() {
    if (this.#loaded) return;
    try {
      const raw = JSON.parse(await readFile(this.#file, 'utf8'));
      for (const [id, item] of Object.entries(raw?.conversations ?? {})) {
        this.#states.set(id, {
          lastReadSeq: Number(item?.lastReadSeq) || 0,
          latestMessageSeq: Number(item?.latestMessageSeq) || 0,
          pendingApprovalIds: new Set(Array.isArray(item?.pendingApprovalIds) ? item.pendingApprovalIds : []),
          revision: Number(item?.revision) || 0,
        });
      }
    } catch { /* fresh store */ }
    this.#loaded = true;
  }

  #persist() {
    const op = this.#writeQueue.then(async () => {
      await mkdir(dirname(this.#file), { recursive: true, mode: 0o700 });
      const conversations = {};
      for (const [id, entry] of this.#states.entries()) {
        conversations[id] = {
          lastReadSeq: entry.lastReadSeq,
          latestMessageSeq: entry.latestMessageSeq,
          pendingApprovalIds: [...entry.pendingApprovalIds],
          revision: entry.revision,
        };
      }
      const tmp = `${this.#file}.${process.pid}.${++this.#writeSeq}.tmp`;
      try {
        await writeFile(tmp, JSON.stringify({ version: 1, conversations }, null, 2), { encoding: 'utf8', mode: 0o600 });
        await rename(tmp, this.#file);
      } catch (error) {
        await unlink(tmp).catch(() => {});
        throw error;
      }
    });
    this.#writeQueue = op.catch(() => {});
    return op;
  }

  get(internalId) {
    const entry = this.#states.get(internalId);
    if (!entry) {
      return {
        internalId,
        lastReadSeq: 0,
        latestMessageSeq: 0,
        unreadMessageCount: 0,
        pendingApprovalCount: 0,
        pendingApprovalIds: [],
        badge: 0,
        revision: 0,
      };
    }
    const unreadMessageCount = Math.max(0, entry.latestMessageSeq - entry.lastReadSeq);
    const pendingApprovalCount = entry.pendingApprovalIds.size;
    return {
      internalId,
      lastReadSeq: entry.lastReadSeq,
      latestMessageSeq: entry.latestMessageSeq,
      unreadMessageCount,
      pendingApprovalCount,
      pendingApprovalIds: [...entry.pendingApprovalIds],
      badge: unreadMessageCount + pendingApprovalCount,
      revision: entry.revision,
    };
  }

  all() {
    const result = {};
    for (const id of this.#states.keys()) result[id] = this.get(id);
    return result;
  }

  totalBadge() {
    let sum = 0;
    for (const id of this.#states.keys()) sum += this.get(id).badge;
    return sum;
  }

  async recordIncomingMessage(internalId, { fromSelf = false } = {}) {
    await this.load();
    const entry = this.#ensure(internalId);
    entry.latestMessageSeq += 1;
    if (fromSelf) {
      entry.lastReadSeq = Math.max(entry.lastReadSeq, entry.latestMessageSeq);
    }
    entry.revision += 1;
    await this.#persist();
    this.#emit(internalId);
    return this.get(internalId);
  }

  /**
   * Monotonic watermark update: stale clients cannot regress read state.
   * Note: reading clears unread messages ONLY; pending approvals stay until explicitly settled.
   */
  async markRead(internalId, upToSeq = null) {
    await this.load();
    const entry = this.#ensure(internalId);
    const target = upToSeq === null ? entry.latestMessageSeq : Math.min(entry.latestMessageSeq, Number(upToSeq) || 0);
    if (target <= entry.lastReadSeq) return this.get(internalId);
    entry.lastReadSeq = target;
    entry.revision += 1;
    await this.#persist();
    this.#emit(internalId);
    return this.get(internalId);
  }

  async addPendingApproval(internalId, approvalId) {
    await this.load();
    if (!approvalId) return this.get(internalId);
    const entry = this.#ensure(internalId);
    if (!entry.pendingApprovalIds.has(approvalId)) {
      entry.pendingApprovalIds.add(approvalId);
      entry.revision += 1;
      await this.#persist();
      this.#emit(internalId);
    }
    return this.get(internalId);
  }

  async resolvePendingApproval(internalId, approvalId) {
    await this.load();
    const entry = this.#ensure(internalId);
    if (entry.pendingApprovalIds.delete(approvalId)) {
      entry.revision += 1;
      await this.#persist();
      this.#emit(internalId);
    }
    return this.get(internalId);
  }

  async clearConversation(internalId) {
    await this.load();
    if (this.#states.delete(internalId)) {
      await this.#persist();
      this.#emit(internalId);
    }
  }
}
