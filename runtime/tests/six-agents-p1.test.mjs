// Comprehensive isolated P1 test suite for Six-agents-go headless backend.
// Touches ZERO real ~/.dsh or ~/.dsh-go paths; all state lives in an isolated temp dir.

import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { createServer, request as httpRequest } from 'node:http';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';

import { createDsh } from '../agent-host/lib/dsh.js';
import { mountDshPeer } from '../agent-host/lib/agents/dsh-peer.js';
import { Peers } from '../agent-host/lib/agents/peers.js';
import { classifySessionFailure, createBindingMismatchError } from '../agent-host/lib/agents/session-errors.js';
import { resolveDshDefaultSelection } from '../agent-host/lib/agents/dsh-defaults.js';
import { InternalRegistry, DEFAULT_WORKSPACE_LABEL } from '../agent-host/lib/agents/internal-registry.js';
import { QueueController } from '../agent-host/lib/agents/queue-controller.js';
import { ReadStateStore } from '../agent-host/lib/agents/read-state.js';
import { buildGenericContextInsight, reduceDshEventsToContextInsight } from '../agent-host/lib/agents/context-insight.js';
import { AgyUsageReader } from '../agent-host/lib/agents/agy-usage.js';
import { MemoStore } from '../agent-host/lib/memo/store.js';
import { PluginAdminService } from '../agent-host/lib/agents/plugin-admin.js';
import { isPidAlive, ProcessSupervisor } from '../agent-host/lib/process/supervisor.js';
import { startSixDaemon } from '../agent-host/lib/six-daemon.js';

async function withTempDir(fn) {
  const dir = await mkdtemp(join(tmpdir(), 'six-agents-p1-'));
  try {
    return await fn(dir);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

async function reqJson(baseUrl, path, { method = 'GET', token = null, body = undefined } = {}) {
  const headers = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body !== undefined) headers['content-type'] = 'application/json';
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => null);
  return { status: res.status, data };
}

test('P1.1 anti-hijack failure classifier never recommends silent afresh replacement', () => {
  const busyDsh = classifySessionFailure(Object.assign(new Error('session "s1" is already owned by an active write handle'), { code: 'session/writer-held' }));
  assert.equal(busyDsh.connectionState, 'busy_elsewhere');
  assert.equal(busyDsh.failureCode, 'writer_held');
  assert.equal(busyDsh.retryable, true);

  const busyCodex = classifySessionFailure(new Error('thread-store conflict: thread 01a29e62 already has an active writer'));
  assert.equal(busyCodex.connectionState, 'busy_elsewhere');

  const offline = classifySessionFailure(Object.assign(new Error('connect ECONNREFUSED 127.0.0.1:9999'), { code: 'ECONNREFUSED' }));
  assert.equal(offline.connectionState, 'offline');
  assert.equal(offline.retryable, true);

  const missing = classifySessionFailure(Object.assign(new Error('session not found'), { code: 'session/not-found' }));
  assert.equal(missing.connectionState, 'missing');
  assert.equal(missing.retryable, false);

  const mismatch = classifySessionFailure(createBindingMismatchError('codex/orig', 'codex/clone'));
  assert.equal(mismatch.connectionState, 'offline');
  assert.equal(mismatch.failureCode, 'binding_mismatch');
});

test('P1.2 DSH default routing prefers signed-in deepseek-account over unconfigured deepseek-official', () => {
  const available = [
    { id: 'deepseek-official/deepseek-flash', provider: 'deepseek-official', model: 'deepseek-flash', usable: false },
    { id: 'deepseek-account/deepseek-flash', provider: 'deepseek-account', model: 'deepseek-flash', usable: true },
  ];

  const picked = resolveDshDefaultSelection({
    availableModels: available,
    accountSignedIn: true,
  });
  assert.equal(picked.ok, true);
  assert.equal(picked.selection.provider, 'deepseek-account');
  assert.equal(picked.selection.model, 'deepseek-flash');

  // Unqualified explicit model name also prefers signed-in account
  const unqualified = resolveDshDefaultSelection({
    explicit: 'deepseek-flash',
    availableModels: [
      { id: 'deepseek-official/deepseek-flash', provider: 'deepseek-official', model: 'deepseek-flash', usable: true },
      { id: 'deepseek-account/deepseek-flash', provider: 'deepseek-account', model: 'deepseek-flash', usable: true },
    ],
    accountSignedIn: true,
  });
  assert.equal(unqualified.ok, true);
  assert.equal(unqualified.selection.provider, 'deepseek-account');

  // When nothing is usable, fail explicitly with account_required
  const none = resolveDshDefaultSelection({
    availableModels: [{ id: 'deepseek-official/deepseek-flash', provider: 'deepseek-official', model: 'deepseek-flash', usable: false }],
    accountSignedIn: false,
  });
  assert.equal(none.ok, false);
  assert.equal(none.code, 'account_required');
});

