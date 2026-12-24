// Driver-level Antigravity quota reader (`agy usage --json`).
// Runs the official local `agy` CLI with short caching, in-flight coalescing,
// and honest `null` fallback on timeout/unsupported output.

import { execFile } from 'node:child_process';

export class AgyUsageReader {
  #command;
  #cacheMs;
  #timeoutMs;
  #runner;
  #cached = null;
  #inflight = null;

  constructor({ command = 'agy', cacheMs = 30_000, timeoutMs = 8_000, runner = null } = {}) {
    this.#command = command;
    this.#cacheMs = cacheMs;
    this.#timeoutMs = timeoutMs;
    this.#runner = runner;
  }

  async read({ force = false } = {}) {
    const now = Date.now();
    if (!force && this.#cached && now - this.#cached.fetchedAt < this.#cacheMs) {
      return this.#cached;
    }
    if (this.#inflight) return this.#inflight;

    this.#inflight = this.#fetch()
      .then(result => {
        this.#cached = result;
        return result;
      })
      .finally(() => {
        this.#inflight = null;
      });
    return this.#inflight;
  }

  async #fetch() {
    const fetchedAt = Date.now();
    try {
      const stdout = this.#runner
        ? await this.#runner()
        : await new Promise((resolve, reject) => {
            execFile(
              this.#command,
              ['usage', '--json'],
              { timeout: this.#timeoutMs, windowsHide: true, encoding: 'utf8' },
              (err, out) => (err ? reject(err) : resolve(out)),
            );
          });
      const parsed = JSON.parse(String(stdout ?? '').trim());
      return { ok: true, fetchedAt, data: parsed, error: null };
    } catch (error) {
      return {
        ok: false,
        fetchedAt,
        data: null,
        error: error?.code || error?.message || 'agy_usage_unavailable',
      };
    }
  }
}
