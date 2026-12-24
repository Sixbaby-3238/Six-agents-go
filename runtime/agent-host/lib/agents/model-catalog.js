// Auto-detects available models, thinking efforts, and host directories for DSH, Codex, and Antigravity.
// Reads ONLY non-secret local caches/configs (`~/.codex/models_cache.json`, `~/.codex/config.toml`,
// `~/.dsh/storages/session_projcache`, `~/.gemini/antigravity-cli/settings.json`) and never calls LLM APIs.

import { existsSync } from 'node:fs';
import { readdir, readFile, stat } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';

const DEFAULT_EFFORTS = [
  { id: 'default', label: '默认' },
  { id: 'low', label: '低' },
  { id: 'medium', label: '中' },
  { id: 'high', label: '高' },
];

const EFFORT_LABELS = {
  default: '默认',
  none: '关闭',
  low: '低',
  medium: '中',
  high: '高',
  xhigh: '极高',
  max: '最大',
  ultra: 'Ultra',
  persistent: '持续',
};

const DSH_FALLBACK_MODELS = [
  { id: 'deepseek-flash', label: 'DeepSeek Flash (官号默认)' },
  { id: 'deepseek-v4.1-flash', label: 'DeepSeek V4.1 Flash' },
  { id: 'deepseek-v4.1-flash-economy', label: 'DeepSeek V4.1 Flash Economy' },
  { id: 'deepseek-v4-flash', label: 'DeepSeek V4 Flash' },
  { id: 'deepseek-v4-pro', label: 'DeepSeek V4 Pro' },
  { id: 'glm-5.3', label: 'GLM-5.3' },
  { id: 'glm-5.3-flash', label: 'GLM-5.3 Flash' },
  { id: 'kimi-k3', label: 'Kimi K3' },
  { id: 'doubao-seed-2.1-pro', label: 'Doubao Seed 2.1 Pro' },
];

const CODEX_FALLBACK_MODELS = [
  { id: 'gpt-6.3-astra', label: 'GPT-6.3-Astra' },
  { id: 'gpt-6.2-astra', label: 'GPT-6.2-Astra' },
  { id: 'gpt-6.2-sol', label: 'GPT-6.2-Sol' },
  { id: 'gpt-6.1-terra', label: 'GPT-6.1 Terra' },
  { id: 'gpt-6.1-sol', label: 'GPT-6.1-Sol' },
  { id: 'gpt-6-astra', label: 'GPT-6-Astra' },
  { id: 'gpt-6-sol', label: 'GPT-6-Sol' },
  { id: 'gpt-6-luna', label: 'GPT-6-Luna' },
];

const AGY_FALLBACK_MODELS = [
  { id: 'Gemini Neon (High)', label: 'Gemini Neon (High)' },
  { id: 'Gemini Neon (Medium)', label: 'Gemini Neon (Medium)' },
  { id: 'Gemini Neon (Low)', label: 'Gemini Neon (Low)' },
  { id: 'Gemini Neon (XHigh)', label: 'Gemini Neon (XHigh)' },
  { id: 'Gemini Carbon (High)', label: 'Gemini Carbon (High)' },
  { id: 'Gemini Carbon (Medium)', label: 'Gemini Carbon (Medium)' },
  { id: 'Gemini Hydrogen (High)', label: 'Gemini Hydrogen (High)' },
  { id: 'Gemini Hydrogen (Medium)', label: 'Gemini Hydrogen (Medium)' },
  { id: 'Orchestrator (Neon)', label: 'Orchestrator (Neon)' },
];

async function readJsonSafe(filePath) {
  try {
    return JSON.parse(await readFile(filePath, 'utf8'));
  } catch {
    return null;
  }
}

async function readTextSafe(filePath) {
  try {
    return await readFile(filePath, 'utf8');
  } catch {
    return '';
  }
}