test('P1.3 InternalRegistry: monotonic S-/G- IDs, default workspace, custom groups, hot-plug groups, device aliases', async () => {
  await withTempDir(async dir => {
    const reg = new InternalRegistry({ dataRoot: dir });
    await reg.load();

    // Empty on fresh start (zero implicit blank draft sessions)
    assert.deepEqual(reg.listSessions(), []);
    assert.deepEqual(reg.listGroups(), []);

    const cg = await reg.createCustomGroup('合租房室友');
    const s1 = await reg.registerSession({
      title: '星璃',
      backend: 'acp:agy',
      nativeHandle: 'acp:agy/00a94af4',
      workspacePath: 'D:\\AI专用空间\\AI合租房',
      customGroupId: cg.id,
    });
    const s2 = await reg.registerSession({
      title: '霁岚',
      backend: 'codex',
      nativeHandle: 'codex/01a29e62',
      workspacePath: null, // must land in 默认工作区
    });
    assert.equal(s1.internalId, 'S-0001');
    assert.equal(s2.internalId, 'S-0002');

    // Workspaces projection puts null workspacePath in 默认工作区
    const workspaces = reg.listWorkspaces();
    assert.equal(workspaces.length, 2);
    assert.equal(workspaces.find(w => w.isDefault)?.label, DEFAULT_WORKSPACE_LABEL);
    assert.equal(workspaces.find(w => w.isDefault)?.sessions[0].internalId, 'S-0002');

    // Device display alias affects presentation only
    await reg.setDeviceAlias('dev_android_1', '六娃的荣耀手机');
    assert.equal(reg.getDeviceAlias('dev_android_1'), '六娃的荣耀手机');

    // Hot-plug group: created with name ONLY
    const g1 = await reg.createGroup({ name: 'AI合租房全员客厅' });
    assert.equal(g1.internalId, 'G-0001');
    assert.deepEqual(g1.members, []);

    // Cannot set non-member as host
    await assert.rejects(() => reg.updateGroup(g1.internalId, { hostMemberId: s1.internalId }), /must be an existing member/);

    // Hot-plug invite existing internal IDs without spawning clones
    await reg.inviteGroupMember(g1.internalId, s1.internalId, { nickname: '星璃大人' });
    await reg.inviteGroupMember(g1.internalId, s2.internalId, { nickname: '高山霁岚' });
    const withHost = await reg.updateGroup(g1.internalId, {
      hostMemberId: s1.internalId,
      nicknames: { [s1.internalId]: '星璃' },
    });
    assert.equal(withHost.hostMemberId, s1.internalId);
    assert.equal(withHost.members.find(m => m.sessionId === s1.internalId)?.nickname, '星璃');

    // Clear history bumps generation while preserving members/host
    const cleared = await reg.clearGroupHistory(g1.internalId);
    assert.equal(cleared.historyGeneration, 2);
    assert.equal(cleared.members.length, 2);

    // Hot-unplug host clears hostMemberId WITHOUT deleting underlying DM
    const afterRemove = await reg.removeGroupMember(g1.internalId, s1.internalId);
    assert.equal(afterRemove.hostMemberId, null);
    assert.equal(afterRemove.members.length, 1);
    assert.ok(reg.getSession(s1.internalId)); // DM preserved!

    // Deleting a session creates a tombstone blocking accidental re-import
    await reg.deleteSession(s2.internalId);
    assert.equal(reg.getSession(s2.internalId), null);
    const reimported = await reg.registerSession({
      title: '霁岚',
      backend: 'codex',
      nativeHandle: 'codex/01a29e62',
      isImport: true,
    });
    assert.equal(reimported, null);

    // Persistence across reload preserves monotonic sequence (never recycles S-0002)
    const reg2 = new InternalRegistry({ dataRoot: dir });
    await reg2.load();
    const s3 = await reg2.registerSession({
      title: '阿枢',
      backend: 'acp:dsh',
      nativeHandle: 'acp:dsh/session-27eddf39',
    });
    assert.equal(s3.internalId, 'S-0003');
  });
});

