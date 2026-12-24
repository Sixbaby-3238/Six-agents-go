// Authoritative Internal ID Registry for Six-agents-go.
// Single Source of Truth for:
// - Internal Session IDs (`S-0001` ...) mapped to `(hostId, backend, nativeHandle)`
// - Internal Group IDs (`G-0001` ...) with hot-pluggable membership, host constraint, nicknames, history generation
// - Custom directory groups (independent of workspace path)
// - Device display aliases (only affects presentation, never routing identity)
// - Explicit creation (zero implicit blank draft sessions), archive, and deletion tombstones

import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

export const DEFAULT_WORKSPACE_ID = '__default__';
export const DEFAULT_WORKSPACE_LABEL = '默认工作区';

function formatId(prefix, seq) {
  return `${prefix}-${String(seq).padStart(4, '0')}`;
}

function bindingKey(hostId, backend, nativeHandle) {
  return `${hostId}\0${backend}\0${nativeHandle}`;
}

function cleanText(value, maxLen = 120) {
  if (typeof value !== 'string') return '';
  return value.trim().slice(0, maxLen);
}

function normalizeWorkspacePath(value) {
  if (value === null || value === undefined) return null;
  const trimmed = String(value).trim();
  return trimmed ? trimmed : null;
}

async function atomicWriteJson(filePath, data, seq) {
  await mkdir(dirname(filePath), { recursive: true, mode: 0o700 });
  const tmp = `${filePath}.${process.pid}.${seq}.tmp`;
  const payload = JSON.stringify(data, null, 2);
  try {
    await writeFile(tmp, payload, { encoding: 'utf8', mode: 0o600 });
    await rename(tmp, filePath);
  } catch (error) {
    await unlink(tmp).catch(() => {});
    throw error;
  }
}

async function readJsonSafe(filePath, fallback) {
  try {
    const raw = await readFile(filePath, 'utf8');
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : fallback;
  } catch {
    return fallback;
  }
}

export class InternalRegistry {
  #dir;
  #sessionsFile;
  #groupsFile;
  #directoryFile;
  #writeSeq = 0;
  #writeQueue = Promise.resolve();
  #loaded = false;
  #listeners = new Set();

  #nextSessionSeq = 1;
  #nextGroupSeq = 1;
  #nextCustomGroupSeq = 1;

  /** @type {Map<string, object>} */
  #sessions = new Map();
  /** @type {Map<string, string>} */
  #reverseBindings = new Map();
  /** @type {Set<string>} */
  #deletedBindings = new Set();

  /** @type {Map<string, object>} */
  #groups = new Map();
  /** @type {Map<string, object>} */
  #customGroups = new Map();
  /** @type {Map<string, string>} */
  #deviceAliases = new Map();

  constructor({ dataRoot }) {
    this.#dir = join(dataRoot, 'registry');
    this.#sessionsFile = join(this.#dir, 'sessions.json');
    this.#groupsFile = join(this.#dir, 'groups.json');
    this.#directoryFile = join(this.#dir, 'directory.json');
  }

  onChange(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #emit(event) {
    for (const listener of this.#listeners) {
      try { listener(event); } catch { /* listener errors do not corrupt registry */ }
    }
  }

