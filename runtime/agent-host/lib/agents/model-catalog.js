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

const BUILTIN_COMMANDS = {
  dsh: [
    { name: '/compact', description: '压缩当前会话上下文，回收窗口空间', category: 'builtin' },
    { name: '/clear', description: '清空当前上下文并重置状态', category: 'builtin' },
    { name: '/context', description: '查看当前上下文构成与占用详情', category: 'builtin' },
    { name: '/status', description: '查看当前会话、模型与连接状态', category: 'builtin' },
    { name: '/usage', description: '查看当前会话 Token 消耗与缓存命中', category: 'builtin' },
    { name: '/model', description: '查看或切换当前对话使用的模型', category: 'builtin' },
    { name: '/effort', description: '调整推理思考深度（low / medium / high）', category: 'builtin' },
    { name: '/plan', description: '进入只读规划模式，先出方案再执行', category: 'builtin' },
    { name: '/review', description: '对当前工作区改动进行代码审查', category: 'builtin' },
    { name: '/diff', description: '查看当前工作区的未提交代码差异', category: 'builtin' },
    { name: '/memory', description: '查看或更新当前会话/项目记忆', category: 'builtin' },
    { name: '/skills', description: '列出当前已加载的本机 Skills 技能包', category: 'builtin' },
    { name: '/mcp', description: '查看已挂载的 MCP 工具服务状态', category: 'builtin' },
    { name: '/plugins', description: '查看本机 DSH 插件启用状态', category: 'builtin' },
    { name: '/resume', description: '恢复指定历史会话记录', category: 'builtin' },
    { name: '/help', description: '显示全部可用斜杠命令帮助', category: 'builtin' },
  ],
  codex: [
    { name: '/compact', description: '压缩当前线程上下文以释放 Token 空间', category: 'builtin' },
    { name: '/clear', description: '清空当前上下文记录', category: 'builtin' },
    { name: '/status', description: '查看当前 Codex 线程状态与额度信息', category: 'builtin' },
    { name: '/model', description: '查看或切换当前 Codex 模型与推理深度', category: 'builtin' },
    { name: '/review', description: '对当前工作区改动执行自动代码评审', category: 'builtin' },
    { name: '/diff', description: '查看当前 Git 工作区变更 diff', category: 'builtin' },
    { name: '/plan', description: '先生成分步执行计划再动手修改', category: 'builtin' },
    { name: '/init', description: '为当前仓库生成或初始化 AGENTS.md', category: 'builtin' },
    { name: '/permissions', description: '查看或调整沙箱权限与审批策略', category: 'builtin' },
    { name: '/mcp', description: '查看已配置的 MCP 服务列表', category: 'builtin' },
    { name: '/skills', description: '列出可用 Skills 扩展技能', category: 'builtin' },
    { name: '/resume', description: '恢复历史 Codex 会话', category: 'builtin' },
    { name: '/help', description: '显示 Codex CLI 命令帮助', category: 'builtin' },
  ],
  'acp:agy': [
    { name: '/compact', description: '压缩并总结当前对话上下文，释放窗口', category: 'builtin' },
    { name: '/usage', description: '查看 Antigravity 5小时与周额度剩余', category: 'builtin' },
    { name: '/credits', description: '查看 Google AI Credits 余额信息', category: 'builtin' },
    { name: '/plan', description: '复杂任务先制定分步计划再执行', category: 'builtin' },
    { name: '/grill-me', description: '交互式深度访谈对齐架构与设计决策', category: 'builtin' },
    { name: '/goal', description: '开启长周期目标模式，彻底达成目标前不停止', category: 'builtin' },
    { name: '/boost', description: '深度思考、多视角分析与严格验证模式', category: 'builtin' },
    { name: '/teamwork', description: '启动多 Agent 协作团队拆分大任务', category: 'builtin' },
    { name: '/browser', description: '启用浏览器检索与网页交互操作', category: 'builtin' },
    { name: '/schedule', description: '设置定时提醒或周期性巡检任务', category: 'builtin' },
    { name: '/learn', description: '将当前纠正或经验持久化为规则/技能', category: 'builtin' },
    { name: '/model', description: '查看或切换当前 Antigravity 模型', category: 'builtin' },
    { name: '/mcp', description: '查看已连接的 MCP 工具服务', category: 'builtin' },
    { name: '/skills', description: '列出已安装的 Skills 技能', category: 'builtin' },
    { name: '/help', description: '显示 Antigravity 全部斜杠命令', category: 'builtin' },
  ],
};

async function scanSkillsDir(dirPath, sourceTag) {
  const results = [];
  if (!dirPath || !existsSync(dirPath)) return results;
  const entries = await readdir(dirPath, { withFileTypes: true }).catch(() => []);
  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const skillMd = join(dirPath, entry.name, 'SKILL.md');
    if (!existsSync(skillMd)) continue;
    const raw = await readTextSafe(skillMd);
    const nameMatch = /^name:\s*["']?([^"'\r\n]+)["']?/m.exec(raw);
    const descMatch = /^description:\s*(?:>-?\s*\r?\n\s*)?["']?([^"'\r\n]+)["']?/m.exec(raw);
    const skillName = (nameMatch?.[1] ?? entry.name).trim();
    const desc = (descMatch?.[1] ?? `本地技能 (${sourceTag})`).trim();
    results.push({
      name: `/${skillName}`,
      description: desc.length > 96 ? `${desc.slice(0, 95)}…` : desc,
      category: 'skill',
      source: sourceTag,
    });
  }
  return results;
}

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

  async listCommandsForSession(session) {
    const backend = String(session?.backend ?? 'dsh');
    const builtins = BUILTIN_COMMANDS[backend] ?? BUILTIN_COMMANDS.dsh;
    const skillDirs = [
      [join(this.home, '.agents', 'skills'), '全局 Skills'],
    ];
    if (backend === 'dsh') {
      skillDirs.push([join(process.env.DSH_HOME?.trim() || join(this.home, '.dsh'), 'skills'), 'DSH Skills']);
    } else if (backend === 'codex') {
      skillDirs.push([join(this.home, '.codex', 'skills'), 'Codex Skills']);
    } else if (backend === 'acp:agy') {
      skillDirs.push([join(this.home, '.gemini', 'antigravity-cli', 'builtin', 'skills'), 'AGY 内置 Skills']);
    }
    if (session?.workspacePath) {
      skillDirs.push([join(session.workspacePath, '.agents', 'skills'), '工作区 Skills']);
    }

    const scannedLists = await Promise.all(skillDirs.map(([dir, tag]) => scanSkillsDir(dir, tag)));
    const seen = new Set(builtins.map(c => c.name.toLowerCase()));
    const merged = [...builtins];
    for (const list of scannedLists) {
      for (const item of list) {
        const key = item.name.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        merged.push(item);
      }
    }
    return merged;
  }

  async inferWindowLimitTokens(backend, model) {
    const m = String(model ?? '').toLowerCase();
    if (backend === 'codex') {
      const cache = await readJsonSafe(join(this.home, '.codex', 'models_cache.json'));
      const rawModels = Array.isArray(cache?.models) ? cache.models : [];
      const hit = rawModels.find(x => String(x?.slug ?? x?.id ?? '').toLowerCase() === m) ?? rawModels[0];
      const cw = Number(hit?.context_window);
      if (Number.isFinite(cw) && cw > 0) return cw;
      return 272000;
    }
    if (backend === 'acp:agy') {
      return 1000000;
    }
    if (m.includes('v4.1') || m.includes('v4') || m.includes('kimi') || m.includes('doubao') || m.includes('glm')) {
      return 1000000;
    }
    return 128000;
  }
}