test('P1.4 QueueController: withdraw unsent messages and inject while preserving siblings', async () => {
  const dispatched = [];
  let interrupted = 0;
  const qc = new QueueController({
    dispatch: async (_id, item) => { dispatched.push(item.text); },
    steer: async () => false,
    interruptTurn: async () => { interrupted += 1; },
  });

  // First message dispatches immediately and marks session busy
  const m1 = await qc.submit('S-0001', { text: 'first' });
  assert.equal(m1.queued, false);
  assert.equal(qc.isBusy('S-0001'), true);

  // Next three messages queue up
  const m2 = await qc.submit('S-0001', { text: 'second-to-withdraw' });
  const m3 = await qc.submit('S-0001', { text: 'third-keep' });
  const m4 = await qc.submit('S-0001', { text: 'fourth-inject-now' });
  assert.equal(qc.list('S-0001').length, 3);

  // Withdraw m2
  const w = qc.withdraw('S-0001', m2.msgId);
  assert.equal(w.withdrawn, true);
  assert.equal(w.item.text, 'second-to-withdraw');
  assert.deepEqual(qc.list('S-0001').map(x => x.text), ['third-keep', 'fourth-inject-now']);

  // Inject m4: interrupts active turn, dispatches m4 FIRST, and PRESERVES m3 in queue!
  const inj = await qc.inject('S-0001', m4.msgId);
  assert.equal(inj.injected, true);
  assert.equal(interrupted, 1);
  assert.deepEqual(dispatched, ['first', 'fourth-inject-now']);
  assert.deepEqual(qc.list('S-0001').map(x => x.text), ['third-keep']);

  // When turn finishes, m3 drains naturally
  qc.setBusy('S-0001', false);
  await new Promise(r => setTimeout(r, 20));
  assert.deepEqual(dispatched, ['first', 'fourth-inject-now', 'third-keep']);
});

test('P1.5 ReadStateStore: cross-device unread + pendingApproval red dots & monotonic watermark', async () => {
  await withTempDir(async dir => {
    const rs = new ReadStateStore({ dataRoot: dir });
    await rs.load();

    await rs.recordIncomingMessage('S-0001');
    await rs.recordIncomingMessage('S-0001');
    await rs.addPendingApproval('S-0001', 'apr_1');
    assert.equal(rs.get('S-0001').badge, 3); // 2 unread + 1 pending approval
    assert.equal(rs.totalBadge(), 3);

    // Viewing conversation clears unread messages ONLY, pending approval stays!
    await rs.markRead('S-0001');
    assert.equal(rs.get('S-0001').unreadMessageCount, 0);
    assert.equal(rs.get('S-0001').pendingApprovalCount, 1);
    assert.equal(rs.get('S-0001').badge, 1);

    // Stale client cannot regress read watermark
    await rs.markRead('S-0001', 1);
    assert.equal(rs.get('S-0001').lastReadSeq, 2);

    // Settling approval zeros badge
    await rs.resolvePendingApproval('S-0001', 'apr_1');
    assert.equal(rs.get('S-0001').badge, 0);
    assert.equal(rs.totalBadge(), 0);
  });
});

test('P1.6 Honest ContextInsightSnapshot (DSH full 6 dimensions, non-DSH missing strictly null) & AgyUsage', async () => {
  const dshSnap = reduceDshEventsToContextInsight({
    sessionInternalId: 'S-0001',
    backend: 'dsh',
    windowLimitTokens: 1_000_000,
    events: [
      { type: 'system/prompt', time: 1000, data: { section: 'persona', text: 'You are Ashu.' } },
      { type: 'tools/definitions', time: 1001, data: { tools: [{ name: 'pwsh', description: 'run shell' }] } },
      { type: 'user/message', time: 1002, data: { turn: 1, text: 'check repo' } },
      {
        type: 'assistant/message',
        time: 1005,
        data: {
          content: [{ type: 'tool-call', name: 'pwsh' }, { type: 'text', text: 'Done!' }],
          usage: { inputTokens: 10000, cachedInputTokens: 9000, outputTokens: 200 },
          durationMs: 2000,
          phases: { modelWaitMs: 500, reasoningMs: 800, replyMs: 400, toolArgsMs: 100, toolExecMs: 150, overheadMs: 50 },
        },
      },
      { type: 'tool/result', time: 1006, data: { toolName: 'pwsh', content: 'ok' } },
    ],
  });
  assert.equal(dshSnap.overview.turns, 1);
  assert.equal(dshSnap.overview.steps, 1);
  assert.equal(dshSnap.overview.toolCallDist[0].name, 'pwsh');
  assert.equal(dshSnap.tokenStats.cacheHitRate, 0.9);
  assert.equal(dshSnap.timingStats.tokensPerSecond, 100);
  assert.equal(dshSnap.currentContext.usedTokens, 10000);
  assert.equal(dshSnap.capabilities.hasBrowser, true);
  assert.equal(dshSnap.timeline.length, 1);

  // Non-DSH backend: only reported fields populated, everything else strictly null (NEVER fabricated)
  const generic = buildGenericContextInsight({
    sessionInternalId: 'S-0002',
    backend: 'codex',
    reported: { turns: 5, usedTokens: 50000, windowLimitTokens: 200000 },
  });
  assert.equal(generic.overview.turns, 5);
  assert.equal(generic.overview.steps, null);
  assert.equal(generic.overview.toolCallDist, null);
  assert.equal(generic.tokenStats.cacheHitRate, null);
  assert.equal(generic.timingStats.tokensPerSecond, null);
  assert.equal(generic.currentContext.usageRatio, 0.25);
  assert.equal(generic.timeline, null);
  assert.equal(generic.browser, null);

  // AgyUsageReader caching & graceful fallback
  let calls = 0;
  const reader = new AgyUsageReader({
    runner: async () => {
      calls += 1;
      return JSON.stringify({ gemini: { fiveHourRemainingPct: 92 } });
    },
  });
  const q1 = await reader.read();
  const q2 = await reader.read();
  assert.equal(q1.ok, true);
  assert.equal(q2.data.gemini.fiveHourRemainingPct, 92);
  assert.equal(calls, 1);
});