  async load() {
    if (this.#loaded) return;
    const [sessionsDoc, groupsDoc, dirDoc] = await Promise.all([
      readJsonSafe(this.#sessionsFile, { nextSeq: 1, sessions: [], deletedBindings: [] }),
      readJsonSafe(this.#groupsFile, { nextSeq: 1, groups: [] }),
      readJsonSafe(this.#directoryFile, { nextCustomGroupSeq: 1, customGroups: [], deviceAliases: {} }),
    ]);

    this.#nextSessionSeq = Math.max(1, Number(sessionsDoc.nextSeq) || 1);
    this.#sessions.clear();
    this.#reverseBindings.clear();
    for (const item of Array.isArray(sessionsDoc.sessions) ? sessionsDoc.sessions : []) {
      if (!item?.internalId) continue;
      this.#sessions.set(item.internalId, item);
      if (item.hostId && item.backend && item.nativeHandle) {
        this.#reverseBindings.set(bindingKey(item.hostId, item.backend, item.nativeHandle), item.internalId);
      }
      const num = Number(String(item.internalId).split('-')[1]);
      if (Number.isInteger(num) && num >= this.#nextSessionSeq) this.#nextSessionSeq = num + 1;
    }
    this.#deletedBindings = new Set(Array.isArray(sessionsDoc.deletedBindings) ? sessionsDoc.deletedBindings : []);

    this.#nextGroupSeq = Math.max(1, Number(groupsDoc.nextSeq) || 1);
    this.#groups.clear();
    for (const group of Array.isArray(groupsDoc.groups) ? groupsDoc.groups : []) {
      if (!group?.internalId) continue;
      this.#groups.set(group.internalId, group);
      const num = Number(String(group.internalId).split('-')[1]);
      if (Number.isInteger(num) && num >= this.#nextGroupSeq) this.#nextGroupSeq = num + 1;
    }

    this.#nextCustomGroupSeq = Math.max(1, Number(dirDoc.nextCustomGroupSeq) || 1);
    this.#customGroups.clear();
    for (const cg of Array.isArray(dirDoc.customGroups) ? dirDoc.customGroups : []) {
      if (!cg?.id) continue;
      this.#customGroups.set(cg.id, cg);
      const num = Number(String(cg.id).split('_')[1]);
      if (Number.isInteger(num) && num >= this.#nextCustomGroupSeq) this.#nextCustomGroupSeq = num + 1;
    }

    this.#deviceAliases.clear();
    if (dirDoc.deviceAliases && typeof dirDoc.deviceAliases === 'object') {
      for (const [devId, alias] of Object.entries(dirDoc.deviceAliases)) {
        if (typeof alias === 'string' && alias.trim()) this.#deviceAliases.set(devId, alias.trim());
      }
    }

    this.#loaded = true;
  }

  #persist(target) {
    const op = this.#writeQueue.then(async () => {
      if (target === 'sessions' || target === 'all') {
        await atomicWriteJson(this.#sessionsFile, {
          version: 1,
          nextSeq: this.#nextSessionSeq,
          sessions: [...this.#sessions.values()],
          deletedBindings: [...this.#deletedBindings],
        }, ++this.#writeSeq);
      }
      if (target === 'groups' || target === 'all') {
        await atomicWriteJson(this.#groupsFile, {
          version: 1,
          nextSeq: this.#nextGroupSeq,
          groups: [...this.#groups.values()],
        }, ++this.#writeSeq);
      }
      if (target === 'directory' || target === 'all') {
        await atomicWriteJson(this.#directoryFile, {
          version: 1,
          nextCustomGroupSeq: this.#nextCustomGroupSeq,
          customGroups: [...this.#customGroups.values()],
          deviceAliases: Object.fromEntries(this.#deviceAliases.entries()),
        }, ++this.#writeSeq);
      }
    });
    this.#writeQueue = op.catch(() => {});
    return op;
  }

  // ---------- Sessions ----------

  getSession(internalId) {
    const s = this.#sessions.get(internalId);
    return s ? { ...s } : null;
  }

  findSessionByNative({ hostId, backend, nativeHandle }) {
    const id = this.#reverseBindings.get(bindingKey(hostId, backend, nativeHandle));
    return id ? this.getSession(id) : null;
  }

  listSessions({ includeArchived = false } = {}) {
    return [...this.#sessions.values()]
      .filter(s => includeArchived || !s.archived)
      .sort((a, b) => (b.updatedAt ?? 0) - (a.updatedAt ?? 0))
      .map(s => ({ ...s }));
  }

  /**
   * Explicitly registers a session (either freshly created via `+ -> 新建会话`
   * or idempotently imported from an existing real conversation).
   */
  async registerSession({
    title,
    hostId = 'local',
    backend,
    nativeHandle,
    model = null,
    effort = null,
    workspacePath = null,
    customGroupId = null,
    connectionState = 'online',
    isImport = false,
  }) {
    await this.load();
    if (!backend || typeof backend !== 'string') throw Object.assign(new Error('backend is required'), { code: 'bad-request' });
    if (!nativeHandle || typeof nativeHandle !== 'string') throw Object.assign(new Error('nativeHandle is required'), { code: 'bad-request' });

    const bKey = bindingKey(hostId, backend, nativeHandle);
    if (isImport && this.#deletedBindings.has(bKey)) return null;

    const existingId = this.#reverseBindings.get(bKey);
    if (existingId) return this.getSession(existingId);

    if (customGroupId && !this.#customGroups.has(customGroupId)) {
      throw Object.assign(new Error(`custom group "${customGroupId}" does not exist`), { code: 'not-found' });
    }

    const now = Date.now();
    const internalId = formatId('S', this.#nextSessionSeq++);
    const record = {
      internalId,
      title: cleanText(title) || internalId,
      hostId,
      backend,
      nativeHandle,
      model: model || null,
      effort: effort || null,
      workspacePath: normalizeWorkspacePath(workspacePath),
      customGroupId: customGroupId || null,
      archived: false,
      connectionState,
      failureCode: null,
      failureReason: null,
      createdAt: now,
      updatedAt: now,
    };

    this.#deletedBindings.delete(bKey);
    this.#sessions.set(internalId, record);
    this.#reverseBindings.set(bKey, internalId);
    await this.#persist('sessions');
    this.#emit({ type: 'session.changed', internalId, session: { ...record } });
    return { ...record };
  }

  async updateSession(internalId, patch = {}) {
    await this.load();
    const current = this.#sessions.get(internalId);
    if (!current) throw Object.assign(new Error(`session "${internalId}" not found`), { code: 'not-found' });

    if (Object.hasOwn(patch, 'title')) {
      const nextTitle = cleanText(patch.title);
      if (!nextTitle) throw Object.assign(new Error('title cannot be empty'), { code: 'bad-request' });
      current.title = nextTitle;
    }
    if (Object.hasOwn(patch, 'customGroupId')) {
      const gid = patch.customGroupId || null;
      if (gid && !this.#customGroups.has(gid)) {
        throw Object.assign(new Error(`custom group "${gid}" not found`), { code: 'not-found' });
      }
      current.customGroupId = gid;
    }
    if (Object.hasOwn(patch, 'workspacePath')) {
      current.workspacePath = normalizeWorkspacePath(patch.workspacePath);
    }
    if (Object.hasOwn(patch, 'model')) current.model = patch.model || null;
    if (Object.hasOwn(patch, 'effort')) current.effort = patch.effort || null;
    if (Object.hasOwn(patch, 'archived')) current.archived = Boolean(patch.archived);
    if (Object.hasOwn(patch, 'connectionState')) current.connectionState = patch.connectionState;
    if (Object.hasOwn(patch, 'failureCode')) current.failureCode = patch.failureCode ?? null;
    if (Object.hasOwn(patch, 'failureReason')) current.failureReason = patch.failureReason ?? null;
    if (Object.hasOwn(patch, 'updatedAt') && Number.isFinite(patch.updatedAt)) {
      current.updatedAt = patch.updatedAt;
    } else {
      current.updatedAt = Date.now();
    }

    await this.#persist('sessions');
    this.#emit({ type: 'session.changed', internalId, session: { ...current } });
    return { ...current };
  }

  /**
   * Explicit user-driven rebind only. Never called automatically on resume error.
   */
  async rebindSessionNativeHandle(internalId, { hostId, backend, nativeHandle }) {
    await this.load();
    const current = this.#sessions.get(internalId);
    if (!current) throw Object.assign(new Error(`session "${internalId}" not found`), { code: 'not-found' });
    const nextHost = hostId ?? current.hostId;
    const nextBackend = backend ?? current.backend;
    if (!nativeHandle || typeof nativeHandle !== 'string') {
      throw Object.assign(new Error('nativeHandle is required for explicit rebind'), { code: 'bad-request' });
    }

    const nextKey = bindingKey(nextHost, nextBackend, nativeHandle);
    const conflict = this.#reverseBindings.get(nextKey);
    if (conflict && conflict !== internalId) {
      throw Object.assign(new Error(`native handle already bound to ${conflict}`), { code: 'conflict' });
    }

    const oldKey = bindingKey(current.hostId, current.backend, current.nativeHandle);
    this.#reverseBindings.delete(oldKey);
    current.hostId = nextHost;
    current.backend = nextBackend;
    current.nativeHandle = nativeHandle;
    current.connectionState = 'online';
    current.failureCode = null;
    current.failureReason = null;
    current.updatedAt = Date.now();
    this.#reverseBindings.set(nextKey, internalId);

    await this.#persist('sessions');
    this.#emit({ type: 'session.changed', internalId, session: { ...current } });
    return { ...current };
  }

  async deleteSession(internalId) {
    await this.load();
    const current = this.#sessions.get(internalId);
    if (!current) throw Object.assign(new Error(`session "${internalId}" not found`), { code: 'not-found' });

    const oldKey = bindingKey(current.hostId, current.backend, current.nativeHandle);
    this.#reverseBindings.delete(oldKey);
    this.#deletedBindings.add(oldKey);
    this.#sessions.delete(internalId);

    // Detach from any groups cleanly; clear host if this session was host.
    let groupsTouched = false;
    for (const group of this.#groups.values()) {
      const beforeLen = group.members.length;
      group.members = group.members.filter(m => m.sessionId !== internalId);
      if (group.members.length !== beforeLen) {
        groupsTouched = true;
        if (group.hostMemberId === internalId) group.hostMemberId = null;
        group.updatedAt = Date.now();
        this.#emit({ type: 'group.changed', internalId: group.internalId, group: structuredClone(group) });
      }
    }

    await this.#persist(groupsTouched ? 'all' : 'sessions');
    this.#emit({ type: 'session.deleted', internalId });
    return { deleted: true, internalId, nativeHandle: current.nativeHandle, backend: current.backend };
  }

  // ---------- Directory Projections (Workspaces & Custom Groups) ----------

  listWorkspaces() {
    const buckets = new Map();
    for (const s of this.listSessions({ includeArchived: false })) {
      const wsId = s.workspacePath ?? DEFAULT_WORKSPACE_ID;
      const label = s.workspacePath ?? DEFAULT_WORKSPACE_LABEL;
      if (!buckets.has(wsId)) {
        buckets.set(wsId, { id: wsId, label, isDefault: s.workspacePath === null, sessions: [] });
      }
      buckets.get(wsId).sessions.push(s);
    }
    return [...buckets.values()].sort((a, b) => {
      if (a.isDefault !== b.isDefault) return a.isDefault ? 1 : -1;
      return a.label.localeCompare(b.label);
    });
  }

  listCustomGroups() {
    return [...this.#customGroups.values()].map(cg => ({ ...cg }));
  }

  async createCustomGroup(name) {
    await this.load();
    const clean = cleanText(name, 60);
    if (!clean) throw Object.assign(new Error('group name is required'), { code: 'bad-request' });
    const id = `cg_${this.#nextCustomGroupSeq++}`;
    const group = { id, name: clean, createdAt: Date.now() };
    this.#customGroups.set(id, group);
    await this.#persist('directory');
    return { ...group };
  }

  async renameCustomGroup(id, name) {
    await this.load();
    const cg = this.#customGroups.get(id);
    if (!cg) throw Object.assign(new Error(`custom group "${id}" not found`), { code: 'not-found' });
    const clean = cleanText(name, 60);
    if (!clean) throw Object.assign(new Error('group name cannot be empty'), { code: 'bad-request' });
    cg.name = clean;
    await this.#persist('directory');
    return { ...cg };
  }

  async deleteCustomGroup(id) {
    await this.load();
    if (!this.#customGroups.has(id)) throw Object.assign(new Error(`custom group "${id}" not found`), { code: 'not-found' });
    this.#customGroups.delete(id);
    let touched = false;
    for (const s of this.#sessions.values()) {
      if (s.customGroupId === id) {
        s.customGroupId = null;
        touched = true;
      }
    }
    await this.#persist(touched ? 'all' : 'directory');
    return { deleted: true, id };
  }

  // ---------- Device Display Aliases ----------

  getDeviceAlias(deviceId) {
    return this.#deviceAliases.get(deviceId) ?? null;
  }

  listDeviceAliases() {
    return Object.fromEntries(this.#deviceAliases.entries());
  }

  async setDeviceAlias(deviceId, displayName) {
    await this.load();
    if (!deviceId || typeof deviceId !== 'string') throw Object.assign(new Error('deviceId is required'), { code: 'bad-request' });
    const clean = cleanText(displayName, 60);
    if (clean) this.#deviceAliases.set(deviceId, clean);
    else this.#deviceAliases.delete(deviceId);
    await this.#persist('directory');
    this.#emit({ type: 'device.changed', deviceId, displayName: clean || null });
    return { deviceId, displayName: clean || null };
  }

  // ---------- Hot-Pluggable Chat Groups ----------

  getGroup(internalId) {
    const g = this.#groups.get(internalId);
    return g ? structuredClone(g) : null;
  }

  listGroups() {
    return [...this.#groups.values()]
      .sort((a, b) => (b.updatedAt ?? 0) - (a.updatedAt ?? 0))
      .map(g => structuredClone(g));
  }

  /**
   * Minimal group creation: ONLY requires a group name; members are hot-plugged later.
   */
  async createGroup({ name, roomId = null }) {
    await this.load();
    const clean = cleanText(name, 80);
    if (!clean) throw Object.assign(new Error('group name is required'), { code: 'bad-request' });
    const now = Date.now();
    const internalId = formatId('G', this.#nextGroupSeq++);
    const group = {
      internalId,
      name: clean,
      roomId: roomId || null,
      members: [], // [{ sessionId: 'S-0001', nickname: '星璃', joinedAt }]
      hostMemberId: null,
      historyGeneration: 1,
      createdAt: now,
      updatedAt: now,
    };
    this.#groups.set(internalId, group);
    await this.#persist('groups');
    this.#emit({ type: 'group.changed', internalId, group: structuredClone(group) });
    return structuredClone(group);
  }

  async inviteGroupMember(groupId, sessionId, { nickname = null } = {}) {
    await this.load();
    const group = this.#groups.get(groupId);
    if (!group) throw Object.assign(new Error(`group "${groupId}" not found`), { code: 'not-found' });
    const session = this.#sessions.get(sessionId);
    if (!session || session.archived) {
      throw Object.assign(new Error(`active session "${sessionId}" not found`), { code: 'not-found' });
    }
    if (group.members.some(m => m.sessionId === sessionId)) {
      return structuredClone(group); // idempotent
    }
    group.members.push({
      sessionId,
      nickname: cleanText(nickname, 40) || session.title,
      joinedAt: Date.now(),
    });
    group.updatedAt = Date.now();
    await this.#persist('groups');
    this.#emit({ type: 'group.changed', internalId: groupId, group: structuredClone(group) });
    return structuredClone(group);
  }

  /**
   * Hot-unplug member: removes from group WITHOUT deleting or archiving the underlying DM session.
   * Automatically clears hostMemberId if the removed member was host.
   */
  async removeGroupMember(groupId, sessionId) {
    await this.load();
    const group = this.#groups.get(groupId);
    if (!group) throw Object.assign(new Error(`group "${groupId}" not found`), { code: 'not-found' });
    const before = group.members.length;
    group.members = group.members.filter(m => m.sessionId !== sessionId);
    if (group.members.length === before) {
      throw Object.assign(new Error(`member "${sessionId}" is not in group "${groupId}"`), { code: 'not-found' });
    }
    if (group.hostMemberId === sessionId) {
      group.hostMemberId = null;
    }
    group.updatedAt = Date.now();
    await this.#persist('groups');
    this.#emit({ type: 'group.changed', internalId: groupId, group: structuredClone(group) });
    return structuredClone(group);
  }

  async updateGroup(groupId, patch = {}) {
    await this.load();
    const group = this.#groups.get(groupId);
    if (!group) throw Object.assign(new Error(`group "${groupId}" not found`), { code: 'not-found' });

    if (Object.hasOwn(patch, 'name')) {
      const clean = cleanText(patch.name, 80);
      if (!clean) throw Object.assign(new Error('group name cannot be empty'), { code: 'bad-request' });
      group.name = clean;
    }

    if (Object.hasOwn(patch, 'hostMemberId')) {
      const nextHost = patch.hostMemberId || null;
      if (nextHost !== null && !group.members.some(m => m.sessionId === nextHost)) {
        throw Object.assign(
          new Error(`host "${nextHost}" must be an existing member of group "${groupId}"`),
          { code: 'bad-request' },
        );
      }
      group.hostMemberId = nextHost;
    }

    if (patch.nicknames && typeof patch.nicknames === 'object') {
      for (const [sid, nick] of Object.entries(patch.nicknames)) {
        const member = group.members.find(m => m.sessionId === sid);
        if (!member) {
          throw Object.assign(new Error(`member "${sid}" is not in group "${groupId}"`), { code: 'not-found' });
        }
        const cleanNick = cleanText(nick, 40);
        if (!cleanNick) throw Object.assign(new Error('nickname cannot be empty'), { code: 'bad-request' });
        member.nickname = cleanNick;
      }
    }

    group.updatedAt = Date.now();
    await this.#persist('groups');
    this.#emit({ type: 'group.changed', internalId: groupId, group: structuredClone(group) });
    return structuredClone(group);
  }

  async clearGroupHistory(groupId) {
    await this.load();
    const group = this.#groups.get(groupId);
    if (!group) throw Object.assign(new Error(`group "${groupId}" not found`), { code: 'not-found' });
    group.historyGeneration = (group.historyGeneration || 1) + 1;
    group.updatedAt = Date.now();
    await this.#persist('groups');
    this.#emit({
      type: 'group.history_cleared',
      internalId: groupId,
      historyGeneration: group.historyGeneration,
      group: structuredClone(group),
    });
    return structuredClone(group);
  }

  async dissolveGroup(groupId) {
    await this.load();
    if (!this.#groups.has(groupId)) throw Object.assign(new Error(`group "${groupId}" not found`), { code: 'not-found' });
    this.#groups.delete(groupId);
    await this.#persist('groups');
    this.#emit({ type: 'group.deleted', internalId: groupId });
    return { dissolved: true, internalId: groupId };
  }
}
