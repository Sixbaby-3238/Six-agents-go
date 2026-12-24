// Zero-dependency stdio MCP server exposing Six-agents-go shared multimodal memo tools
// (`memo_search`, `memo_read`, `memo_create`, `memo_update`) to every connected agent
// (DSH / Codex / Antigravity). Forwards calls over authenticated loopback HTTP to MemoMcpLender.

import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { MEMO_MCP_TOOLS } from './store.js';

const { url, token } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const ABOUT = 'Shared Six-agents-go multimodal memo store accessible to all connected agents.';
const calls = new Map();
const send = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`);

async function callTool(id, { name, arguments: args }) {
  const abort = new AbortController();
  calls.set(id, abort);
  try {
    const response = await fetch(url, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${token}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({ tool: name, args: args ?? {} }),
      signal: abort.signal,
    });
    const body = await response.json();
    const text = typeof body.text === 'string' ? body.text : JSON.stringify(body.result ?? body.error ?? '');
    send({
      id,
      result: {
        content: [{ type: 'text', text }],
        ...(response.ok ? {} : { isError: true }),
      },
    });
  } catch (error) {
    if (!abort.signal.aborted) {
      send({
        id,
        result: {
          content: [{ type: 'text', text: `Memo MCP bridge error: ${error.message}` }],
          isError: true,
        },
      });
    }
  } finally {
    calls.delete(id);
  }
}

createInterface({ input: process.stdin })
  .on('line', line => {
    let message;
    try { message = JSON.parse(line); } catch { return; }
    const { id, method, params } = message;
    if (method === 'initialize') {
      send({
        id,
        result: {
          protocolVersion: params?.protocolVersion ?? '2024-11-05',
          capabilities: { tools: {} },
          instructions: ABOUT,
          serverInfo: { name: 'six-memo', title: 'Six Shared Memo', version: '1.0.0', description: ABOUT },
        },
      });
    } else if (method === 'tools/list') {
      send({ id, result: { tools: MEMO_MCP_TOOLS } });
    } else if (method === 'tools/call') {
      if (MEMO_MCP_TOOLS.some(t => t.name === params?.name)) void callTool(id, params);
      else send({ id, error: { code: -32602, message: `unknown memo tool ${params?.name}` } });
    } else if (method === 'notifications/cancelled') {
      calls.get(params?.requestId)?.abort();
    } else if (method === 'ping') {
      send({ id, result: {} });
    } else if (id !== undefined) {
      send({ id, error: { code: -32601, message: `method not found: ${method}` } });
    }
  })
  .on('close', () => {
    for (const abort of calls.values()) abort.abort();
  });