test('P1.7 Shared Multimodal MemoStore + memo_* MCP tools (search transcript, toggle todo, conflict guard)', async () => {
  await withTempDir(async dir => {
    const memos = new MemoStore({ dataRoot: dir });
    const created = await memos.executeTool('memo_create', {
      title: '圆几尺寸测量',
      category: '木工',
      content: '厚18mm\n- [ ] 核对下平面直径250\n- [ ] 采购砂纸',
    });
    assert.equal(created.revision, 1);
    const todoBlock = created.blocks.find(b => b.type === 'todo');
    assert.ok(todoBlock);

    // Save audio asset with transcript -> Agent search finds transcript keyword!
    const withAudio = await memos.saveAsset(created.id, {
      filename: 'voice_note.m4a',
      data: Buffer.from('fake-audio'),
      type: 'audio',
      transcript: '记得给阿枢看下倒角圆弧参数',
    });
    const hits = await memos.executeTool('memo_search', { query: '倒角圆弧' });
    assert.equal(hits.length, 1);
    assert.equal(hits[0].id, created.id);

    // Agent toggles todo checkbox
    const updated = await memos.executeTool('memo_update', {
      memoId: created.id,
      toggleTodos: { [todoBlock.id]: true },
      expectedRevision: withAudio.revision,
    });
    assert.equal(updated.blocks.find(b => b.id === todoBlock.id)?.checked, true);

    // Stale revision rejected with 409 conflict
    await assert.rejects(
      () => memos.executeTool('memo_update', { memoId: created.id, title: 'stale', expectedRevision: 1 }),
      /revision conflict/,
    );
  });
});

test('P1.8 PluginAdminService redacts secrets on read and preserves them on write', async () => {
  await withTempDir(async dir => {
    const admin = new PluginAdminService({ dataRoot: dir });
    const saved = await admin.putMcpServers([
      { id: 'github', name: 'GitHub', transport: 'stdio', command: 'npx', args: ['-y', 'mcp-gh'], env: { GITHUB_TOKEN: 'secret-123', MODE: 'ro' } },
    ]);
    assert.equal(saved[0].env.GITHUB_TOKEN, '<redacted>');
    assert.equal(saved[0].env.MODE, 'ro');

    // Subsequent write with <redacted> preserves original secret value on disk
    const updated = await admin.putMcpServers([
      { id: 'github', name: 'GitHub MCP', transport: 'stdio', command: 'npx', args: ['-y', 'mcp-gh'], env: { GITHUB_TOKEN: '<redacted>', MODE: 'rw' } },
    ]);
    assert.equal(updated[0].name, 'GitHub MCP');
    assert.equal(updated[0].env.GITHUB_TOKEN, '<redacted>');
    assert.equal(updated[0].env.MODE, 'rw');
  });
});

test('P1.9 Standalone Six Daemon HTTP E2E: zero-LLM-proxy guard, QR single-use pairing, device revocation, thin-client v1', async () => {
  await withTempDir(async dir => {
    const daemon = await startSixDaemon({ dataRoot: dir });
    try {
      // 1. Generic LLM proxy endpoints MUST be forbidden (403), even with valid owner token
      for (const path of ['/v1/chat/completions', '/v1/messages', '/v1/responses']) {
        const res = await reqJson(daemon.url, path, { method: 'POST', token: daemon.ownerToken, body: { model: 'gpt-x' } });
        assert.equal(res.status, 403);
        assert.equal(res.data.error.code, 'llm_proxy_forbidden');
      }

      // 2. Unauthenticated loopback request MUST be rejected (401) — never trust loopback IP alone (Funnel safety)
      const unauth = await reqJson(daemon.url, '/api/v1/bootstrap');
      assert.equal(unauth.status, 401);

      // 3. Owner creates single-use QR pairing code -> phone claims once -> replay rejected
      const pair = await reqJson(daemon.url, '/api/v1/pair/create', {
        method: 'POST',
        token: daemon.ownerToken,
        body: { endpoint: 'https://example-node.tailnet.ts.net:8443' },
      });
      assert.equal(pair.status, 200);
      assert.ok(pair.data.code);

      const claimed = await reqJson(daemon.url, '/api/v1/pair/claim', {
        method: 'POST',
        body: { code: pair.data.code, deviceName: 'Android-12', platform: 'android' },
      });
      assert.equal(claimed.status, 200);
      assert.ok(claimed.data.token);

      const replay = await reqJson(daemon.url, '/api/v1/pair/claim', {
        method: 'POST',
        body: { code: pair.data.code, deviceName: 'Evil', platform: 'android' },
      });
      assert.equal(replay.status, 401);

      // 4. Paired phone accesses /api/v1/bootstrap, creates explicit session & minimal group, renames device alias
      const boot = await reqJson(daemon.url, '/api/v1/bootstrap', { token: claimed.data.token });
      assert.equal(boot.status, 200);
      assert.deepEqual(boot.data.sessions, []);

      const created = await reqJson(daemon.url, '/api/v1/sessions', {
        method: 'POST',
        token: claimed.data.token,
        body: { backend: 'acp:agy', title: '星璃', workspacePath: 'D:\\AI专用空间\\AI合租房' },
      });
      assert.equal(created.status, 201);
      assert.equal(created.data.internalId, 'S-0001');

      const grp = await reqJson(daemon.url, '/api/v1/groups', {
        method: 'POST',
        token: claimed.data.token,
        body: { name: '测试群' },
      });
      assert.equal(grp.status, 201);
      assert.equal(grp.data.internalId, 'G-0001');

      // 5. Revoking paired device immediately rejects future requests
      const rev = await reqJson(daemon.url, `/api/v1/devices/${claimed.data.deviceId}/revoke`, {
        method: 'POST',
        token: daemon.ownerToken,
      });
      assert.equal(rev.status, 200);
      const afterRevoke = await reqJson(daemon.url, '/api/v1/bootstrap', { token: claimed.data.token });
      assert.equal(afterRevoke.status, 401);
    } finally {
      await daemon.close();
    }
  });
});