function normalizeEffortList(rawEfforts, fallback = DEFAULT_EFFORTS) {
  if (!Array.isArray(rawEfforts) || rawEfforts.length === 0) return fallback;
  const out = [{ id: 'default', label: '默认' }];
  const seen = new Set(['default']);
  for (const item of rawEfforts) {
    const id = typeof item === 'string' ? item.trim() : String(item?.effort ?? item?.id ?? '').trim();
    if (!id || seen.has(id)) continue;
    seen.add(id);
    out.push({ id, label: EFFORT_LABELS[id] ?? id });
  }
  return out;
}

function dedupeModels(list) {
  const out = [];
  const seen = new Set();
  for (const m of list) {
    const id = String(m?.id ?? '').trim();
    if (!id || seen.has(id)) continue;
    seen.add(id);
    out.push({
      id,
      label: String(m?.label ?? id).trim() || id,
      provider: m?.provider ?? null,
      detected: Boolean(m?.detected),
      efforts: m?.efforts ?? null,
    });
  }
  return out;
}

async function detectCodexCatalog(home) {
  const codexDir = join(home, '.codex');
  const cache = await readJsonSafe(join(codexDir, 'models_cache.json'));
  const toml = await readTextSafe(join(codexDir, 'config.toml'));
  const defaultMatch = /^\s*model\s*=\s*"([^"]+)"/m.exec(toml);
  const defaultModel = defaultMatch?.[1]?.trim() || null;

  const detected = [];
  const rawModels = Array.isArray(cache?.models) ? cache.models : [];
  for (const m of rawModels) {
    if (!m || typeof m !== 'object') continue;
    if (m.visibility && m.visibility !== 'list' && m.visibility !== 'visible') continue;
    const id = String(m.slug ?? m.id ?? '').trim();
    if (!id) continue;
    const label = String(m.display_name ?? m.name ?? id).trim() || id;
    const efforts = normalizeEffortList(m.supported_reasoning_levels, [
      ...DEFAULT_EFFORTS,
      { id: 'xhigh', label: '极高' },
    ]);
    detected.push({ id, label, detected: true, efforts });
  }

  const models = dedupeModels([
    ...(defaultModel ? [{ id: defaultModel, label: `${defaultModel} (当前默认)`, detected: true }] : []),
    ...detected,
    ...CODEX_FALLBACK_MODELS.map(m => ({ ...m, detected: false })),
  ]);

  return {
    backend: 'codex',
    label: 'Codex',
    detected: detected.length > 0 || existsSync(codexDir),
    defaultModel,
    efforts: [
      ...DEFAULT_EFFORTS,
      { id: 'xhigh', label: '极高' },
      { id: 'max', label: '最大' },
    ],
    models,
  };
}

async function detectDshCatalog(home) {
  const dshDir = process.env.DSH_HOME?.trim() || join(home, '.dsh');
  const projDir = join(dshDir, 'storages', 'session_projcache', 'sessions');
  const detected = [];
  try {
    const entries = await readdir(projDir);
    for (const name of entries.slice(0, 60)) {
      if (!name.endsWith('.json')) continue;
      const parsed = await readJsonSafe(join(projDir, name));
      const record = parsed?.record && typeof parsed.record === 'object' ? parsed.record : parsed;
      const sel = record?.rows?.modelSelection?.val?.lastUsed;
      if (sel && typeof sel === 'object' && typeof sel.model === 'string' && sel.model.trim()) {
        const provider = typeof sel.provider === 'string' && sel.provider.trim() ? sel.provider.trim() : null;
        const id = sel.model.trim();
        detected.push({
          id,
          label: provider ? `${id} (${provider})` : id,
          provider,
          detected: true,
        });
      }
    }
  } catch { /* no local projcache yet */ }

  const models = dedupeModels([
    ...detected,
    ...DSH_FALLBACK_MODELS.map(m => ({ ...m, detected: false })),
  ]);

  return {
    backend: 'dsh',
    label: 'DSH',
    detected: detected.length > 0 || existsSync(dshDir),
    defaultModel: detected[0]?.id ?? 'deepseek-flash',
    efforts: DEFAULT_EFFORTS,
    models,
  };
}

