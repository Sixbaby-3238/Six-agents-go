// Shared Multimodal Memo Store & Agent MCP Tool Kernel for Six-agents-go.
// Storage layout under `<dataRoot>/memos/`:
//   index.json
//   <memoId>/note.json      (canonical structured blocks: text, todo, image, sketch, file, audio)
//   <memoId>/note.md        (auto-generated Markdown projection for fast Agent reading/search)
//   <memoId>/assets/*       (sketches, photos, attachments, recordings + transcripts)
//
// Exposes unified Agent tools:
//   memo_search(query?, category?, limit?)
//   memo_read(memoId)
//   memo_create(title, content, category?)
//   memo_update(memoId, patch)

import { randomBytes } from 'node:crypto';
import { mkdir, readFile, rename, rm, unlink, writeFile } from 'node:fs/promises';
import { basename, dirname, join, resolve } from 'node:path';

function cleanStr(value, maxLen = 200) {
  if (typeof value !== 'string') return '';
  return value.trim().slice(0, maxLen);
}

function normalizeBlock(block, idx) {
  if (!block || typeof block !== 'object') {
    return { id: `b_${idx}`, type: 'text', text: String(block ?? ''), style: null };
  }
  const id = typeof block.id === 'string' && block.id.trim() ? block.id.trim() : `b_${idx}_${randomBytes(3).toString('hex')}`;
  const type = String(block.type || 'text');
  if (type === 'todo') {
    return { id, type: 'todo', text: String(block.text ?? ''), checked: Boolean(block.checked) };
  }
  if (type === 'image' || type === 'sketch' || type === 'file' || type === 'audio') {
    return {
      id,
      type,
      assetName: basename(String(block.assetName ?? '')),
      caption: typeof block.caption === 'string' ? block.caption : '',
      transcript: typeof block.transcript === 'string' ? block.transcript : null,
    };
  }
  const style = block.style && typeof block.style === 'object'
    ? {
        color: typeof block.style.color === 'string' ? block.style.color : null,
        size: typeof block.style.size === 'string' || typeof block.style.size === 'number' ? block.style.size : null,
        bold: Boolean(block.style.bold),
        italic: Boolean(block.style.italic),
      }
    : null;
  return { id, type: 'text', text: String(block.text ?? ''), style };
}

function markdownToBlocks(markdown) {
  const lines = String(markdown ?? '').split(/\r?\n/);
  return lines.map((line, idx) => {
    const todo = /^\s*[-*]\s+\[([ xX])\]\s*(.*)$/.exec(line);
    if (todo) {
      return normalizeBlock({ type: 'todo', checked: todo[1].toLowerCase() === 'x', text: todo[2] }, idx);
    }
    return normalizeBlock({ type: 'text', text: line }, idx);
  });
}

export function renderMemoMarkdown(note, assetsDir) {
  const lines = [`# ${note.title}`, '', `> 分类：${note.category} | 更新时间：${new Date(note.updatedAt).toISOString()}`, ''];
  for (const block of note.blocks) {
    if (block.type === 'todo') {
      lines.push(`- [${block.checked ? 'x' : ' '}] ${block.text}  <!-- id:${block.id} -->`);
    } else if (block.type === 'image' || block.type === 'sketch') {
      const p = assetsDir ? join(assetsDir, block.assetName) : block.assetName;
      lines.push(`![${block.caption || block.type}](${p})`);
    } else if (block.type === 'file') {
      const p = assetsDir ? join(assetsDir, block.assetName) : block.assetName;
      lines.push(`[附件: ${block.caption || block.assetName}](${p})`);
    } else if (block.type === 'audio') {
      const p = assetsDir ? join(assetsDir, block.assetName) : block.assetName;
      lines.push(`[录音: ${block.assetName}](${p})${block.transcript ? `\n> 录音转写：${block.transcript}` : ''}`);
    } else {
      lines.push(block.text);
    }
  }
  return `${lines.join('\n')}\n`;
}

