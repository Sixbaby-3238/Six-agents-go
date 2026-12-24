// Lightweight Backend Plugin & MCP Admin for Six-agents-go.
// Replaces the 34,000-line heavy frontend plugin ecosystem (workshop / islands / canvas / slots)
// with a minimal, safe backend config adapter:
// - List installed DSH plugins & toggle enabled/disabled
// - Read & update MCP server list using strict public projections (redacting secrets in env, args, URLs)
// - Keeps credential-bearing plugin configs strictly server-side (never projected back to thin clients)
// - ZERO arbitrary command execution, ZERO frontend WebView slots, ZERO marketplace.

import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

const SECRET_KEY_PATTERN = /key|token|secret|password|passwd|auth|credential|cookie|bearer|private|cert/i;
const SECRET_VALUE_PATTERN = /^(?:sk-[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_]{16,}|Bearer\s+\S+|AIza[0-9A-Za-z_-]{20,})$/i;
const SECRET_ARG_FLAG = /^--?(?:api[-_]?key|token|secret|password|auth[-_]?token|bearer)(?:=(.*))?$/i;

function redactEnv(env) {
  if (!env || typeof env !== 'object') return {};
  const out = {};
  for (const [k, v] of Object.entries(env)) {
    const strVal = String(v ?? '');
    if ((SECRET_KEY_PATTERN.test(k) || SECRET_VALUE_PATTERN.test(strVal.trim())) && strVal) {
      out[k] = '<redacted>';
    } else {
      out[k] = strVal;
    }
  }
  return out;
}

function redactArgs(args) {
  if (!Array.isArray(args)) return [];
  const out = [];
  let redactNext = false;
  for (const raw of args) {
    const item = String(raw ?? '');
    if (redactNext) {
      out.push('<redacted>');
      redactNext = false;
      continue;
    }
    const flagMatch = SECRET_ARG_FLAG.exec(item);
    if (flagMatch) {
      if (flagMatch[1] !== undefined) {
        out.push(`${item.slice(0, item.indexOf('='))}=<redacted>`);
      } else {
        out.push(item);
        redactNext = true;
      }
      continue;
    }
    out.push(SECRET_VALUE_PATTERN.test(item.trim()) ? '<redacted>' : item);
  }
  return out;
}

function redactUrl(rawUrl) {
  if (!rawUrl || typeof rawUrl !== 'string') return null;
  try {
    const parsed = new URL(rawUrl);
    if (parsed.username) parsed.username = '<redacted>';
    if (parsed.password) parsed.password = '<redacted>';
    for (const [k, v] of parsed.searchParams.entries()) {
      if (SECRET_KEY_PATTERN.test(k) || SECRET_VALUE_PATTERN.test(v)) {
        parsed.searchParams.set(k, '<redacted>');
      }
    }
    return parsed.toString();
  } catch {
    return rawUrl.replace(/([?&](?:token|key|api_key|secret|auth)=)[^&\s]+/gi, '$1<redacted>');
  }
}

function toPublicPlugin(p) {
  return {
    id: String(p?.id ?? ''),
    name: String(p?.name ?? p?.id ?? ''),
    version: p?.version ? String(p.version) : null,
    enabled: p?.enabled !== false,
    description: typeof p?.description === 'string' ? p.description : '',
    restartRequired: Boolean(p?.restartRequired),
  };
}

function toPublicMcpServer(s) {
  return {
    id: String(s?.id ?? ''),
    name: String(s?.name ?? s?.id ?? ''),
    transport: s?.transport === 'http' ? 'http' : 'stdio',
    command: s?.command ? String(s.command) : null,
    args: redactArgs(s?.args),
    url: redactUrl(s?.url),
    enabled: s?.enabled !== false,
    env: redactEnv(s?.env),
  };
}

function mergeEnvPreservingSecrets(existingEnv = {}, incomingEnv = {}) {
  const merged = {};
  for (const [k, v] of Object.entries(incomingEnv ?? {})) {
    if (v === '<redacted>' && Object.hasOwn(existingEnv, k)) {
      merged[k] = existingEnv[k];
    } else if (v !== undefined && v !== null) {
      merged[k] = String(v);
    }
  }
  return merged;
}

