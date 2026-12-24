// Managed Process-Tree Supervisor for Six-agents-go Daemon.
// Guarantees:
// 1. Tracks ONLY child processes spawned by Six-agents-go Daemon (never kills external DSH Desktop).
// 2. Supports single-driver restart without affecting other running drivers.
// 3. On Windows, terminates the entire managed process tree (`taskkill /PID <pid> /T /F`)
//    so quitting from the tray or stopping the daemon leaves ZERO zombie orphans.

import { execFile } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';
import { DRIVER_STATES, DriverHealthRegistry } from './health.js';

const WINDOWS = process.platform === 'win32';
const TASKKILL = WINDOWS ? `${process.env.SystemRoot ?? 'C:\\Windows'}\\System32\\taskkill.exe` : 'taskkill';

export function isPidAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error?.code === 'EPERM';
  }
}

export async function killProcessTree(pid, { graceMs = 2000 } = {}) {
  if (!Number.isInteger(pid) || pid <= 0 || pid === process.pid) return false;
  if (!isPidAlive(pid)) return false;

  if (WINDOWS) {
    const killed = await new Promise(resolve => {
      execFile(TASKKILL, ['/PID', String(pid), '/T', '/F'], { windowsHide: true, timeout: 5000 }, err => resolve(!err));
    });
    if (killed || !isPidAlive(pid)) return true;
  }

  try {
    process.kill(pid, 'SIGTERM');
  } catch {
    return !isPidAlive(pid);
  }
  const deadline = Date.now() + graceMs;
  while (Date.now() < deadline && isPidAlive(pid)) {
    await delay(25);
  }
  if (isPidAlive(pid)) {
    try { process.kill(pid, 'SIGKILL'); } catch { /* ignore */ }
    const hardDeadline = Date.now() + 1000;
    while (Date.now() < hardDeadline && isPidAlive(pid)) {
      await delay(25);
    }
  }
  return !isPidAlive(pid);
}

export class ProcessSupervisor {
  #drivers = new Map(); // id -> { label, start, stop, status, pid, child }
  #ownedPids = new Set();
  #health;
  #disposed = false;
  #onSignal;

  constructor({ health = null, onHealthChange = null } = {}) {
    this.#health = health ?? new DriverHealthRegistry({ onChange: onHealthChange });
  }

  get health() {
    return this.#health;
  }

  /** Register a managed driver controller `{ label, start, stop, status }`. */
  registerDriver(driverId, controller) {
    if (!driverId || typeof driverId !== 'string') throw new Error('driverId is required');
    const record = {
      id: driverId,
      label: controller?.label ?? driverId,
      start: controller?.start ?? null,
      stop: controller?.stop ?? null,
      status: controller?.status ?? null,
      pid: null,
    };
    this.#drivers.set(driverId, record);
    this.#health.register(driverId, { label: record.label, managed: true });
    return this.#health.get(driverId);
  }