test('P1.10 DSH 100-poll cookie-reuse regression: exactly 1 token exchange and 99 cookie HEAD probes', async () => {
  await withTempDir(async dir => {
    let tokenLoginHits = 0;
    let headCookieHits = 0;
    const server = createServer((req, res) => {
      if (req.method === 'GET' && req.url === '/?token=launch-tok-1') {
        tokenLoginHits += 1;
        res.writeHead(303, { 'set-cookie': 'dsh-auth-test=cookie-val-1; Path=/; HttpOnly' });
        res.end();
        return;
      }
      if (req.method === 'HEAD' && req.url === '/' && req.headers.cookie === 'dsh-auth-test=cookie-val-1') {
        headCookieHits += 1;
        res.writeHead(200);
        res.end();
        return;
      }
      res.writeHead(401);
      res.end();
    });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();

    try {
      const dshDir = join(dir, 'dsh');
      await rm(dshDir, { recursive: true, force: true });
      const { mkdir } = await import('node:fs/promises');
      await mkdir(dshDir, { recursive: true });
      await writeFile(join(dshDir, 'web.pid'), String(process.pid));
      await writeFile(join(dshDir, 'web.log'), `dsh web: http://127.0.0.1:${port}/?token=launch-tok-1\n`);

      const dsh = createDsh({ dataRoot: dir, home: dir, env: {}, detectExternal: async () => [] });
      for (let i = 0; i < 100; i += 1) {
        const st = await dsh.status(undefined, { maxProbeMs: 1000 });
        assert.equal(st.running, true);
        assert.equal(st.port, port);
      }
      assert.equal(tokenLoginHits, 1, 'must exchange launch token ONCE, never bloating .credentials.yaml');
      assert.equal(headCookieHits, 99, 'subsequent 99 polls must reuse session cookie via HEAD /');
    } finally {
      await new Promise(resolve => server.close(() => resolve()));
    }
  });
});

test('P1.11 Anti-hijack enforcement in Peers & dsh-peer: NEVER silently clones on writer-held / missing / mismatch', async () => {
  let openCalls = [];
  let afreshCalled = 0;
  const driver = {
    owns: key => key.startsWith('codex/'),
    agents: async () => [{ id: 'codex', label: 'Codex' }],
    describe: () => undefined,
    idle: () => true,
    sessions: () => [],
    async open(agent, cwd, sessionId) {
      openCalls.push({ agent, cwd, sessionId });
      if (sessionId === 'locked-1') {
        throw Object.assign(new Error('session/writer-held by another window'), { code: 'session/writer-held' });
      }
      if (sessionId === 'mismatch-1') {
        return 'codex/clone-999';
      }
      return `codex/${sessionId ?? 'new-clone'}`;
    },
  };

  const peers = new Peers([driver], { antiHijack: true });

  await assert.rejects(
    () => peers.open('codex', 'D:\\dev', 'codex/locked-1', () => { afreshCalled += 1; }),
    err => err.code === 'busy_elsewhere' && err.retryable === true,
  );
  assert.equal(afreshCalled, 0, 'antiHijack must never call afresh');
  assert.equal(openCalls.length, 1, 'antiHijack must never fall through to creating a clone session');

  await assert.rejects(
    () => peers.open('codex', 'D:\\dev', 'codex/mismatch-1', () => { afreshCalled += 1; }),
    err => err.code === 'binding_mismatch',
  );
  assert.equal(afreshCalled, 0);

  // dsh-peer with antiHijack: true surfaces writer-held as explicit busy_elsewhere instead of silent success
  const ctx = {
    on() {},
    get(name) {
      if (name === 'agents') return { get: () => undefined, list: () => [] };
      if (name === 'sessionController') {
        return {
          resolveAgent: async () => ({ error: { code: 'session/writer-held', message: 'held by DSH Desktop' } }),
          create: async () => ({ sessionId: 'should-never-be-created' }),
        };
      }
      return undefined;
    },
  };
  const { driver: dshDriver } = mountDshPeer(ctx, { getPeers: () => ({}), wanted: () => false, antiHijack: true });
  await assert.rejects(
    () => dshDriver.open('dsh', '/work', 'locked-dsh-1'),
    err => err.code === 'busy_elsewhere' && err.retryable === true,
  );
});