async function atomicWriteJson(filePath, data, seq) {
  await mkdir(dirname(filePath), { recursive: true, mode: 0o700 });
  const tmp = `${filePath}.${process.pid}.${seq}.tmp`;
  try {
    await writeFile(tmp, JSON.stringify(data, null, 2), { encoding: 'utf8', mode: 0o600 });
    await rename(tmp, filePath);
  } catch (error) {
    await unlink(tmp).catch(() => {});
    throw error;
  }
}

export class PluginAdminService {
  #stateFile;
  #adapter;
  #writeSeq = 0;

  constructor({ dataRoot, adapter = null }) {
    this.#stateFile = join(dataRoot, 'registry', 'plugin-admin.json');
    this.#adapter = adapter;
  }

  async #readLocalState() {
    try {
      const parsed = JSON.parse(await readFile(this.#stateFile, 'utf8'));
      return {
        plugins: Array.isArray(parsed?.plugins) ? parsed.plugins : [],
        mcpServers: Array.isArray(parsed?.mcpServers) ? parsed.mcpServers : [],
      };
    } catch {
      return { plugins: [], mcpServers: [] };
    }
  }

  async listPlugins() {
    const items = this.#adapter?.listPlugins
      ? await this.#adapter.listPlugins()
      : (await this.#readLocalState()).plugins;
    return (Array.isArray(items) ? items : []).map(toPublicPlugin);
  }

  async updatePlugin(pluginId, { enabled, config } = {}) {
    if (!pluginId || typeof pluginId !== 'string') {
      throw Object.assign(new Error('pluginId is required'), { code: 'bad-request', status: 400 });
    }
    if (this.#adapter?.updatePlugin) {
      const updated = await this.#adapter.updatePlugin(pluginId, { enabled, config });
      return toPublicPlugin(updated);
    }
    const state = await this.#readLocalState();
    const plugin = state.plugins.find(p => p.id === pluginId);
    if (!plugin) {
      throw Object.assign(new Error(`plugin "${pluginId}" not found`), { code: 'not-found', status: 404 });
    }
    if (typeof enabled === 'boolean') plugin.enabled = enabled;
    if (config && typeof config === 'object' && !Array.isArray(config)) {
      plugin.config = { ...(plugin.config ?? {}), ...config };
    }
    plugin.restartRequired = true;
    await atomicWriteJson(this.#stateFile, state, ++this.#writeSeq);
    // Strict public projection: NEVER return raw server-side plugin config back to clients.
    return toPublicPlugin(plugin);
  }

  async listMcpServers() {
    const items = this.#adapter?.listMcpServers
      ? await this.#adapter.listMcpServers()
      : (await this.#readLocalState()).mcpServers;
    return (Array.isArray(items) ? items : []).map(toPublicMcpServer);
  }

  async putMcpServers(incomingList) {
    if (!Array.isArray(incomingList)) {
      throw Object.assign(new Error('mcpServers must be an array'), { code: 'bad-request', status: 400 });
    }
    if (this.#adapter?.putMcpServers) {
      const saved = await this.#adapter.putMcpServers(incomingList);
      return (Array.isArray(saved) ? saved : []).map(toPublicMcpServer);
    }
    const state = await this.#readLocalState();
    const existingById = new Map(state.mcpServers.map(s => [s.id, s]));
    const next = incomingList.map(item => {
      const id = String(item?.id ?? '').trim();
      if (!id) throw Object.assign(new Error('each MCP server requires an id'), { code: 'bad-request', status: 400 });
      const prev = existingById.get(id);
      return {
        id,
        name: String(item.name ?? id).trim(),
        transport: item.transport === 'http' ? 'http' : 'stdio',
        command: item.command ? String(item.command) : null,
        args: Array.isArray(item.args) ? item.args.map(String) : [],
        url: item.url ? String(item.url) : null,
        enabled: item.enabled !== false,
        env: mergeEnvPreservingSecrets(prev?.env, item.env),
      };
    });
    state.mcpServers = next;
    await atomicWriteJson(this.#stateFile, state, ++this.#writeSeq);
    return next.map(toPublicMcpServer);
  }
}