  /** Track a raw child process spawned directly by the daemon. */
  trackChild(driverId, child) {
    const pid = child?.pid;
    if (!Number.isInteger(pid) || pid <= 0) return;
    this.#ownedPids.add(pid);
    const rec = this.#drivers.get(driverId);
    if (rec) rec.pid = pid;
    this.#health.update(driverId, { state: DRIVER_STATES.RUNNING, pid, error: null });
    const onExit = (code, signal) => {
      this.#ownedPids.delete(pid);
      if (rec && rec.pid === pid) rec.pid = null;
      if (!this.#disposed) {
        this.#health.update(driverId, {
          state: DRIVER_STATES.OFFLINE,
          pid: null,
          error: code && code !== 0 ? `exited with code ${code}` : (signal ? `killed by ${signal}` : null),
        });
      }
    };
    child.once('exit', onExit);
    child.once('error', err => {
      this.#ownedPids.delete(pid);
      if (rec && rec.pid === pid) rec.pid = null;
      this.#health.update(driverId, { state: DRIVER_STATES.DEGRADED, pid: null, error: err?.message ?? String(err) });
    });
  }

  ownedPids() {
    return [...this.#ownedPids];
  }

  async startDriver(driverId) {
    const rec = this.#drivers.get(driverId);
    if (!rec) throw new Error(`driver "${driverId}" is not registered`);
    this.#health.update(driverId, { state: DRIVER_STATES.STARTING, error: null });
    try {
      const result = rec.start ? await rec.start() : {};
      const pid = Number.isInteger(result?.pid) ? result.pid : rec.pid;
      if (pid && result?.managed !== false) {
        rec.pid = pid;
        this.#ownedPids.add(pid);
      }
      this.#health.update(driverId, { state: DRIVER_STATES.RUNNING, pid: pid ?? null, error: null });
      return this.#health.get(driverId);
    } catch (error) {
      const isAuth = error?.code === 'auth_failed' || /auth/i.test(String(error?.code ?? ''));
      this.#health.update(driverId, {
        state: isAuth ? DRIVER_STATES.AUTH_FAILED : DRIVER_STATES.DEGRADED,
        error: error?.message ?? String(error),
      });
      throw error;
    }
  }

  async stopDriver(driverId) {
    const rec = this.#drivers.get(driverId);
    if (!rec) throw new Error(`driver "${driverId}" is not registered`);
    if (rec.stop) {
      await Promise.resolve(rec.stop()).catch(() => {});
    }
    if (rec.pid && this.#ownedPids.has(rec.pid)) {
      await killProcessTree(rec.pid);
      this.#ownedPids.delete(rec.pid);
      rec.pid = null;
    }
    this.#health.update(driverId, { state: DRIVER_STATES.OFFLINE, pid: null, error: null });
    return this.#health.get(driverId);
  }

  /** Restart a single driver cleanly without touching any sibling driver. */
  async restartDriver(driverId) {
    const rec = this.#drivers.get(driverId);
    if (!rec) throw new Error(`driver "${driverId}" is not registered`);
    await this.stopDriver(driverId);
    this.#health.update(driverId, { incrementRestart: true, state: DRIVER_STATES.STARTING });
    return this.startDriver(driverId);
  }

  async refreshHealth() {
    for (const rec of this.#drivers.values()) {
      if (!rec.status) continue;
      try {
        const st = await rec.status();
        const state = st?.authFailed
          ? DRIVER_STATES.AUTH_FAILED
          : st?.running
            ? DRIVER_STATES.RUNNING
            : DRIVER_STATES.OFFLINE;
        const pid = Number.isInteger(st?.pid) ? st.pid : rec.pid;
        // Health discovery NEVER promotes external/inherited PIDs into #ownedPids termination authority.
        this.#health.update(rec.id, { state, pid: state === DRIVER_STATES.RUNNING ? pid : null, error: st?.error ?? null });
      } catch (error) {
        this.#health.update(rec.id, { state: DRIVER_STATES.DEGRADED, error: error?.message ?? String(error) });
      }
    }
    return this.#health.list();
  }

  installSignalHandlers(onShutdown) {
    if (this.#onSignal) return;
    this.#onSignal = async () => {
      await this.disposeAll();
      if (typeof onShutdown === 'function') await onShutdown();
    };
    process.once('SIGINT', this.#onSignal);
    process.once('SIGTERM', this.#onSignal);
  }

  /** Full cascade shutdown of ALL daemon-managed drivers & tracked child trees. */
  async disposeAll() {
    if (this.#disposed) return;
    this.#disposed = true;
    if (this.#onSignal) {
      process.removeListener('SIGINT', this.#onSignal);
      process.removeListener('SIGTERM', this.#onSignal);
      this.#onSignal = null;
    }
    await Promise.allSettled([...this.#drivers.keys()].map(id => this.stopDriver(id)));
    const remaining = [...this.#ownedPids];
    this.#ownedPids.clear();
    await Promise.allSettled(remaining.map(pid => killProcessTree(pid)));
  }
}