test('P1.12 DSH 401 circuit breaker bounds re-auth loops and preserves cookies on transient 503', async () => {
  await withTempDir(async dir => {
    let tokenHits = 0;
    let headMode = 'ok';
    const server = createServer((req, res) => {
      if (req.method === 'GET' && req.url === '/?token=tok-cb') {
        tokenHits += 1;
        res.writeHead(303, { 'set-cookie': `dsh-auth-cb=c${tokenHits}; Path=/; HttpOnly` });
        res.end();
        return;
      }
      if (req.method === 'HEAD' && req.url === '/') {
        if (headMode === 'ok') { res.writeHead(200); res.end(); return; }
        if (headMode === '503') { res.writeHead(503); res.end(); return; }
        res.writeHead(401); res.end(); return;
      }
      res.writeHead(404);
      res.end();
    });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();

    try {
      const dshDir = join(dir, 'dsh');
      await mkdir(dshDir, { recursive: true });
      await writeFile(join(dshDir, 'web.pid'), String(process.pid));
      await writeFile(join(dshDir, 'web.log'), `dsh web: http://127.0.0.1:${port}/?token=tok-cb\n`);

      const dsh = createDsh({ dataRoot: dir, home: dir, env: {}, detectExternal: async () => [] });
      // Initial auth -> 1 token exchange
      assert.equal((await dsh.status(undefined, { maxProbeMs: 1000 })).running, true);
      assert.equal(tokenHits, 1);

      // Transient 503 preserves cookie without triggering re-auth
      headMode = '503';
      assert.equal((await dsh.status(undefined, { maxProbeMs: 1000 })).running, false);
      assert.equal(tokenHits, 1);

      headMode = 'ok';
      assert.equal((await dsh.status(undefined, { maxProbeMs: 1000 })).running, true);
      assert.equal(tokenHits, 1);

      // Persistent 401 trips circuit breaker after bounded retries (never loops infinitely)
      headMode = '401';
      for (let i = 0; i < 15; i += 1) {
        await dsh.status(undefined, { maxProbeMs: 1000 });
      }
      assert.ok(tokenHits <= 4, `expected bounded re-auth (<= 4 total token exchanges), got ${tokenHits}`);
    } finally {
      await new Promise(resolve => server.close(() => resolve()));
    }
  });
});

test('P1.13 ProcessSupervisor: single-driver restart & zero-orphan managed child tree cleanup', async () => {
  const supervisor = new ProcessSupervisor();
  let siblingRestarts = 0;
  let childProc = null;

  supervisor.registerDriver('mock-dsh', {
    label: 'Mock DSH',
    async start() {
      childProc = spawn(process.execPath, ['-e', 'setInterval(() => {}, 10000)'], { stdio: 'ignore', windowsHide: true });
      supervisor.trackChild('mock-dsh', childProc);
      return { pid: childProc.pid, managed: true };
    },
    async stop() { /* supervisor kills tracked pid */ },
  });
  supervisor.registerDriver('mock-codex', {
    label: 'Mock Codex',
    async start() { siblingRestarts += 1; return { managed: false }; },
    async stop() {},
  });

  await supervisor.startDriver('mock-dsh');
  const dshPid = childProc.pid;
  assert.ok(isPidAlive(dshPid), 'managed child process should be running');

  // Restart sibling driver -> managed DSH child MUST remain alive untouched
  await supervisor.restartDriver('mock-codex');
  assert.equal(siblingRestarts, 1);
  assert.ok(isPidAlive(dshPid), 'restarting sibling driver must not disturb mock-dsh');

  // Full cascade dispose -> managed child MUST be terminated with zero orphans
  await supervisor.disposeAll();
  assert.equal(isPidAlive(dshPid), false, 'disposeAll must kill all daemon-managed child processes');
});