function summarizeMemo(note) {
  const textParts = [];
  let todoTotal = 0;
  let todoDone = 0;
  for (const b of note.blocks) {
    if (b.type === 'todo') {
      todoTotal += 1;
      if (b.checked) todoDone += 1;
      if (b.text) textParts.push(b.text);
    } else if (b.type === 'text' && b.text) {
      textParts.push(b.text);
    } else if (b.type === 'audio' && b.transcript) {
      textParts.push(b.transcript);
    } else if (b.caption || b.assetName) {
      textParts.push(b.caption || b.assetName);
    }
  }
  const snippet = textParts.join(' ').replace(/\s+/g, ' ').trim().slice(0, 120);
  return {
    id: note.id,
    title: note.title,
    category: note.category,
    revision: note.revision,
    createdAt: note.createdAt,
    updatedAt: note.updatedAt,
    snippet,
    todoSummary: { total: todoTotal, done: todoDone },
  };
}

async function atomicWrite(filePath, content, seq) {
  await mkdir(dirname(filePath), { recursive: true, mode: 0o700 });
  const tmp = `${filePath}.${process.pid}.${seq}.tmp`;
  try {
    await writeFile(tmp, content, { encoding: 'utf8', mode: 0o600 });
    await rename(tmp, filePath);
  } catch (error) {
    await unlink(tmp).catch(() => {});
    throw error;
  }
}

export const MEMO_MCP_TOOLS = Object.freeze([
  {
    name: 'memo_search',
    description: 'Search shared user+agent memos by keyword or category (matches text, todos, attachments, and audio transcripts).',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string' },
        category: { type: 'string' },
        limit: { type: 'number' },
      },
    },
  },
  {
    name: 'memo_read',
    description: 'Read a shared memo including text blocks, todo IDs/states, local asset paths, and audio transcripts.',
    inputSchema: {
      type: 'object',
      required: ['memoId'],
      properties: { memoId: { type: 'string' } },
    },
  },
  {
    name: 'memo_create',
    description: 'Create a new shared memo visible immediately to the user and all agents.',
    inputSchema: {
      type: 'object',
      required: ['title'],
      properties: {
        title: { type: 'string' },
        content: { type: 'string' },
        contentMarkdown: { type: 'string' },
        category: { type: 'string' },
      },
    },
  },
  {
    name: 'memo_update',
    description: 'Update an existing shared memo: edit title/category/content, append content, or toggle todo checkboxes by block ID.',
    inputSchema: {
      type: 'object',
      required: ['memoId'],
      properties: {
        memoId: { type: 'string' },
        title: { type: 'string' },
        category: { type: 'string' },
        content: { type: 'string' },
        contentMarkdown: { type: 'string' },
        appendContent: { type: 'string' },
        toggleTodos: { type: 'object' },
        expectedRevision: { type: 'number' },
      },
    },
  },
]);

export class MemoStore {
  #root;
  #indexFile;
  #writeSeq = 0;
  #writeQueue = Promise.resolve();
  #memoLocks = new Map();
  #loaded = false;
  #listeners = new Set();
  /** @type {Map<string, object>} */
  #index = new Map();

  constructor({ dataRoot }) {
    this.#root = join(dataRoot, 'memos');
    this.#indexFile = join(this.#root, 'index.json');
  }

  onChange(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #emit(event) {
    for (const listener of this.#listeners) {
      try { listener(event); } catch { /* ignore */ }
    }
  }

  #memoDir(memoId) {
    if (!/^[a-zA-Z0-9_-]{3,64}$/.test(String(memoId))) {
      throw Object.assign(new Error(`invalid memoId "${memoId}"`), { code: 'bad-request', status: 400 });
    }
    return join(this.#root, memoId);
  }