async function detectAgyCatalog(home) {
  const agyDir = join(home, '.gemini', 'antigravity-cli');
  const settings = await readJsonSafe(join(agyDir, 'settings.json'));
  const defaultModel = typeof settings?.model === 'string' && settings.model.trim() ? settings.model.trim() : null;
  const detected = [];
  if (defaultModel) {
    detected.push({ id: defaultModel, label: `${defaultModel} (当前默认)`, detected: true });
  }

  const models = dedupeModels([
    ...detected,
    ...AGY_FALLBACK_MODELS.map(m => ({ ...m, detected: false })),
  ]);

  return {
    backend: 'acp:agy',
    label: 'Antigravity',
    detected: existsSync(agyDir),
    defaultModel,
    efforts: [
      ...DEFAULT_EFFORTS,
      { id: 'xhigh', label: '极高' },
      { id: 'max', label: '最大' },
    ],
    models,
  };
}

function collectQuickRoots(home, knownWorkspaces = []) {
  const candidates = [];
  const seen = new Set();
  const push = (name, dirPath) => {
    if (!dirPath) return;
    const normalized = resolve(dirPath);
    const key = process.platform === 'win32' ? normalized.toLowerCase() : normalized;
    if (seen.has(key)) return;
    if (!existsSync(normalized)) return;
    seen.add(key);
    candidates.push({ name, path: normalized });
  };

  for (const ws of knownWorkspaces) {
    if (ws && typeof ws.path === 'string' && ws.path.trim()) {
      push(ws.name || ws.path, ws.path.trim());
    }
  }
  push('AI合租房', 'D:\\AI专用空间\\AI合租房');
  push('Six-agents-go', 'D:\\dev\\Six-agents-go');
  push('D:\\dev', 'D:\\dev');
  push('D:\\AI专用空间', 'D:\\AI专用空间');
  push('桌面 (Desktop)', join(home, 'Desktop'));
  push('用户目录 (Home)', home);

  if (process.platform === 'win32') {
    for (const letter of ['C', 'D', 'E', 'F']) {
      push(`${letter}:\\`, `${letter}:\\`);
    }
  } else {
    push('/', '/');
  }
  return candidates;
}

export class ModelCatalogService {
  constructor({ home = homedir() } = {}) {
    this.home = home;
  }

  async detect({ workspaces = [] } = {}) {
    const [dsh, codex, agy] = await Promise.all([
      detectDshCatalog(this.home),
      detectCodexCatalog(this.home),
      detectAgyCatalog(this.home),
    ]);
    return {
      detectedAt: Date.now(),
      engines: {
        dsh,
        codex,
        'acp:agy': agy,
      },
      workspaceSuggestions: collectQuickRoots(this.home, workspaces),
    };
  }

  async listHostDirectories(requestedPath = '', { workspaces = [] } = {}) {
    const quickRoots = collectQuickRoots(this.home, workspaces);
    const trimmed = String(requestedPath || '').trim();

    if (!trimmed) {
      if (process.platform === 'win32') {
        const drives = [];
        for (const letter of ['C', 'D', 'E', 'F', 'G', 'H']) {
          const drivePath = `${letter}:\\`;
          if (existsSync(drivePath)) drives.push({ name: drivePath, path: drivePath });
        }
        return { path: '', parent: null, dirs: drives, quickRoots };
      }
      return this.listHostDirectories(this.home, { workspaces });
    }

    const target = resolve(trimmed);
    let info;
    try {
      info = await stat(target);
    } catch {
      throw Object.assign(new Error(`directory not found: ${target}`), { code: 'not-found', status: 404 });
    }
    if (!info.isDirectory()) {
      throw Object.assign(new Error(`not a directory: ${target}`), { code: 'bad-request', status: 400 });
    }

    const entries = await readdir(target, { withFileTypes: true }).catch(() => []);
    const dirs = [];
    for (const entry of entries) {
      if (!entry.isDirectory()) continue;
      if (entry.name === '$RECYCLE.BIN' || entry.name === 'System Volume Information') continue;
      dirs.push({ name: entry.name, path: join(target, entry.name) });
    }
    dirs.sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }));

    const parentCandidate = dirname(target);
    const parent = parentCandidate === target ? '' : parentCandidate;
    return { path: target, parent, dirs, quickRoots };
  }
}