function connectRawWs(baseUrl, path, { token = null } = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(path, baseUrl);
    const key = randomBytes(16).toString('base64');
    const headers = {
      connection: 'Upgrade',
      upgrade: 'websocket',
      'sec-websocket-version': '13',
      'sec-websocket-key': key,
    };
    if (token) headers.authorization = `Bearer ${token}`;
    const req = httpRequest({ hostname: u.hostname, port: u.port, path: u.pathname + u.search, method: 'GET', headers });
    req.on('response', res => {
      res.resume();
      resolve({ status: res.statusCode, socket: null });
    });
    req.on('upgrade', (res, socket, head) => {
      const messages = [];
      let buf = head ?? Buffer.alloc(0);
      let closedResolve;
      const closedPromise = new Promise(r => { closedResolve = r; });
      const waiters = [];
      function drain() {
        while (buf.length >= 2) {
          const opcode = buf[0] & 0x0f;
          let len = buf[1] & 0x7f;
          let off = 2;
          if (len === 126) { if (buf.length < 4) return; len = buf.readUInt16BE(2); off = 4; }
          if (buf.length < off + len) return;
          const payload = buf.subarray(off, off + len);
          buf = buf.subarray(off + len);
          if (opcode === 0x1) {
            const parsed = JSON.parse(payload.toString('utf8'));
            if (waiters.length > 0) waiters.shift()(parsed);
            else messages.push(parsed);
          } else if (opcode === 0x8) {
            closedResolve(true);
          }
        }
      }
      socket.on('data', chunk => { buf = Buffer.concat([buf, chunk]); drain(); });
      socket.on('close', () => closedResolve(true));
      drain();
      resolve({
        status: res.statusCode,
        socket,
        nextMessage: (timeoutMs = 3000) => {
          if (messages.length > 0) return Promise.resolve(messages.shift());
          return new Promise((resMsg, rejMsg) => {
            const timer = setTimeout(() => rejMsg(new Error('ws message timeout')), timeoutMs);
            waiters.push(msg => { clearTimeout(timer); resMsg(msg); });
          });
        },
        waitClose: () => closedPromise,
      });
    });
    req.on('error', reject);
    req.end();
  });
}

