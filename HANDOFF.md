# Six-agents-go — Engineering Handoff

> **Updated**: 2026-12-24  
> **Repository**: `https://github.com/Sixbaby-3238/Six-agents-go` (branch `main`)  
> **Upstream Base**: `ccch1mneyyy/dsh-Go` `v2.3.3` (`da15c4d81`, AGPL-3.0)  
> **Authoritative Plans**:
> - `docs/DESKTOP_REDESIGN_PLAN.md` (overall architecture, backend daemon, PC shell, compliance)
> - `docs/MOBILE_REDESIGN_PLAN.md` (Android 12 QQ 3-tab shell, single/group chat, shared memo)
> - `design-system/six-agents-go/MASTER.md` (UI/UX Pro Max tokens & contrast rules)

---

## 1. Non-Negotiable Architecture & Product Iron Rules

1. **Strict Frontend-Backend Separation**:
   - `Six-agents-go Daemon` (`runtime/agent-host/bin/six-agents-daemon.js`) is the **sole source of truth** (sessions, groups, read-state red dots, queues, memos, driver lifecycle, context telemetry).
   - Both **Windows PC** and **Android 12** apps are **pure thin clients** communicating exclusively via `/api/v1/*` and `/api/v1/events` WebSocket with mandatory Bearer authentication.
   - Closing the PC GUI window minimizes to system tray and MUST NOT terminate the backend daemon.
2. **Zero-LLM-Proxy Compliance**:
   - Use ONLY official local CLI protocols (`dsh`, `codex`, `agy acp`).
   - NEVER proxy vendor LLM HTTP APIs or expose `/v1/chat/completions`, `/v1/messages`, `/v1/responses`, etc. (`isForbiddenLlmProxyPath` enforces hard HTTP 403 on raw & parsed paths; legacy `agents/gateway.js` is disabled via `disableGateway: true`).
3. **Anti-Hijack & Explicit Object Creation**:
   - Monotonic internal IDs (`S-xxxx` sessions, `G-xxxx` groups). NEVER silently clone (`afresh`) on `writer-held`, offline, or missing native handles.
   - **Zero `[DSH | Codex | Antigravity]` engine-switcher pills on surface lists** (PC or Mobile).
   - Fresh start is a pure empty state. `+ -> 新建会话` is the SOLE place to pick engine/model/effort/workspace; `+ -> 新建群组` takes ONLY group name (members hot-plug via `+` / `-`).
4. **Honest Context Telemetry**:
   - Missing numeric metrics MUST stay `null` and render honestly as `未知` — NEVER fabricate `0` or fake token counts.
