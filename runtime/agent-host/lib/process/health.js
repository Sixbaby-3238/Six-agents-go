// Unified Driver Health Model for Six-agents-go Daemon & PC Tray.
// Tracks official local CLI drivers (`dsh`, `codex`, `acp:agy`, etc.) without
// touching external unrelated instances.

export const DRIVER_STATES = Object.freeze({
  OFFLINE: 'offline',
  STARTING: 'starting',
  RUNNING: 'running',
  DEGRADED: 'degraded',
  AUTH_FAILED: 'auth_failed',
});

export class DriverHealthRegistry {
  #drivers = new Map();
  #onChange;

  constructor({ onChange } = {}) {
    this.#onChange = typeof onChange === 'function' ? onChange : null;
  }

  register(driverId, { label = driverId, managed = true } = {}) {
    const existing = this.#drivers.get(driverId);
    if (existing) return { ...existing };
    const entry = {
      id: driverId,
      label,
      managed: Boolean(managed),
      state: DRIVER_STATES.OFFLINE,
      pid: null,
      restartCount: 0,
      lastCheckedAt: Date.now(),
      lastTransitionAt: Date.now(),
      error: null,
    };
    this.#drivers.set(driverId, entry);
    return { ...entry };
  }

  update(driverId, patch = {}) {
    const entry = this.#drivers.get(driverId) ?? {
      id: driverId,
      label: patch.label ?? driverId,
      managed: patch.managed ?? true,
      state: DRIVER_STATES.OFFLINE,
      pid: null,
      restartCount: 0,
      lastCheckedAt: Date.now(),
      lastTransitionAt: Date.now(),
      error: null,
    };
    const prevState = entry.state;
    const now = Date.now();
    if (patch.label !== undefined) entry.label = String(patch.label);
    if (patch.managed !== undefined) entry.managed = Boolean(patch.managed);
    if (patch.state !== undefined) entry.state = patch.state;
    if (patch.pid !== undefined) entry.pid = patch.pid;
    if (patch.error !== undefined) entry.error = patch.error ? String(patch.error) : null;
    if (patch.incrementRestart) entry.restartCount += 1;
    entry.lastCheckedAt = now;
    if (entry.state !== prevState) entry.lastTransitionAt = now;
    this.#drivers.set(driverId, entry);
    if (this.#onChange) this.#onChange({ ...entry });
    return { ...entry };
  }

  get(driverId) {
    const entry = this.#drivers.get(driverId);
    return entry ? { ...entry } : null;
  }

  list() {
    return [...this.#drivers.values()].map(entry => ({ ...entry }));
  }
}