test('P1.14 WebSocket /api/v1/events auth + live push + revocation teardown + MemoMcpLender stdio JSON-RPC', async () => {
  await withTempDir(async dir => {
    const daemon = await startSixDaemon({ dataRoot: dir, host: '127.0.0.1', port: 0 });
    try {
      // 1. Unauthenticated WS upgrade MUST be rejected with 401
      const unauthWs = await connectRawWs(daemon.url, '/api/v1/events');
      assert.equal(unauthWs.status, 401);

      // 2. Pair a phone device and open authenticated WS stream
      const pair = await reqJson(daemon.url, '/api/v1/pair/create', { method: 'POST', token: daemon.ownerToken, body: {} });
      const claimed = await reqJson(daemon.url, '/api/v1/pair/claim', {
        method: 'POST',
        body: { code: pair.data.code, deviceName: 'WS-Phone', platform: 'android' },
      });

      const ws = await connectRawWs(daemon.url, '/api/v1/events', { token: claimed.data.token });
      assert.equal(ws.status, 101);
      const hello = await ws.nextMessage();
      assert.equal(hello.type, 'connected');
      assert.equal(hello.deviceId, claimed.data.deviceId);

      // 3. Create session via HTTP -> phone WS receives live push immediately
      await reqJson(daemon.url, '/api/v1/sessions', {
        method: 'POST',
        token: claimed.data.token,
        body: { backend: 'codex', title: '霁岚' },
      });
      const ev = await ws.nextMessage();
      assert.equal(ev.type, 'session.changed');
      assert.equal(ev.internalId, 'S-0001');

      // 4. Revoke phone device -> live WS closes immediately
      const closePromise = ws.waitClose();
      await reqJson(daemon.url, `/api/v1/devices/${claimed.data.deviceId}/revoke`, {
        method: 'POST',
        token: daemon.ownerToken,
      });
      assert.equal(await closePromise, true);

      // 5. MemoMcpLender stdio MCP E2E (initialize -> tools/list -> memo_create -> memo_search)
      const lent = await daemon.memoMcp.lend(dir, 'test-session');
      const spec = lent.servers[0];
      const mcpProc = spawn(spec.command, spec.args, { stdio: ['pipe', 'pipe', 'ignore'], windowsHide: true });
      const rl = createInterface({ input: mcpProc.stdout });
      const responses = new Map();
      const pending = new Map();
      rl.on('line', line => {
        const msg = JSON.parse(line);
        if (pending.has(msg.id)) {
          pending.get(msg.id)(msg);
          pending.delete(msg.id);
        } else {
          responses.set(msg.id, msg);
        }
      });
      const rpc = (id, method, params = {}) => new Promise(resolve => {
        pending.set(id, resolve);
        mcpProc.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`);
      });

      try {
        const init = await rpc(1, 'initialize', { protocolVersion: '2024-11-05' });
        assert.equal(init.result.serverInfo.name, 'six-memo');

        const list = await rpc(2, 'tools/list');
        assert.deepEqual(list.result.tools.map(t => t.name), ['memo_search', 'memo_read', 'memo_create', 'memo_update']);

        const createdMemo = await rpc(3, 'tools/call', {
          name: 'memo_create',
          arguments: { title: 'MCP 共享备忘', category: '开发', contentMarkdown: '由 stdio MCP 创建' },
        });
        assert.ok(!createdMemo.result.isError);

        const found = await rpc(4, 'tools/call', {
          name: 'memo_search',
          arguments: { query: 'stdio MCP' },
        });
        assert.match(found.result.content[0].text, /MCP 共享备忘/);
      } finally {
        mcpProc.kill();
        lent.end();
      }
    } finally {
      await daemon.close();
    }
  });
});

test('P1.15 Review-driven hardening: concurrent memo conflict, encoded proxy block, strict secret redaction, host-auth delete, queue failure propagation', async () => {
  await withTempDir(async dir => {
    // 1. Concurrent memo updates with same expectedRevision -> strictly 1 success + 1 conflict (R8)
    const memoStore = new MemoStore({ dataRoot: dir });
    const note = await memoStore.create({ title: '并发测试', content: 'v1' });
    const [u1, u2] = await Promise.allSettled([
      memoStore.update(note.id, { content: 'branch-a', expectedRevision: 1 }),
      memoStore.update(note.id, { content: 'branch-b', expectedRevision: 1 }),
    ]);
    const fulfilled = [u1, u2].filter(r => r.status === 'fulfilled');
    const rejected = [u1, u2].filter(r => r.status === 'rejected');
    assert.equal(fulfilled.length, 1, 'exactly one concurrent update must succeed');
    assert.equal(rejected.length, 1, 'second concurrent update with stale revision must conflict');
    assert.equal(rejected[0].reason.code, 'conflict');

    // 2. PluginAdminService strict public projection (R4)
    const plugins = new PluginAdminService({ dataRoot: dir });
    const saved = await plugins.putMcpServers([
      {
        id: 'sec-mcp',
        name: 'Secret MCP',
        transport: 'stdio',
        command: 'node',
        args: ['server.js', '--api-key=sk-supersecret123456', '--token', 'tok_abc'],
        url: 'https://user:pass@example.com/mcp?token=topsecret',
        env: { CUSTOM_FIELD: 'sk-anothersecret123456', SAFE: 'ok' },
      },
    ]);
    assert.equal(saved[0].args[1], '--api-key=<redacted>');
    assert.equal(saved[0].args[3], '<redacted>');
    assert.ok(!saved[0].url.includes('pass') && !saved[0].url.includes('topsecret'));
    assert.equal(saved[0].env.CUSTOM_FIELD, '<redacted>');
    assert.equal(saved[0].env.SAFE, 'ok');

    // 3. QueueController failure propagation on inject (R7)
    let shouldFail = false;
    const qc = new QueueController({
      async dispatch(_id, item) {
        if (shouldFail) throw new Error(`refused ${item.msgId}`);
      },
    });
    await qc.submit('S-0001', { text: 't1' });
    const q2 = await qc.submit('S-0001', { text: 't2' });
    shouldFail = true;
    await assert.rejects(() => qc.inject('S-0001', q2.msgId), /refused/);
    assert.equal(qc.listFailed('S-0001').length, 1);

    // 4. Encoded LLM proxy paths blocked (403) + host-authoritative delete failure keeps session (R9)
    const daemon = await startSixDaemon({
      dataRoot: join(dir, 'daemon'),
      host: '127.0.0.1',
      port: 0,
      driverOps: {
        async deleteSession() {
          throw new Error('native store locked by Bearer secret-token-xyz');
        },
      },
    });
    try {
      for (const badPath of ['/%761/chat/completions', '//v1/messages', '/V1/RESPONSES/']) {
        const res = await reqJson(daemon.url, badPath, { method: 'POST', token: daemon.ownerToken, body: {} });
        assert.equal(res.status, 403, `expected 403 for ${badPath}`);
        assert.equal(res.data.error.code, 'llm_proxy_forbidden');
      }

      const created = await reqJson(daemon.url, '/api/v1/sessions', {
        method: 'POST',
        token: daemon.ownerToken,
        body: { backend: 'dsh', title: '受保护会话' },
      });
      const del = await reqJson(daemon.url, `/api/v1/sessions/${created.data.internalId}`, {
        method: 'DELETE',
        token: daemon.ownerToken,
      });
      assert.equal(del.status, 502);
      assert.equal(del.data.error.code, 'delete_failed');
      assert.ok(!del.data.error.message.includes('secret-token-xyz'), 'error message must sanitize Bearer tokens');
      // Session MUST still exist locally because native delete failed
      assert.ok(daemon.registry.getSession(created.data.internalId));
    } finally {
      await daemon.close();
    }
  });
});
