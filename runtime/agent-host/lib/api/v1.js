// Strict Thin-Client `/api/v1/*` HTTP Router for Six-agents-go Daemon.
// Enforces:
// 1. Zero-LLM-proxy compliance guard (403 on `/v1/chat/completions`, `/v1/messages`, etc.)
// 2. Bearer device/owner authentication on all routes except one-time `/api/v1/pair/claim`
// 3. Explicit object creation (sessions require driver/model/effort/workspace; groups require only name)
// 4. Anti-hijack, hot-plug groups, queue inject/withdraw, cross-device red dots, honest context insight,
//    shared multimodal memos, lightweight backend plugin/MCP admin, and single-driver restart.

import { sanitizeFailureReason } from '../agents/session-errors.js';
import { isForbiddenLlmProxyPath } from '../security/pairing.js';

function json(res, status, body) {
  const bytes = Buffer.from(JSON.stringify(body));
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': bytes.length,
    'cache-control': 'no-store',
  });
  res.end(bytes);
}

function errJson(res, status, code, message) {
  json(res, status, { error: { code, message } });
}

async function readJsonBody(req, maxBytes = 256 * 1024) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    if ((size += buf.length) > maxBytes) {
      throw Object.assign(new Error('request body too large'), { code: 'payload-too-large', status: 413 });
    }
    chunks.push(buf);
  }
  if (chunks.length === 0) return {};
  try {
    const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    throw Object.assign(new Error('invalid JSON body'), { code: 'bad-request', status: 400 });
  }
}

