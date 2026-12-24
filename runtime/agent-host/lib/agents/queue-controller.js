// Daemon-owned Queued Message Controller for Six-agents-go.
// Guarantees every queued message can be explicitly:
// - `withdraw` (cancel before dispatch, returning text for editing)
// - `inject` (jump the queue via native steer or targeted interrupt, WITHOUT discarding sibling queued items)

import { randomUUID } from 'node:crypto';

export class QueueController {
  /** @type {Map<string, Array<object>>} */
  #queues = new Map();
  /** @type {Map<string, Array<object>>} */
  #failed = new Map();
  /** @type {Map<string, boolean>} */
  #busy = new Map();
  /** @type {Map<string, boolean>} */
  #draining = new Map();
  #listeners = new Set();

  #dispatch;
  #steer;
  #interruptTurn;

  /**
   * @param {object} adapters
   * @param {(internalId: string, item: object) => Promise<void>} adapters.dispatch
   * @param {(internalId: string, item: object) => Promise<boolean>} [adapters.steer] returns true if natively steered
   * @param {(internalId: string) => Promise<void>} [adapters.interruptTurn] stops only the active turn (must NOT clear daemon queue)
   */
  constructor({ dispatch, steer, interruptTurn } = {}) {
    this.#dispatch = dispatch ?? (async () => {});
    this.#steer = steer ?? (async () => false);
    this.#interruptTurn = interruptTurn ?? (async () => {});
  }

  onChange(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #emit(internalId, extra = null) {
    const items = this.list(internalId);
    const failed = this.listFailed(internalId);
    const event = extra ?? { type: 'queue.changed', internalId, items, failed };
    for (const listener of this.#listeners) {
      try { listener(event); } catch { /* ignore */ }
    }
  }

