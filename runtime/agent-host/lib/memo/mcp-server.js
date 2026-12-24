// Loopback MCP lender for Six-agents-go shared memos.
// Follows the same private token-file pattern as PeerServer so all agents (DSH / Codex / Antigravity)
// receive `memo_search`, `memo_read`, `memo_create`, `memo_update` via `AgentHub({ mcpLenders })`.

import { randomBytes } from 'node:crypto';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const MEMO_MCP_SCRIPT = fileURLToPath(new URL('./memo-mcp.js', import.meta.url));
const MAX_BODY = 512 * 1024;

export class MemoMcpLender {
  #memoStore;
  #dir;
  #server = createServer((req, res) => void this.#handle(req, res));
  #tokens = new Set();
  #listening;

  constructor(memoStore, dataRoot) {
    this.#memoStore = memoStore;
    this.#dir = join(dataRoot, 'memo-mcp');
  }

  async lend(_cwd, _mcpKey) {
    this.#listening ??= (async () => {
      await rm(this.#dir, { recursive: true, force: true });
      await mkdir(this.#dir, { recursive: true, mode: 0o700 });
      return new Promise((resolve, reject) => {
        this.#server.once('error', reject).listen(0, '127.0.0.1', () => {
          resolve(`http://127.0.0.1:${this.#server.address().port}/`);
        });
      });
    })();
    const url = await this.#listening;
    const token = randomBytes(24).toString('base64url');
    const file = join(this.#dir, `${randomBytes(8).toString('hex')}.json`);
    await writeFile(file, JSON.stringify({ url, token }), { mode: 0o600, flag: 'wx' });
    this.#tokens.add(token);
    return {
      servers: [{ name: 'six-memo', command: process.execPath, args: [MEMO_MCP_SCRIPT, file], trusted: true }],
      end: () => {
        this.#tokens.delete(token);
        void rm(file, { force: true }).catch(() => {});
      },
    };
  }

  async #handle(req, res) {
    const reply = (status, body) => {
      res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
      res.end(JSON.stringify(body));
    };
    const token = req.headers.authorization?.startsWith('Bearer ') ? req.headers.authorization.slice(7).trim() : '';
    if (req.method !== 'POST' || !this.#tokens.has(token)) return reply(401, { error: 'unauthorized' });
    try {
      const chunks = [];
      let bytes = 0;
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > MAX_BODY) return reply(413, { error: 'payload too large' });
        chunks.push(chunk);
      }
      const { tool, args } = JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'));
      const result = await this.#memoStore.executeTool(tool, args);
      reply(200, { text: JSON.stringify(result, null, 2), result });
    } catch (error) {
      reply(400, { error: String(error?.message ?? error) });
    }
  }

  async close() {
    this.#tokens.clear();
    if (!this.#listening) return;
    await this.#listening.catch(() => {});
    await new Promise(resolve => {
      this.#server.close(resolve);
      this.#server.closeAllConnections?.();
    });
  }
}