5. **100% Side-by-Side Coexistence with Unmodified Original `DSH-go`**:
   - NEVER modify original `DSH-go` installs or `~/.dsh-go` / `~/.dsh` user credentials.
   - `Six-agents-go` runs with completely isolated app identities and data root (`~/.six-agents-go`):
     - Android: `applicationId = io.github.sixbaby.six_agents_go`, label `Six-agents-go`, scheme `sixagents://`
     - Windows: `six_agents_go.exe`, mutex `Local\SixAgentsGoDesktop-*`, `%APPDATA%\Six-agents-go\Six-agents-go\`, Run key `SixAgentsGo`, firewall rule `Six-agents-go 主机`

---

## 2. Completed & Verified State (HEAD `5941e7740`)

| Commit | Milestone | Verified |
| :--- | :--- | :--- |
| `ae8856e37` | **P1 Standalone Backend Daemon** (`six-daemon.js`, `/api/v1/*`, `/api/v1/events` WS, QR single-use pairing + revocation, `InternalRegistry`, `QueueController`, `ReadStateStore`, `ContextInsightSnapshot`, `AgyUsageReader`, `MemoStore` + stdio `MemoMcpLender`, `PluginAdminService`, `ProcessSupervisor`, DSH 401 circuit breaker & cookie reuse, anti-hijack in `peers/rooms/dsh-peer/hub`, GPT-6.3-Astra audit R1–R9 all fixed) | `node --test runtime/tests/six-agents-p1.test.mjs` **15/15 PASS** |
| `54431ee69` | **P0 Flutter Thin-Client Pruning** (removed 2,955 obsolete files of tavern/forum/community/whale_island/pets/companion/etc.; preserved phone local DSH engine, desktop window/tray, voice STT, shared primitives) | `flutter analyze` **0 issues** |
| `b471ce145` | **P2 PC 3-Column + P3 Android 12 QQ 3-Tab** (`app/lib/six/**`, UI/UX Pro Max design system) | `flutter test test/six_thin_client_test.dart` **3/3 PASS** |
| `dd0fdc954` | **Android & Windows App Identity Isolation** (verified via `aapt2 dump badging` & Win32 `VersionInfo`) | Windows x64 EXE + Android arm64 APK built |
| `c0b667768` | **Auto-Detected Model Dropdown + Host Folder Picker + Windows Launchers** (`GET /api/v1/catalog/models`, `GET /api/v1/fs/dirs`, native OS folder picker on local PC + remote host directory browser on Mobile/remote PC, `start-six-daemon.cmd`, `start-six-all.cmd`) | Backend 15/15 + Flutter 3/3 + dual builds |
| `84f041f7b` | **PC Custom Frameless Window Title Bar** (36px draggable title bar, double-click maximize/restore, native Windows-style `_` / `□` / `×` close-to-tray buttons) | Windows EXE built |
| `5941e7740` | **Visual Context Insight Dashboard + Full Per-Engine Commands & Skills Picker** (Ring Gauge, Stacked Composition Bar, Cache Hit Gauge, Timing Phase Bar, Tool Bar Chart, Turn Evolution Timeline, Context Browser, PC 980×740 2-column modal; searchable categorized slash commands + scanned local Skills) | Backend 15/15 + Flutter 3/3 + dual builds |

---

## 3. Immediate Next Priority — P4: Wire Real Live Model Streaming & Live Telemetry

> **Important Note on Current Runtime Behavior**:  
> As of `5941e7740`, `runtime/agent-host/bin/six-agents-daemon.js` starts `startSixDaemon(opts)` with `enableLiveAdapters: false` (architecture/UI shell mode). Submitting a message enqueues it via `QueueController` and updates read state, **but does not yet invoke live `dsh` / `codex` / `agy acp` processes or stream assistant replies back to `six_chat_view.dart`**.

### P4 Concrete Task Checklist

1. **Enable Live Adapters Safely in `six-agents-daemon.js` & `lib/six-daemon.js`**:
   - Add `--live` (or make live adapters default in CLI with `--dry-run` / `--mock` for tests) while keeping `startSixDaemon` unit tests (`enableLiveAdapters = false` by default in library) untouched.
   - **Original `DSH-go` Coexistence**:
     - `codex` and `acp:agy` run as independent child processes with zero conflict with original `DSH-go`.
     - For `dsh`: verify how `createDsh({ dataRoot })` interacts when the user already has original `DSH-go` running. Never kill or hijack original `DSH-go`'s DSH process; either attach safely without claiming shutdown ownership or spawn an isolated `dsh` instance on its own port. Confirm strategy with the user before changing DSH launch behavior.
2. **Bridge Live `AgentHub` Events -> `/api/v1/sessions/:id/messages` & `/api/v1/events` WebSocket**:
   - In `runtime/agent-host/lib/six-daemon.js`, subscribe to `liveHub` session events and:
     - Implement `driverOps.getMessages(session)` returning normalized `SixChatMessage[]` (user messages, streaming/settled assistant text, tool calls/results, errors, timestamps).
     - Forward live events (`session.message.delta`, `session.message.done`, `session.turn.end`, `session.approval.needed`, `session.state`) via `router.publishEvent(...)` so connected PC & Android WebSockets receive real-time pushes.
     - Update `readState.recordIncomingMessage(sid, { fromSelf: false })` on incoming assistant turns & `recordPendingApproval` on tool approvals so cross-device red dots work live.
   - In `app/lib/six/widgets/six_chat_view.dart` & `app/lib/six/state/six_providers.dart`:
     - Listen to live WebSocket streaming events for the open conversation so assistant text streams smoothly into the chat bubble without waiting for manual refresh, and render inline approval cards (`同意 / 拒绝`) backed by `POST /api/v1/approvals/:id/answer`.
3. **Wire Live Context Insight, Progress & Workspace Changes**:
   - Feed actual `liveHub` session events / DSH event logs into `reduceDshEventsToContextInsight(...)` (for DSH) and `buildGenericContextInsight(...)` (for Codex / Antigravity) inside `driverOps.getContextInsight(session)`.
   - Wire `driverOps.getProgress(session)` (active plan/todo steps from `liveHub`) and `driverOps.getChanges(session)` (workspace `git status` / diff summary when `workspacePath` is a git repo).
4. **Wire Hot-Plug Group Chat Dispatch (`G-xxxx`)**:
   - In `POST /api/v1/groups/:id/messages`, parse `@nickname` mentions (or host-member fallback) and dispatch to target member `S-xxxx` sessions through `liveHub`, appending member replies into the group timeline and broadcasting over `/api/v1/events`.
5. **Android 12 Real-Device & Tailscale Funnel E2E Verification**:
   - Install `app-arm64-release.apk` (`io.github.sixbaby.six_agents_go`) side-by-side next to original `DSH-go` on Android 12.
   - Verify Tailscale Funnel forwarding (`https://<node>.ts.net:8443` -> `http://127.0.0.1:18443`), QR one-time pairing from PC `six_agents_go.exe`, 4G/5G remote chat, remote host folder picker, and shared multimodal memo sync (`memo_*` MCP tools).

---

## 4. Key Code Map

### Backend Daemon (`runtime/agent-host/`)
- `bin/six-agents-daemon.js` — CLI entrypoint (`--host`, `--port`, `--data-root`)
- `lib/six-daemon.js` — Daemon bootstrap, HTTP server, `/api/v1/events` WebSocket, live adapter wiring
- `lib/api/v1.js` — Thin-client `/api/v1/*` router + zero-LLM-proxy guard
- `lib/agents/model-catalog.js` — Auto-detect models (`~/.codex/models_cache.json`, `~/.dsh/storages/session_projcache`, `~/.gemini/antigravity-cli/settings.json`), slash commands + local Skills scanner, host directory browser
- `lib/agents/context-insight.js` — Canonical 6-dimension `dsh-context` reducer & honest generic mapper
- `lib/agents/internal-registry.js` — Monotonic `S-`/`G-` registry, workspaces, custom groups, hot-plug groups, device aliases
- `lib/agents/queue-controller.js` — Message queue with explicit `inject` & `withdraw`
- `lib/agents/read-state.js` — Cross-device unread + pending-approval red dots
- `lib/agents/agy-usage.js` — Official `agy usage` quota reader
- `lib/agents/plugin-admin.js` — Backend plugin/MCP config with strict secret redaction
- `lib/memo/{store,mcp-server,memo-mcp}.js` — Shared multimodal memo store & stdio MCP server
- `lib/security/pairing.js` — Single-use QR pairing codes, Bearer token auth, instant device revocation
- `lib/process/{supervisor,health}.js` — Single-driver restart & zero-orphan child tree cleanup
- `runtime/tests/six-agents-p1.test.mjs` — 15-test backend regression suite

### Flutter Thin Client (`app/lib/six/`)
- `six_app.dart` — Platform router (PC `SixDesktopShell` vs Mobile `SixMobileShell`)
- `desktop/six_desktop_shell.dart` — Custom frameless title bar + 3-column DSH layout
- `mobile/six_mobile_shell.dart` — Android 12 QQ 3-tab shell (`消息` / `会话` / `备忘录`), right `+` 3-item menu, left avatar pruned settings keeping phone local DSH `EngineScreen`
- `mobile/six_mobile_chat_page.dart` & `mobile/six_memo_pages.dart` — Mobile chat shell & shared memo pages
- `widgets/six_create_sheets.dart` — `+ 新建会话` (engine, auto-detected model dropdown, dynamic effort dropdown, workspace dropdown + native/remote folder picker), `+ 新建群组`, QR pairing, connect dialog
- `widgets/six_chat_view.dart` — Shared chat composer, queue inject/withdraw, searchable Command & Skills picker, 6/4 bottom tools
- `widgets/six_context_insight_view.dart` — Visual 6-dimension telemetry dashboard + PC 980×740 wide modal
- `widgets/six_settings_drawer.dart` & `widgets/six_plugin_admin_page.dart` — Right 4-tab drawer, group hot-plug settings, backend plugin/MCP admin
- `client/six_api_client.dart` & `state/six_providers.dart` — `/api/v1/*` HTTP + WebSocket client & Riverpod state (with local `~/.six-agents-go/daemon.json` auto-discovery on PC)

---

## 5. Build, Test & Windows Gotchas Quick Reference

```powershell
# 1. Backend tests (15/15)
node --test runtime\tests\six-agents-p1.test.mjs

# 2. Flutter analyze & widget tests (3/3)
Set-Location app
flutter analyze --no-pub lib test\six_thin_client_test.dart
flutter test --no-pub test\six_thin_client_test.dart

# 3. Build Windows x64 Release EXE -> app\build\windows\x64\runner\Release\six_agents_go.exe
flutter build windows --release --no-pub

# 4. Build Android 12 arm64 Release APK -> app\build\app\outputs\flutter-apk\app-arm64-release.apk
flutter build apk --release --flavor arm64 --target-platform android-arm64 --no-pub
```

### Known Windows Build Gotchas (Already Solved Locally, Watch Out on a Second PC!)
1. **Pure-ASCII Paths Only**: Keep the repo, `GRADLE_USER_HOME`, and Android `cmake.dir` (in gitignored `app/android/local.properties`) on **real pure-ASCII paths** (not junctions pointing to Chinese directories, as Java `toRealPath()` breaks Gradle 9 Kotlin DSL & Ninja on Windows GBK codepage).
2. **Windows Developer Mode**: Required for Flutter plugin symlinks (`ms-settings:developers`; on Windows 10 it's under `更新和安全 -> 开发者选项`).
3. **Visual Studio Build Tools ATL**: Install `Microsoft.VisualStudio.Component.VC.ATLMFC` alongside `VCTools`, otherwise `flutter_secure_storage_windows` fails with missing `atlstr.h`.
4. **Always Pass `--flavor arm64`** for `flutter build apk` (the repo defines `arm64` and `x64` product flavors).
5. **Double-Clicking `.js` on Windows**: Launches `wscript.exe` (Windows Script Host), NOT Node.js. Use `start-six-daemon.cmd` or `start-six-all.cmd`.
6. **Git Push Auth**: Use `GIT_TERMINAL_PROMPT=0` with `git -c credential.helper= -c credential.helper="!gh auth git-credential" push origin main` to avoid interactive GCM popups.