  list(internalId) {
    return (this.#queues.get(internalId) ?? []).map(item => ({ ...item }));
  }

  listFailed(internalId) {
    return (this.#failed.get(internalId) ?? []).map(item => ({ ...item }));
  }

  setBusy(internalId, busy) {
    const wasBusy = Boolean(this.#busy.get(internalId));
    this.#busy.set(internalId, Boolean(busy));
    if (wasBusy && !busy) {
      void this.#drainNext(internalId);
    }
  }

  isBusy(internalId) {
    return Boolean(this.#busy.get(internalId));
  }

  /**
   * Submits a message. Dispatches immediately when idle; otherwise queues it with
   * explicit `inject` / `withdraw` controls.
   */
  async submit(internalId, { text, attachments = [], clientMessageId = null }) {
    const item = {
      msgId: clientMessageId || `q_${randomUUID().slice(0, 12)}`,
      internalId,
      text: String(text ?? ''),
      attachments: Array.isArray(attachments) ? attachments : [],
      state: 'queued',
      createdAt: Date.now(),
    };

    const queue = this.#queues.get(internalId) ?? [];
    if (!this.#queues.has(internalId)) this.#queues.set(internalId, queue);

    if (!this.isBusy(internalId) && queue.length === 0) {
      item.state = 'dispatching';
      this.#busy.set(internalId, true);
      try {
        await this.#dispatch(internalId, item);
        item.state = 'accepted';
        return { ...item, queued: false };
      } catch (error) {
        this.#busy.set(internalId, false);
        throw error;
      }
    }

    queue.push(item);
    this.#emit(internalId);
    return { ...item, queued: true };
  }

  /**
   * Cancels an unsent queued message. Returns 409 if already dispatched.
   */
  withdraw(internalId, msgId) {
    const queue = this.#queues.get(internalId);
    if (!queue) {
      throw Object.assign(new Error(`queued message "${msgId}" not found`), { code: 'not-found', status: 404 });
    }
    const idx = queue.findIndex(item => item.msgId === msgId);
    if (idx === -1) {
      throw Object.assign(new Error(`queued message "${msgId}" not found`), { code: 'not-found', status: 404 });
    }
    const item = queue[idx];
    if (item.state !== 'queued') {
      throw Object.assign(
        new Error(`message "${msgId}" is already ${item.state} and cannot be withdrawn`),
        { code: 'already_dispatched', status: 409 },
      );
    }
    queue.splice(idx, 1);
    item.state = 'withdrawn';
    this.#emit(internalId);
    return { withdrawn: true, item: { ...item } };
  }

  /**
   * Promotes a queued message to execute immediately via native steer or targeted turn interrupt,
   * preserving all other queued sibling items.
   */
  async inject(internalId, msgId) {
    const queue = this.#queues.get(internalId);
    if (!queue) {
      throw Object.assign(new Error(`queued message "${msgId}" not found`), { code: 'not-found', status: 404 });
    }
    const idx = queue.findIndex(item => item.msgId === msgId);
    if (idx === -1) {
      throw Object.assign(new Error(`queued message "${msgId}" not found`), { code: 'not-found', status: 404 });
    }
    const item = queue[idx];
    if (item.state !== 'queued') {
      throw Object.assign(
        new Error(`message "${msgId}" is already ${item.state}`),
        { code: 'already_dispatched', status: 409 },
      );
    }

    item.state = 'injecting';
    this.#emit(internalId);

    // 1. Try native steering if driver supports it
    let steered = false;
    try {
      steered = Boolean(await this.#steer(internalId, item));
    } catch {
      steered = false;
    }
    if (steered) {
      const currentIdx = queue.indexOf(item);
      if (currentIdx !== -1) queue.splice(currentIdx, 1);
      item.state = 'accepted';
      this.#emit(internalId);
      return { injected: true, mode: 'steer', item: { ...item } };
    }

    // 2. Fallback: move item to front of queue, interrupt ONLY active turn, preserve remaining items
    const currentIdx = queue.indexOf(item);
    if (currentIdx > 0) {
      queue.splice(currentIdx, 1);
      queue.unshift(item);
    }
    item.state = 'queued';
    item.priority = true;
    this.#emit(internalId);

    if (this.isBusy(internalId)) {
      await this.#interruptTurn(internalId);
      this.#busy.set(internalId, false);
    }
    const outcome = await this.#drainNext(internalId, { rethrow: true });
    return { injected: true, mode: 'interrupt_and_dispatch', item: outcome ?? { ...item } };
  }

  async #drainNext(internalId, { rethrow = false } = {}) {
    if (this.#draining.get(internalId) || this.isBusy(internalId)) return null;
    const queue = this.#queues.get(internalId);
    if (!queue || queue.length === 0) return null;

    const nextIdx = queue.findIndex(item => item.state === 'queued');
    if (nextIdx === -1) return null;

    this.#draining.set(internalId, true);
    const [item] = queue.splice(nextIdx, 1);
    item.state = 'dispatching';
    this.#busy.set(internalId, true);
    this.#emit(internalId);

    try {
      await this.#dispatch(internalId, item);
      item.state = 'accepted';
      return { ...item };
    } catch (error) {
      item.state = 'refused';
      item.error = error?.message ? String(error.message) : 'dispatch failed';
      item.failedAt = Date.now();
      this.#busy.set(internalId, false);
      const failures = this.#failed.get(internalId) ?? [];
      failures.push({ ...item });
      if (failures.length > 50) failures.splice(0, failures.length - 50);
      this.#failed.set(internalId, failures);
      this.#emit(internalId, { type: 'queue.failed', internalId, item: { ...item }, error: item.error });
      if (rethrow) throw error;
      return { ...item };
    } finally {
      this.#draining.set(internalId, false);
      this.#emit(internalId);
    }
  }

  clearConversation(internalId) {
    this.#queues.delete(internalId);
    this.#failed.delete(internalId);
    this.#busy.delete(internalId);
    this.#draining.delete(internalId);
  }
}