export function createSixV1Router({
  registry,
  readState,
  queue,
  pairing,
  memos,
  pluginAdmin,
  agyUsage,
  modelCatalog = null,
  driverOps = {},
  groupMessageStore = null,
  requireAdapters = false,
}) {
  const eventLog = [];
  let eventSeq = 0;
  const wsSubscribers = new Set();

  function publishEvent(type, internalId, payload) {
    const envelope = {
      seq: ++eventSeq,
      type,
      internalId: internalId ?? null,
      timestamp: Date.now(),
      payload,
    };
    eventLog.push(envelope);
    if (eventLog.length > 500) eventLog.splice(0, eventLog.length - 500);
    for (const sub of wsSubscribers) {
      try { sub(envelope); } catch { /* ignore */ }
    }
    return envelope;
  }

  registry.onChange(ev => publishEvent(ev.type, ev.internalId ?? ev.deviceId ?? null, ev));
  readState.onChange(ev => publishEvent(ev.type, ev.internalId, ev));
  queue.onChange(ev => publishEvent(ev.type, ev.internalId, ev));
  memos.onChange(ev => publishEvent(ev.type, ev.memoId ?? null, ev));

  function subscribeEvents(fn) {
    wsSubscribers.add(fn);
    return () => wsSubscribers.delete(fn);
  }

  async function handle(req, res, url) {
    const pathname = url.pathname;

    // 1. Absolute zero-LLM-proxy compliance guard
    if (isForbiddenLlmProxyPath(pathname)) {
      return errJson(
        res,
        403,
        'llm_proxy_forbidden',
        'Six-agents-go strictly forbids LLM API proxying and exposes zero generic model endpoints.',
      );
    }

    if (!pathname.startsWith('/api/v1/')) return false;

    try {
      // 2. Public single-use pairing claim endpoint (authenticates via pairing code itself)
      if (pathname === '/api/v1/pair/claim' && req.method === 'POST') {
        const body = await readJsonBody(req);
        const claimed = await pairing.claimPairingCode(body);
        return json(res, 200, claimed), true;
      }

      // 3. Mandatory Bearer authentication (NEVER bypasses on loopback IP due to Funnel forwarding)
      const auth = pairing.authenticateBearer(req.headers.authorization);
      if (!auth) {
        return errJson(res, 401, 'unauthorized', 'valid Bearer device or owner token required'), true;
      }

      // 4. Pairing creation & device revocation (owner-only)
      if (pathname === '/api/v1/pair/create' && req.method === 'POST') {
        if (auth.role !== 'owner') return errJson(res, 403, 'forbidden', 'owner token required'), true;
        const body = await readJsonBody(req);
        return json(res, 200, pairing.createPairingCode(body)), true;
      }

      const revokeMatch = /^\/api\/v1\/devices\/([^/]+)\/revoke$/.exec(pathname);
      if (revokeMatch && req.method === 'POST') {
        if (auth.role !== 'owner') return errJson(res, 403, 'forbidden', 'owner token required'), true;
        return json(res, 200, await pairing.revokeDevice(decodeURIComponent(revokeMatch[1]))), true;
      }

      const devicePatch = /^\/api\/v1\/devices\/([^/]+)$/.exec(pathname);
      if (devicePatch && req.method === 'PATCH') {
        const body = await readJsonBody(req);
        const updated = await registry.setDeviceAlias(decodeURIComponent(devicePatch[1]), body.displayName);
        return json(res, 200, updated), true;
      }

      // 5. Bootstrap snapshot
      if (pathname === '/api/v1/bootstrap' && req.method === 'GET') {
        await Promise.all([registry.load(), readState.load(), pairing.load(), memos.load()]);
        const [drivers, quota] = await Promise.all([
          driverOps.listDrivers ? driverOps.listDrivers() : Promise.resolve([]),
          agyUsage ? agyUsage.read() : Promise.resolve(null),
        ]);
        const aliases = registry.listDeviceAliases();
        const devices = pairing.listDevices().map(d => ({
          ...d,
          displayName: aliases[d.deviceId] ?? d.name,
        }));
        return json(res, 200, {
          seq: eventSeq,
          sessions: registry.listSessions({ includeArchived: false }),
          workspaces: registry.listWorkspaces(),
          customGroups: registry.listCustomGroups(),
          groups: registry.listGroups(),
          readStates: readState.all(),
          totalBadge: readState.totalBadge(),
          devices,
          drivers,
          quota,
        }), true;
      }

      // 6. Sessions CRUD + explicit retry/rebind + queue + read + context/commands
      if (pathname === '/api/v1/sessions' && req.method === 'POST') {
        const body = await readJsonBody(req);
        if (!body.backend) return errJson(res, 400, 'bad-request', 'backend driver is required when creating a session'), true;
        if (!driverOps.createSession && requireAdapters) {
          return errJson(res, 503, 'driver_unavailable', `driver adapter is not wired for backend "${body.backend}"`), true;
        }
        const createdNative = driverOps.createSession
          ? await driverOps.createSession(body)
          : { nativeHandle: body.nativeHandle || `${body.backend}/native_${Date.now()}`, model: body.model ?? null, effort: body.effort ?? null };
        const session = await registry.registerSession({
          title: body.title,
          hostId: body.hostId || 'local',
          backend: body.backend,
          nativeHandle: createdNative.nativeHandle,
          model: createdNative.model ?? body.model ?? null,
          effort: createdNative.effort ?? body.effort ?? null,
          workspacePath: body.workspacePath ?? null,
          customGroupId: body.customGroupId ?? null,
        });
        return json(res, 201, session), true;
      }

      const sessionMatch = /^\/api\/v1\/sessions\/([^/]+)$/.exec(pathname);
      if (sessionMatch) {
        const sid = decodeURIComponent(sessionMatch[1]);
        if (req.method === 'PATCH') {
          const body = await readJsonBody(req);
          return json(res, 200, await registry.updateSession(sid, body)), true;
        }
        if (req.method === 'DELETE') {
          const existing = registry.getSession(sid);
          if (!existing) return errJson(res, 404, 'not-found', `session "${sid}" not found`), true;
          // Host-authoritative deletion: native deletion MUST succeed before committing local removal.
          if (driverOps.deleteSession) {
            try {
              await driverOps.deleteSession(existing);
            } catch (error) {
              return errJson(res, 502, 'delete_failed', sanitizeFailureReason(error?.message || 'native session deletion failed')), true;
            }
          } else if (requireAdapters) {
            return errJson(res, 503, 'driver_unavailable', 'native delete adapter is not wired'), true;
          }
          const deleted = await registry.deleteSession(sid);
          queue.clearConversation(sid);
          await readState.clearConversation(sid);
          return json(res, 200, deleted), true;
        }
      }

      const sessionSub = /^\/api\/v1\/sessions\/([^/]+)\/(messages|read|retry|rebind|context-insight|commands|changes|progress)$/.exec(pathname);
      if (sessionSub) {
        const sid = decodeURIComponent(sessionSub[1]);
        const sub = sessionSub[2];
        const session = registry.getSession(sid);
        if (!session) return errJson(res, 404, 'not-found', `session "${sid}" not found`), true;

        if (sub === 'read' && req.method === 'POST') {
          const body = await readJsonBody(req);
          return json(res, 200, await readState.markRead(sid, body.upToSeq ?? null)), true;
        }
        if (sub === 'messages' && req.method === 'POST') {
          const body = await readJsonBody(req);
          const result = await queue.submit(sid, body);
          await readState.recordIncomingMessage(sid, { fromSelf: true });
          return json(res, 200, result), true;
        }
        if (sub === 'messages' && req.method === 'GET') {
          const msgs = driverOps.getMessages ? await driverOps.getMessages(session) : [];
          return json(res, 200, { internalId: sid, messages: msgs, queue: queue.list(sid) }), true;
        }
        if (sub === 'retry' && req.method === 'POST') {
          const resState = driverOps.retrySession ? await driverOps.retrySession(session) : { connectionState: 'online', failureCode: null, failureReason: null };
          const updated = await registry.updateSession(sid, resState);
          return json(res, 200, updated), true;
        }
        if (sub === 'rebind' && req.method === 'POST') {
          const body = await readJsonBody(req);
          const updated = await registry.rebindSessionNativeHandle(sid, body);
          return json(res, 200, updated), true;
        }
        if (sub === 'context-insight' && req.method === 'GET') {
          const insight = driverOps.getContextInsight
            ? await driverOps.getContextInsight(session)
            : null;
          return json(res, 200, insight), true;
        }
        if (sub === 'commands' && req.method === 'GET') {
          const commands = driverOps.listCommands ? await driverOps.listCommands(session) : [];
          return json(res, 200, { internalId: sid, commands }), true;
        }
        if (sub === 'changes' && req.method === 'GET') {
          const changes = driverOps.getChanges ? await driverOps.getChanges(session) : [];
          return json(res, 200, { internalId: sid, changes }), true;
        }
        if (sub === 'progress' && req.method === 'GET') {
          const progress = driverOps.getProgress ? await driverOps.getProgress(session) : [];
          return json(res, 200, { internalId: sid, progress }), true;
        }
      }

      // Queue inject/withdraw for both sessions and groups
      const queueOp = /^\/api\/v1\/(sessions|groups)\/([^/]+)\/queue\/([^/]+)\/(inject|withdraw)$/.exec(pathname);
      if (queueOp && req.method === 'POST') {
        const id = decodeURIComponent(queueOp[2]);
        const msgId = decodeURIComponent(queueOp[3]);
        const op = queueOp[4];
        const result = op === 'withdraw' ? queue.withdraw(id, msgId) : await queue.inject(id, msgId);
        return json(res, 200, result), true;
      }

      // 7. Custom directory groups
      if (pathname === '/api/v1/custom-groups' && req.method === 'GET') {
        return json(res, 200, { customGroups: registry.listCustomGroups() }), true;
      }
      if (pathname === '/api/v1/custom-groups' && req.method === 'POST') {
        const body = await readJsonBody(req);
        return json(res, 201, await registry.createCustomGroup(body.name)), true;
      }
      const cgMatch = /^\/api\/v1\/custom-groups\/([^/]+)$/.exec(pathname);
      if (cgMatch) {
        const cgid = decodeURIComponent(cgMatch[1]);
        if (req.method === 'PATCH') {
          const body = await readJsonBody(req);
          return json(res, 200, await registry.renameCustomGroup(cgid, body.name)), true;
        }
        if (req.method === 'DELETE') {
          return json(res, 200, await registry.deleteCustomGroup(cgid)), true;
        }
      }

      // 8. Hot-pluggable Groups
      if (pathname === '/api/v1/groups' && req.method === 'POST') {
        const body = await readJsonBody(req);
        return json(res, 201, await registry.createGroup({ name: body.name })), true;
      }
      const grpMatch = /^\/api\/v1\/groups\/([^/]+)$/.exec(pathname);
      if (grpMatch) {
        const gid = decodeURIComponent(grpMatch[1]);
        if (req.method === 'PATCH') {
          const body = await readJsonBody(req);
          return json(res, 200, await registry.updateGroup(gid, body)), true;
        }
        if (req.method === 'DELETE') {
          const dissolved = await registry.dissolveGroup(gid);
          queue.clearConversation(gid);
          await readState.clearConversation(gid);
          if (groupMessageStore?.clear) groupMessageStore.clear(gid);
          return json(res, 200, dissolved), true;
        }
      }
      const grpMembers = /^\/api\/v1\/groups\/([^/]+)\/members$/.exec(pathname);
      if (grpMembers && req.method === 'POST') {
        const gid = decodeURIComponent(grpMembers[1]);
        const body = await readJsonBody(req);
        return json(res, 200, await registry.inviteGroupMember(gid, body.sessionId, { nickname: body.nickname })), true;
      }
      const grpMemberDel = /^\/api\/v1\/groups\/([^/]+)\/members\/([^/]+)$/.exec(pathname);
      if (grpMemberDel && req.method === 'DELETE') {
        return json(
          res,
          200,
          await registry.removeGroupMember(decodeURIComponent(grpMemberDel[1]), decodeURIComponent(grpMemberDel[2])),
        ), true;
      }
      const grpSub = /^\/api\/v1\/groups\/([^/]+)\/(messages|search|read)$/.exec(pathname);
      if (grpSub) {
        const gid = decodeURIComponent(grpSub[1]);
        const sub = grpSub[2];
        const group = registry.getGroup(gid);
        if (!group) return errJson(res, 404, 'not-found', `group "${gid}" not found`), true;

        if (sub === 'read' && req.method === 'POST') {
          const body = await readJsonBody(req);
          return json(res, 200, await readState.markRead(gid, body.upToSeq ?? null)), true;
        }
        if (sub === 'messages' && req.method === 'DELETE') {
          const cleared = await registry.clearGroupHistory(gid);
          if (groupMessageStore?.clear) groupMessageStore.clear(gid);
          await readState.markRead(gid, null);
          return json(res, 200, cleared), true;
        }
        if (sub === 'messages' && req.method === 'POST') {
          const body = await readJsonBody(req);
          const submitted = await queue.submit(gid, body);
          if (groupMessageStore?.append) groupMessageStore.append(gid, { sender: 'user', text: body.text ?? '', timestamp: Date.now() });
          await readState.recordIncomingMessage(gid, { fromSelf: true });
          return json(res, 200, submitted), true;
        }
        if (sub === 'messages' && req.method === 'GET') {
          const msgs = groupMessageStore?.list ? groupMessageStore.list(gid) : [];
          return json(res, 200, { internalId: gid, messages: msgs, queue: queue.list(gid) }), true;
        }
        if (sub === 'search' && req.method === 'GET') {
          const q = (url.searchParams.get('q') ?? '').trim().toLowerCase();
          const msgs = groupMessageStore?.list ? groupMessageStore.list(gid) : [];
          const hits = q ? msgs.filter(m => String(m.text ?? '').toLowerCase().includes(q)) : [];
          return json(res, 200, { internalId: gid, query: q, hits }), true;
        }
      }

      // 9. Approvals settlement
      const approvalMatch = /^\/api\/v1\/approvals\/([^/]+)\/answer$/.exec(pathname);
      if (approvalMatch && req.method === 'POST') {
        const approvalId = decodeURIComponent(approvalMatch[1]);
        const body = await readJsonBody(req);
        if (!driverOps.answerApproval && requireAdapters) {
          return errJson(res, 503, 'driver_unavailable', 'approval adapter is not wired'), true;
        }
        if (driverOps.answerApproval) await driverOps.answerApproval(approvalId, body);
        if (body.internalId) await readState.resolvePendingApproval(body.internalId, approvalId);
        return json(res, 200, { settled: true, approvalId }), true;
      }

      // 10. Drivers, Model Catalog, Host Directory Browser & Single-Driver Restart
      if (pathname === '/api/v1/catalog/models' && req.method === 'GET') {
        const data = modelCatalog
          ? await modelCatalog.detect({ workspaces: registry.listWorkspaces() })
          : { detectedAt: Date.now(), engines: {}, workspaceSuggestions: [] };
        return json(res, 200, data), true;
      }
      if (pathname === '/api/v1/fs/dirs' && req.method === 'GET') {
        const reqPath = url.searchParams.get('path') ?? '';
        const data = modelCatalog
          ? await modelCatalog.listHostDirectories(reqPath, { workspaces: registry.listWorkspaces() })
          : { path: '', parent: null, dirs: [], quickRoots: [] };
        return json(res, 200, data), true;
      }
      if (pathname === '/api/v1/drivers' && req.method === 'GET') {
        const drivers = driverOps.listDrivers ? await driverOps.listDrivers() : [];
        return json(res, 200, { drivers }), true;
      }
      const driverRestart = /^\/api\/v1\/drivers\/([^/]+)\/restart$/.exec(pathname);
      if (driverRestart && req.method === 'POST') {
        const name = decodeURIComponent(driverRestart[1]);
        const result = driverOps.restartDriver
          ? await driverOps.restartDriver(name)
          : { driver: name, restarted: true };
        return json(res, 200, result), true;
      }

      // 11. Lightweight Backend Plugins & MCP Admin
      if (pathname === '/api/v1/plugins' && req.method === 'GET') {
        return json(res, 200, { plugins: await pluginAdmin.listPlugins() }), true;
      }
      const plugPatch = /^\/api\/v1\/plugins\/([^/]+)$/.exec(pathname);
      if (plugPatch && req.method === 'PATCH') {
        const body = await readJsonBody(req);
        return json(res, 200, await pluginAdmin.updatePlugin(decodeURIComponent(plugPatch[1]), body)), true;
      }
      if (pathname === '/api/v1/mcp' && req.method === 'GET') {
        return json(res, 200, { mcpServers: await pluginAdmin.listMcpServers() }), true;
      }
      if (pathname === '/api/v1/mcp' && req.method === 'PUT') {
        const body = await readJsonBody(req);
        return json(res, 200, { mcpServers: await pluginAdmin.putMcpServers(body.mcpServers) }), true;
      }

      // 12. Shared Multimodal Memos
      if (pathname === '/api/v1/memos' && req.method === 'GET') {
        const query = url.searchParams.get('q') ?? '';
        const category = url.searchParams.get('category') ?? null;
        return json(res, 200, { memos: await memos.search({ query, category }) }), true;
      }
      if (pathname === '/api/v1/memos' && req.method === 'POST') {
        const body = await readJsonBody(req);
        return json(res, 201, await memos.create(body)), true;
      }
      const memoMatch = /^\/api\/v1\/memos\/([^/]+)$/.exec(pathname);
      if (memoMatch) {
        const mid = decodeURIComponent(memoMatch[1]);
        if (req.method === 'GET') return json(res, 200, await memos.read(mid)), true;
        if (req.method === 'PATCH') {
          const body = await readJsonBody(req);
          return json(res, 200, await memos.update(mid, body)), true;
        }
        if (req.method === 'DELETE') return json(res, 200, await memos.delete(mid)), true;
      }

      return errJson(res, 404, 'not-found', `no such v1 route: ${pathname}`), true;
    } catch (error) {
      const status = Number(error?.status) || (error?.code === 'not-found' ? 404 : error?.code === 'conflict' ? 409 : error?.code === 'bad-request' ? 400 : 500);
      return errJson(res, status, error?.code || 'failed', sanitizeFailureReason(error?.message || 'request failed')), true;
    }
  }

  return {
    handle,
    publishEvent,
    subscribeEvents,
    recentEvents: (afterSeq = 0) => eventLog.filter(e => e.seq > afterSeq),
  };
}