  async load() {
    if (this.#loaded) return;
    try {
      const doc = JSON.parse(await readFile(this.#indexFile, 'utf8'));
      for (const item of Array.isArray(doc?.memos) ? doc.memos : []) {
        if (item?.id) this.#index.set(item.id, item);
      }
    } catch { /* fresh store */ }
    this.#loaded = true;
  }

  #persistIndex() {
    const op = this.#writeQueue.then(async () => {
      const memos = [...this.#index.values()].sort((a, b) => (b.updatedAt ?? 0) - (a.updatedAt ?? 0));
      await atomicWrite(this.#indexFile, JSON.stringify({ version: 1, memos }, null, 2), ++this.#writeSeq);
    });
    this.#writeQueue = op.catch(() => {});
    return op;
  }

  async #writeNote(note) {
    const dir = this.#memoDir(note.id);
    const assetsDir = join(dir, 'assets');
    await mkdir(assetsDir, { recursive: true, mode: 0o700 });
    const md = renderMemoMarkdown(note, assetsDir);
    await atomicWrite(join(dir, 'note.json'), JSON.stringify(note, null, 2), ++this.#writeSeq);
    await atomicWrite(join(dir, 'note.md'), md, ++this.#writeSeq);
    this.#index.set(note.id, summarizeMemo(note));
    await this.#persistIndex();
  }

  #withMemoLock(memoId, fn) {
    const prev = this.#memoLocks.get(memoId) ?? Promise.resolve();
    const next = prev.catch(() => {}).then(fn);
    const tail = next.catch(() => {});
    this.#memoLocks.set(memoId, tail);
    tail.finally(() => {
      if (this.#memoLocks.get(memoId) === tail) this.#memoLocks.delete(memoId);
    });
    return next;
  }

  async create({ title, blocks = null, content = '', contentMarkdown = null, category = '未分类' } = {}) {
    await this.load();
    const cleanTitle = cleanStr(title, 120) || '未命名笔记';
    const cleanCat = cleanStr(category, 40) || '未分类';
    const now = Date.now();
    const id = `m_${now.toString(36)}_${randomBytes(3).toString('hex')}`;
    const rawContent = typeof contentMarkdown === 'string' ? contentMarkdown : content;
    const normalizedBlocks = Array.isArray(blocks)
      ? blocks.map((b, i) => normalizeBlock(b, i))
      : markdownToBlocks(rawContent);
    const note = {
      id,
      title: cleanTitle,
      category: cleanCat,
      blocks: normalizedBlocks,
      revision: 1,
      createdAt: now,
      updatedAt: now,
    };
    await this.#writeNote(note);
    this.#emit({ type: 'memo.changed', memoId: id, summary: this.#index.get(id) });
    return this.read(id);
  }

  async read(memoId) {
    await this.load();
    const dir = this.#memoDir(memoId);
    let note;
    try {
      note = JSON.parse(await readFile(join(dir, 'note.json'), 'utf8'));
    } catch {
      throw Object.assign(new Error(`memo "${memoId}" not found`), { code: 'not-found', status: 404 });
    }
    const assetsDir = resolve(join(dir, 'assets'));
    return {
      ...note,
      markdown: renderMemoMarkdown(note, assetsDir),
      assetsDir,
    };
  }

  async update(memoId, patch = {}) {
    await this.load();
    return this.#withMemoLock(memoId, async () => {
      const dir = this.#memoDir(memoId);
      let note;
      try {
        note = JSON.parse(await readFile(join(dir, 'note.json'), 'utf8'));
      } catch {
        throw Object.assign(new Error(`memo "${memoId}" not found`), { code: 'not-found', status: 404 });
      }

      if (patch.expectedRevision !== undefined && Number(patch.expectedRevision) !== note.revision) {
        throw Object.assign(
          new Error(`memo revision conflict: expected ${patch.expectedRevision}, current ${note.revision}`),
          { code: 'conflict', status: 409, currentRevision: note.revision },
        );
      }

      if (Object.hasOwn(patch, 'title')) {
        const t = cleanStr(patch.title, 120);
        if (t) note.title = t;
      }
      if (Object.hasOwn(patch, 'category')) {
        const c = cleanStr(patch.category, 40);
        if (c) note.category = c;
      }
      const nextContent = typeof patch.contentMarkdown === 'string' ? patch.contentMarkdown : patch.content;
      if (Array.isArray(patch.blocks)) {
        note.blocks = patch.blocks.map((b, i) => normalizeBlock(b, i));
      } else if (typeof nextContent === 'string') {
        note.blocks = markdownToBlocks(nextContent);
      }
      if (typeof patch.appendContent === 'string' && patch.appendContent) {
        const extra = markdownToBlocks(patch.appendContent);
        note.blocks.push(...extra);
      }
      if (patch.toggleTodos && typeof patch.toggleTodos === 'object') {
        for (const [blockId, checked] of Object.entries(patch.toggleTodos)) {
          const target = note.blocks.find(b => b.id === blockId && b.type === 'todo');
          if (target) target.checked = Boolean(checked);
        }
      }

      note.revision = (note.revision || 1) + 1;
      note.updatedAt = Date.now();
      await this.#writeNote(note);
      this.#emit({ type: 'memo.changed', memoId, summary: this.#index.get(memoId) });
      return this.read(memoId);
    });
  }

  async delete(memoId) {
    await this.load();
    return this.#withMemoLock(memoId, async () => {
      const dir = this.#memoDir(memoId);
      if (!this.#index.has(memoId)) {
        throw Object.assign(new Error(`memo "${memoId}" not found`), { code: 'not-found', status: 404 });
      }
      this.#index.delete(memoId);
      await rm(dir, { recursive: true, force: true });
      await this.#persistIndex();
      this.#emit({ type: 'memo.deleted', memoId });
      return { deleted: true, memoId };
    });
  }

  async saveAsset(memoId, { filename, data, type = 'file', caption = '', transcript = null }) {
    await this.load();
    return this.#withMemoLock(memoId, async () => {
      const dir = this.#memoDir(memoId);
      let note;
      try {
        note = JSON.parse(await readFile(join(dir, 'note.json'), 'utf8'));
      } catch {
        throw Object.assign(new Error(`memo "${memoId}" not found`), { code: 'not-found', status: 404 });
      }
      const safeName = `${Date.now()}_${basename(String(filename || 'asset.bin')).replace(/[^a-zA-Z0-9._-]/g, '_')}`;
      const assetsDir = join(dir, 'assets');
      await mkdir(assetsDir, { recursive: true, mode: 0o700 });
      const buf = Buffer.isBuffer(data) ? data : Buffer.from(data ?? '');
      await writeFile(join(assetsDir, safeName), buf, { mode: 0o600 });
      if (type === 'audio' && typeof transcript === 'string') {
        await writeFile(join(assetsDir, `${safeName}.txt`), transcript, { encoding: 'utf8', mode: 0o600 });
      }
      note.blocks = [
        ...(Array.isArray(note.blocks) ? note.blocks : []),
        normalizeBlock({ type, assetName: safeName, caption, transcript }, (note.blocks ?? []).length),
      ];
      note.revision = (note.revision || 1) + 1;
      note.updatedAt = Date.now();
      await this.#writeNote(note);
      this.#emit({ type: 'memo.changed', memoId, summary: this.#index.get(memoId) });
      return this.read(memoId);
    });
  }

  async search({ query = '', category = null, limit = 50 } = {}) {
    await this.load();
    const q = String(query ?? '').trim().toLowerCase();
    const max = Math.max(1, Math.min(Number(limit) || 50, 200));
    const sorted = [...this.#index.values()].sort((a, b) => (b.updatedAt ?? 0) - (a.updatedAt ?? 0));
    const matches = [];
    for (const summary of sorted) {
      if (category && category !== '全部笔记' && summary.category !== category) continue;
      if (!q) {
        matches.push(summary);
      } else {
        const hay = `${summary.title} ${summary.category} ${summary.snippet}`.toLowerCase();
        if (hay.includes(q)) {
          matches.push(summary);
        } else {
          // Deep search in full note.md (includes audio transcripts and attachment filenames)
          try {
            const md = await readFile(join(this.#memoDir(summary.id), 'note.md'), 'utf8');
            if (md.toLowerCase().includes(q)) matches.push(summary);
          } catch { /* ignore */ }
        }
      }
      if (matches.length >= max) break;
    }
    return matches;
  }

  /**
   * Exact tool descriptors exposed to all connected Agents (DSH / Codex / Antigravity).
   */
  toolDescriptors() {
    return [...MEMO_MCP_TOOLS];
  }

  async executeTool(name, args = {}) {
    switch (name) {
      case 'memo_search': return this.search(args);
      case 'memo_read': return this.read(args.memoId);
      case 'memo_create': return this.create(args);
      case 'memo_update': return this.update(args.memoId, args);
      default:
        throw Object.assign(new Error(`unknown memo tool "${name}"`), { code: 'not-found', status: 404 });
    }
  }
}
