# Six-agents-go · 手机端改造计划与实现架构任务文档

> **文档定位**：本文件与 [`docs/DESKTOP_REDESIGN_PLAN.md`](DESKTOP_REDESIGN_PLAN.md) 共同构成 `Six-agents-go` 的**唯一权威产品与技术基线（Single Source of Truth）**。任何后续接手的 AI Agent 或开发者，通读这两份文档即可完整理解“双端要做什么、绝不做什么、前后端如何彻底分离、每个界面长什么样、背后每套数据模型与实现逻辑如何运转”。  
> **当前状态**：手机端与电脑端产品需求、前后端分离总架构、合规红线与插件裁剪口径均已由项目发起人（六娃桑）确认封板。  
> **目标平台**：**Android 12（arm64 APK）**（不背负 iOS `.ipa` / 纯血鸿蒙 `.hap` 的构建与适配包袱）。  
> **Fork 基线**：基于上游 `dsh-Go` `v2.3.3`（提交 `da15c4d81`，AGPL-3.0；采用严格前后端分离架构：独立常驻后端 `runtime/agent-host/` + 薄前端客户端 `app/`）。

---

## 一、核心愿景与防跑偏铁律（北极星宪章）

### 1.1 一句话愿景
> **「让正确的 UI 通过正确的方式展现在正确的地方。」**

放弃原版 `dsh-go` 堆叠过多花哨外围功能的重型外壳，以用户最习惯、零学习成本的 **QQ 移动端交互逻辑** 重构手机端；底层以 **统一软件内 ID** 为核心，实现多 Agent（DSH / Codex / Antigravity 等）单聊、热插拔群聊、高密度上下文透明洞察、以及人机共享多模态备忘录。

### 1.2 绝对不可违背的铁律（反目标 / Guardrails）
1. **绝不静默造分身顶包**：任何后端会话因临时写锁占用（如 Codex `thread-store conflict`、DSH `session/writer-held`）或网络抖动导致握手失败时，**严禁**像原版 `runtime/agent-host/lib/agents/peers.js`（`try { driver.open(...) } catch { afresh?.(); }`）那样静默开启新会话覆盖旧绑定。必须明示状态（占用中 / 离线 / 待重试），仅允许用户主动重试或显式重绑。
2. **软件内一切交互只认「软件内 ID」**：所有外部模型会话接入本软件后，统一由本软件分配一套独立的软件内 ID；单聊、群聊成员绑定、热插拔、分组、未读、跳转、跨 Agent 通信全部以软件内 ID 交互，**不再让人或 Agent 猜各家 CLI 原生会话 ID**。
3. **上下文数据绝对诚实**：【上下文视窗】对 DSH 暴露字段全部吃满（信息丰富度对标 `dsh-context`）；其他后端尽力映射；**后端未提供的参数必须明确显示 `未知`，严禁编造、猜测或随便填一个默认值**。
4. **坚持克制减法，连根拔除冗余**：明确砍掉的功能（酒馆、鲸屿/鲸鱼娘 3D 小屋、宠物、伙伴小屋、图像与视频生成、重型前端插件生态/创意工坊/WebView 岛/原生槽位、社区论坛、问 AI 帮助、外部分享链、旧壳切换、多余群开关等）必须 **UI 入口 + 后台服务 + 状态存储一并清除**，不留僵尸后台。**仅保留极轻量的「后端插件 & MCP 开关管理页」**（几百行薄视图，用于启停 DSH 后端已装插件与管理 MCP）。
5. **保留手机端「本机引擎」**：虽然整体追求轻量，但**必须保留手机端本机 DSH 引擎能力**，用于在手机本地读取手机文件、协助排查问题（在架构上它等价于运行在手机本地的同协议轻量后端节点，同样遵守严格前后端分离）。
6. **彻底消灭表层「引擎切换栏」**：原版侧边栏顶部的 `[DSH] [Codex] [Antigravity]` 引擎切换胶囊**永远消失**。会话表层（消息列表、工作区、分组、群聊）不按引擎隔离、也不显示该会话跑在哪个引擎上——所有会话平级同框。
7. **严格「显式创建对象」原则（零隐式空白草稿）**：首次打开且无旧会话时，界面就是**纯空的**，绝不允许“进门有个空白聊天框、随便发句话自动注册新会话”。必须通过右上角 `+` 显式新建会话/群组，才有可对话的对象；**引擎仅在「新建会话」页面显示与选择**。
8. **彻底摆脱上游第三方中继**：不依赖上游 `chimneys.ai` 中继服务器；网络通信走自控的 **Tailscale 内网直连（双 PC）+ Tailscale Funnel 空闲公网端口 HTTPS/WSS（免装 Tailscale 的手机 4G/5G 直连）**，并强制扫码配对鉴权，严禁将任何真实域名、设备 IP 或凭据提交至仓库。
9. **子进程生命周期严管、防 Cookie 滚爆与后端防假死（血泪教训）**：宿主启动或接管的外部后端进程（`dsh web`、`codex app-server`、`agy acp` 等）必须通过 **Windows Job Object / 进程树强绑定生命周期**，退出或重启时彻底清理，**绝不遗留无端口僵尸孤儿进程**；对 `dsh web` 的健康探活在首次通过 `GET /?token=...` 换得 `dsh-auth-*` 会话 cookie 后必须复用该 cookie 探测，**绝不反复发 `/?token=...` 撑爆 `~/.dsh/.credentials.yaml`**；同时禁止仅凭“进程存在”就谎报“已连接”，必须结合真实端口/心跳探活与回合卡死（`working` 无响应）检测，在界面明示异常状态并提供**一键单后端重启（不伤其他会话）**能力。
10. **严格前后端分离 & 零反代合规铁律**：手机端与 PC 端均为纯薄前端（只负责展示从后端抓取/订阅的数据与回传用户指令，绝不私存真相源或直接拉起 CLI）；后端仅通过官方公开协议（`agy acp` / `codex app-server` / `dsh web|acp`）交互，**严禁任何 API 反代或暴露通用模型代理端点**（详见 [`docs/DESKTOP_REDESIGN_PLAN.md`](DESKTOP_REDESIGN_PLAN.md)）。

---

## 二、核心底层架构与实现逻辑

在任何 UI 页面改造之前，先确立支撑整套手机端的 **五大底层支柱**。

```mermaid
flowchart TB
    subgraph MobileApp["手机端 Flutter App (QQ 交互壳)"]
        TabMsg["Tab 1: 消息<br/>时间序 / 红点聚合 / 设备条"]
        TabSes["Tab 2: 会话<br/>工作区 / 分组 / 群聊"]
        TabMemo["Tab 3: 备忘录<br/>人机共享多模态笔记"]
        Chat["聊天页 (单聊 / 群聊)"]
        SingleSet["单聊设置 (信息/进度/改动/用量)"]
        GroupSet["群聊设置 (热插拔/主持/昵称)"]
        GlobalSet["全局设置 (DSH 精简风)"]
    end

    subgraph CoreHost["宿主核心层 (runtime/agent-host + 手机本机引擎)"]
        IdReg["统一软件内 ID 注册表<br/>internalId <-> nativeHandle"]
        RoomEng["热插拔群聊引擎<br/>成员插拔 / 主持 / 昵称 / 清历史"]
        CtxProj["上下文洞察投影器<br/>ContextInsightSnapshot"]
        MemoSvc["共享备忘录服务 + MCP 工具<br/>搜 / 看 / 改 / 写"]
        ReadState["未读与待审批状态机<br/>unreadCount + pendingApprovals"]
        DevReg["设备展示名映射表<br/>deviceId -> displayAlias"]
    end

    subgraph Backends["外部与本地 Agent 后端"]
        DSH["DSH (本地/远程)<br/>含 dsh-context 级事件源"]
        Codex["Codex CLI"]
        Agy["Antigravity (agy)"]
        Other["其他 ACP/CLI 后端"]
    end

    MobileApp <--> CoreHost
    CoreHost <--> Backends
```

### 2.1 支柱一：统一软件内 ID 抽象层（Session & Group Registry）

**解决的痛点**：原版 `dsh-go` 在房间日志与界面交互中直接透传各后端原生句柄（如 `codex/01a29e62-...`、`acp:dsh/session-27eddf39-...`、`acp:agy/00a94af4-...`），导致人与 Agent 难以识别彼此，且一旦原会话被外部客户端占着写锁，`peers.js` 便静默 `afresh` 覆盖句柄，把正版会话永久顶包成空壳分身。

**实现逻辑**：
- 在宿主侧持久化维护 `registry/sessions.json` 与 `registry/groups.json`，每个接入的会话分配唯一、短小、稳定且不可变的 **软件内 ID**（例如 `S-0001` 风格，群聊为 `G-0001` 风格）。
- **核心元数据模型**：
  ```json
  {
    "internalId": "S-0001",
    "title": "星璃",
    "backend": "acp:agy",
    "hostId": "pc-main",
    "nativeHandle": "acp:agy/00a94af4-3390-4cd4-8773-e062cf6bb33d",
    "workspacePath": "D:\\AI专用空间\\AI合租房",
    "customGroupId": "grp_roommates",
    "archived": false,
    "connectionState": "online",
    "createdAt": 1797958453451,
    "updatedAt": 1798023259781
  }
  ```
- **错误分级与反顶包机制**（改造 `runtime/agent-host/lib/agents/peers.js` 与 `rooms.js`）：
  1. **临时冲突 / 不可达**（`writer-held`、`thread-store conflict`、`ECONNREFUSED`、超时）：**绝不触发 `afresh`**；将 `connectionState` 标为 `busy_elsewhere` / `offline`，向 UI 透出明确原因与“重试连接”入口，保留原有 `internalId <-> nativeHandle` 绑定不变。
  2. **原生会话确已不存在**（明确 `not-found`）：同样**不静默替换**，标记为 `missing`，交由用户决定“重新绑定原生会话”或“移出/删除”。
- **DSH 默认路由修复**（`runtime/agent-host/lib/agents/dsh-peer.js` / `peer-defaults.js`）：新建 `acp:dsh` 会话时自动继承已登录的 `deepseek-account` 路由与有效默认模型，杜绝因 `defaults.json` 为空而撞上 `deepseek-official` 报缺 `DEEPSEEK_API_KEY`。
- **Peers MCP 协议升级**（`runtime/agent-host/lib/agents/peers-mcp.js` / `peer-tools.js`）：暴露给 Agent 互相发现与通信的工具统一优先返回并接受 `internalId`（如 `S-0001`、`G-0001`），底层再查表翻译到 `nativeHandle`。

### 2.2 支柱二：热插拔群聊引擎（Hot-Pluggable Group Engine）

**核心能力**：
- 群成员列表绑定的是 **`internalId` 集合** + 每个成员在本群独立的 **`groupNickname`**（群昵称，可随时由用户在群聊设置里修改，取代默认随机代号）。
- **热插拔邀请（`+`）**：从所有未归档的已有单聊（按 `internalId`）中勾选拉入群，**直接绑定真身，不新建分身**。
- **热插拔移除（`-`）**：将指定 `internalId` 移出群成员列表，**仅停止群消息投递，不归档、不删除该成员原本的单聊**。
- **主持人强约束**：`hostMemberId` 必须属于当前在群成员集合；当主持人被移出群时自动清空 `hostMemberId` 并提示重新指定。
- **删除聊天记录（清空群上下文）**：清空该群历史记录并重置群内各成员的群上下文游标（`told` / `since`），完整保留群本身、成员名单、群名称、群昵称与主持人设置，专门用于给长群聊上下文减压。
- **解散群聊**：销毁该群记录及消息历史，不影响群内各成员独立存在的单聊。

### 2.3 支柱三：诚实分级上下文视窗协议（`ContextInsightSnapshot`）

**信息丰富度标杆**：开源 DSH 插件 `dsh-context`（`bowenliang123/dsh-context` v0.98.0），通过归约 `@deepseek-ai/dsh-session` 事件流（`surface`、system prompt `sections`、工具定义、`requests`、`spans` 耗时、`fileOps`、`commands`、`events`、`usage`）呈现 6 大维度全貌（**去除原插件的广告/推介卡片，只保留纯数据与视图**）。

**统一数据契约（Host -> Client）**：
```ts
type Nullable<T> = T | null; // null 在 UI 层一律明确展示为「未知」，严禁填假默认值

interface ContextInsightSnapshot {
  sessionInternalId: string;
  backend: string;
  capabilities: {
    hasBreakdown: boolean;
    hasTimingSpans: boolean;
    hasTimeline: boolean;
    hasBrowser: boolean;
  };
  overview: {
    turns: Nullable<number>;
    steps: Nullable<number>;
    skillsLoaded: Nullable<number>;
    modelReplies: Nullable<number>;
    events: {
      injects: Nullable<number>;
      compactions: Nullable<number>;
      prunes: Nullable<number>;
    };
    ioCounts: Nullable<{ user: number; read: number; write: number; search: number }>;
    toolCallDist: Nullable<Array<{ name: string; count: number }>>;
    commandExecDist: Nullable<Array<{ name: string; count: number }>>;
    fleetCost: Nullable<{ totalTokens: number; costText: Nullable<string>; subAgents: number }>;
  };
  tokenStats: {
    cumulativeTokens: Nullable<number>;
    cacheHitRate: Nullable<number>; // 0..1
    categories: Nullable<{
      systemPrompt: Nullable<number>;
      toolDefs: Nullable<number>;
      userMessages: Nullable<number>;
      injected: Nullable<number>;
      skillInjected: Nullable<number>;
      toolCalls: Nullable<number>;
      reasoning: Nullable<number>;
      reply: Nullable<number>;
    }>;
  };
  timingStats: {
    activeDurationMs: Nullable<number>;
    tokensPerSecond: Nullable<number>;
    phases: Nullable<{
      modelWaitMs: Nullable<number>;
      reasoningMs: Nullable<number>;
      replyMs: Nullable<number>;
      toolArgsMs: Nullable<number>;
      toolExecMs: Nullable<number>;
      overheadMs: Nullable<number>;
    }>;
  };
  currentContext: {
    usedTokens: Nullable<number>;
    windowLimitTokens: Nullable<number>;
    usageRatio: Nullable<number>;
    segments: Nullable<Array<{ key: string; label: string; tokens: number; ratio: number }>>;
  };
  timeline: Nullable<Array<{
    turn: number;
    step: number;
    timestamp: number;
    actualTokens: Nullable<number>;
    outputTokens: Nullable<number>;
    cacheRate: Nullable<number>;
    tps: Nullable<number>;
    durationMs: Nullable<number>;
    userPreview: Nullable<string>;
    replyPreview: Nullable<string>;
    segments: Nullable<Record<string, number>>;
  }>>;
  browser: Nullable<{
    groups: Array<{
      key: 'system' | 'tools' | 'user' | 'inject' | 'skill' | 'assistant' | 'tool_result';
      label: string;
      itemCount: number;
      estimatedTokens: Nullable<number>;
      ratio: Nullable<number>;
      items: Array<{ id: string; title: string; tokens: Nullable<number>; content: string; deltaTag?: string }>;
    }>;
  }>;
}
```

**采集原则**：
- **DSH 后端（本地及远程）**：复用 `dsh-context` 同源事件归约逻辑，6 大维度 100% 吃满。
- **Codex / Antigravity / 其他后端**：由各后端 driver 尽力填充实际暴露的数据（轮次、步骤、改动文件、已用 Token、窗口上限、缓存命中等），未提供的字段严格输出 `null` → UI 明确展示 `未知`。

### 2.4 支柱四：人机共享多模态备忘录内核（Shared Multimodal Memo）

**核心目标**：人能写字、画草图、勾待办、拍照/传图、挂附件、录语音给 Agent 看；**所有接入的 Agent 都能搜、能看、能改、能写**。

**存储架构（宿主侧统一落盘，手机/电脑双端同步）**：
```text
memos/
├── index.json               # 轻量元数据索引（id, title, category, updatedAt, snippet, todoSummary）
└── <memoId>/
    ├── note.json            # 结构化块文档（文本与极简格式、待办项 checked 状态、图片/手绘/附件/录音引用）
    ├── note.md              # 自动同步生成的纯 Markdown 投影（供 Agent 快速检索与阅读）
    └── assets/
        ├── sketch_01.png    # 手绘草图
        ├── photo_01.jpg     # 拍照/图片
        ├── file_01.pdf      # 附件文件
        ├── audio_01.m4a     # 原始录音
        └── audio_01.txt     # 录音转写文本（走现有语音转文字管线，供 Agent 直接阅读）
```

**面向所有 Agent 的统一工具集（通过宿主 MCP 注入，与 `peers` 同级）**：
- `memo_search(query?, category?, limit?)`：全文检索标题、正文、待办、录音转写与附件名。
- `memo_read(memoId)`：返回完整正文、待办项 ID 与勾选态、图片/手绘/附件可读路径、以及录音转写文本。
- `memo_create(title, content, category?)`：Agent 创建新备忘录。
- `memo_update(memoId, patch)`：Agent 修改标题/分类、更新正文或按待办项 ID 勾选/取消待办。

**前端实现策略**：手机自带系统备忘录处于封闭沙盒，Agent 无法读写且难以跨端同步；因此在 Flutter 内组合**成熟轻量开源组件**（极简块编辑器仅开放颜色/字号/粗体/斜体 + 轻量涂鸦画板导出 PNG + 系统相机/文件/录音调用）直接内嵌，外观保持普通手机自带备忘录般的极致简约。

### 2.5 支柱五：红点聚合、排队消息控制、设备展示名与 CLI 命令发现
- **未读与待审批统一红点**：每个单聊/群聊实时统计 `unreadMessageCount + pendingApprovalCount`（待批准/审核项）。列表项与底部「消息」Tab 以数字红点展示；进入查看并处理/回复后红点清零消失。
- **排队中的消息控制（双端通用刚需）**：当 Agent 正在执行当前回合、用户新发消息进入排队状态时，每条排队消息必须提供清晰的快捷开关：
  - **直接插入**：立即插队注入/打断当前执行，使 Agent 马上看到新指令；
  - **直接撤回**：一键取消排队（删除或退回输入框继续编辑），绝不让过时消息被迫排队错位发出。
- **在线设备展示名映射**：维护 `deviceAliases: Map<deviceId, displayName>`。用户重命名设备**仅影响展示名字**，不修改底层 `deviceId`、网关身份或路由。
- **CLI `/xxx` 命令列表**：各后端 driver 暴露 `listCommands(nativeHandle)` 返回当前 CLI 支持的全部 `/xxx` 斜杠命令及说明；在聊天页点击某条命令后**自动填入输入框，但不直接发送**。
- **后端进程树托管与健康探活**：宿主拉起所有子后端（`dsh web`、`codex`、`agy`）时挂载 Job Object / 退出钩子确保随宿主退出零孤儿残留；周期性校验真实监听端口与会话回合心跳，区分「真实在线 / 端口失效僵尸 / 回合长时间卡死（working 超时）」，并在设置/诊断区提供针对单个后端的「安全重启」开关（仅重启故障后端，不影响其他在线室友）。

### 2.6 支柱六：自控网络与免装 Tailscale 手机直连架构（双 PC + 单手机）

**真实使用拓扑约束**：服务 **2 台电脑（均已安装 Tailscale）+ 1 台无法安装 Tailscale 的 Android 12 手机**，且彻底脱离上游第三方中继服务器。

**实现方案**：
- **两台电脑之间**：直接通过 **Tailscale 固定内网 IP** 互联同步宿主状态与跨机 Agent 路由。
- **手机（4G/5G 或任意 Wi-Fi）连接电脑**：利用 Tailscale Funnel 官方提供的空闲公网端口（`8443` / `10000`，避开已被占用的 `443`），将电脑本地 `agent-host` 的 HTTP + WebSocket（WSS）入口经由 Funnel 暴露为自带正规 TLS 证书的 `https://<node>.<tailnet>.ts.net:<port>` 端点：
  - 手机**无需安装 Tailscale**，4G/5G 下直接通过 HTTPS/WSS 稳定直连电脑；
  - 同一局域网 Wi-Fi 下可自动优先探测并切换局域网直连，切出外网无缝回退 Funnel WSS 端点；
  - *(注：Tailscale Funnel 仅支持 HTTPS/WSS 而不转发裸 SSH 22 端口，因此通信层直接走宿主原生 HTTPS/WSS，比套 SSH 更原生省电。)*
- **公网端点安全铁律**：
  - 因为 Funnel 端口对公网可达，宿主网关**所有 HTTP 与 WebSocket 端点必须默认拒绝未认证请求（401/403）**；
  - 通过主界面右上角 `+ → 扫一扫` 完成一次性配对（电脑端生成包含临时配对码与 Funnel 端点 URL 的二维码），握手后签发高熵长效设备 Token（存放在手机 `flutter_secure_storage`）；
  - 任何真实的 `*.ts.net` 域名、内网 IP 与设备 Token **仅存在于本地配置，严禁硬编码或提交至 Git 仓库**。

---

## 三、手机端完整信息架构与页面规格

### 3.1 导航拓扑总览

```mermaid
flowchart LR
    subgraph BottomTabs["主框架底部 3 个选项卡（无「频道」）"]
        T1["Tab 1: 消息"]
        T2["Tab 2: 会话"]
        T3["Tab 3: 备忘录"]
    end

    TopLeft["顶栏左上角头像"] --> GlobalSettings["全局设置页（DSH 精简风）"]
    TopPlus["顶栏右上角 + 气泡<br/>新建会话 / 新建群组 / 扫一扫"] --> Action["创建 / 扫码连接"]

    T1 --> DeviceMgr["在线设备列表 / 重命名展示名"]
    T1 --> SingleChat["单聊页"]
    T1 --> GroupChat["群聊页"]

    T2 --> SubWS["子 Tab 1: 工作区"]
    T2 --> SubGrp["子 Tab 2: 分组"]
    T2 --> SubRoom["子 Tab 3: 群聊"]
    SubWS --> SingleChat
    SubGrp --> SingleChat
    SubRoom --> GroupChat

    SingleChat --> SingleSetting["单聊三横杠设置<br/>信息 / 进度 / 改动 / 用量"]
    SingleChat -- "工具栏【上下文视窗】" --> SingleUsage["直达「用量」Tab<br/>(dsh-context 级视窗)"]
    SingleSetting --- SingleUsage

    GroupChat --> GroupSetting["群聊三横杠设置<br/>热插拔 / 主持 / 昵称 / 查记录"]

    T3 --> MemoEdit["单篇备忘录编辑页"]
```

---

### 3.2 Tab 1 · 主界面「消息」（QQ 主页逻辑）

| 区域 | 规格与行为 | 明确砍掉 |
| :--- | :--- | :--- |
| **顶栏左（头像区）** | 头像 + 名称 + 在线状态，点击进入**全局设置页**。 | — |
| **顶栏右（`+` 按钮）** | 点击弹出气泡菜单，**仅保留 3 项**：<br/>1. `新建会话`<br/>2. `新建群组`<br/>3. `扫一扫` | 创建频道、加好友/群、传文件、收付款等全部去掉 |
| **搜索栏** | **无**（主界面顶部不要搜索框）。 | 搜索框 |
| **在线设备栏** | 紧接顶栏下方，显示当前登录的电脑/手机设备，点击进入设备列表并支持**重命名已有设备（仅影响展示名）**。 | — |
| **会话/群组主列表** | 混合展示所有单聊与群聊，**严格按最近活跃时间倒序排列**；点击直接进入对应聊天页。**表层绝不显示所属引擎，也彻底去掉原版顶部 `[DSH / Codex / Antigravity]` 引擎切换栏**。首次打开且无旧会话时列表为**纯空状态**（绝不自动生成空白草稿会话）。左侧头像右上角以**数字红点**显示「未读消息 + 需要我看（待批准/审核）」总数，处理/回复后红点消失。 | 杂乱勋章/推广项；顶部引擎切换栏；空白默认对话 |
| **底部导航栏** | **仅保留 3 个选项卡**：<br/>1. **消息**（带全局聚合数字红点）<br/>2. **会话**<br/>3. **备忘录** | 原 QQ「频道」选项卡 |

---

### 3.2.1 显式创建流程（右上角 `+` 气泡三大入口）

> **核心铁律**：软件内不存在“无会话直接聊天自动建会话”的隐式逻辑；一切对话对象必须先经由 `+` 显式创建。

1. **`新建会话`（引擎配置唯一入口）**：
   - 表单集中配置该会话的全部启动参数：**引擎（DSH / Codex / Antigravity 等，且引擎仅在此页面显示与选择）**、**目标主机**（本机引擎 / 远程电脑）、**模型**（平时自动填默认值）、**思考强度**（平时自动填默认值）、**工作区**（未选则归入「默认工作区」），以及可选的会话标题与自定义分组。
   - 提交创建后，宿主为其分配**软件内 ID** 并生成正式会话对象，随后即可进入对话。
2. **`新建群组`（极简表单）**：
   - **只需填写一个「群组名称」即可直接创建**（无需在建群时强制勾选成员；建完群后随时在群聊三横杠设置页热插拔邀请/移除成员）。
3. **`扫一扫`**：
   - 扫描电脑端生成的配对二维码，导入目标主机的连接端点（如 Tailscale Funnel `8443`/`10000` WSS 地址）并完成安全鉴权绑定。

---

### 3.3 Tab 2 · 「会话」（原 QQ 联系人位）

| 区域 | 规格与行为 | 明确砍掉 |
| :--- | :--- | :--- |
| **顶栏** | 左上保持头像入口；中间干净显示标题或留白；右上**保持与主界面完全一致的 `+` 按钮**（弹出同样 3 项气泡，不换图标）。 | 「扩列 / 联系人」双切页；更换右上图标 |
| **二级子选项卡** | **固定保留 3 个（无需重复的全铺单聊版）**：<br/>1. **【工作区】**：折叠分组树（`▼`/`▶` + 工作区名 + 计数），展示按工作区归类的单聊；**未指定工作区的统一显示在「默认工作区」分组下**。<br/>2. **【分组】**：折叠分组树，展示按用户**自定义分组**归类的单聊（与文件夹路径无关）。<br/>3. **【群聊】**：**直接平铺展示全部群聊**。 | 「频道」「设备」；全铺「好友」；群聊下「我创建的/我管理的/我加入的」折叠分组 |

---

### 3.4 聊天页（单聊 & 群聊统一骨架）

#### A. 单聊页
- **顶栏**：
  - 左侧：回退按钮 `<`（退回主界面）。
  - 居中：**去掉“我是谁”相关信息**，改为居中显示：**会话名称 / 所选模型 / 连接状况**。
  - 右侧：**去掉小幽灵按钮**，**仅保留三横杠 `≡`**（进入单聊设置页）。
- **对话区**：标准聊天气泡；思考过程、工具调用折叠块、审批/确认卡片 **沿用 `dsh-go` 现有 UI 实现**。
- **排队消息条（单聊/群聊通用）**：当 Agent 正在回复/执行而用户又发了新消息进入排队队列时，每条排队消息提供明确的快捷开关：**「直接插入」**（立即插队注入/打断当前执行）与 **「直接撤回」**（取消排队或退回输入框编辑）。
- **底部输入区与工具栏（固定 6 个图标）**：
  - 上排：输入框 + `发送`（生成中切换停止）。
  - 下排（左到右）：
    1. **语音**（走 `dsh-go` 现有语音转文字，让模型理解）
    2. **发图**
    3. **拍照**
    4. **【上下文视窗】**（点击**直接跳转至单聊三横杠设置页的「用量」选项卡**）
    5. **【命令】**（列出当前会话所属 CLI 支持的全部 `/xxx` 命令，点击后**自动填入输入框，但不直接发送**）
    6. **`+` 发文件**

#### B. 群聊页（与单聊页的精确差异）
- **顶栏居中**：**仅显示群名**，不再显示成员连接状态。
- **顶栏右侧**：三横杠 `≡` 进入**群聊设置页**。
- **输入区**：支持 `@` 提及群内成员。
- **底部工具栏**：**去掉【上下文视窗】和【命令】**，仅保留 4 项：**语音 / 发图 / 拍照 / `+` 发文件**。

---

### 3.5 三横杠设置页 · 第一种：单聊设置页

沿用 `dsh-go` 会话详情面板风格（UI 风格全端统一），顶部 **4 个选项卡**：`信息` / `进度` / `改动` / `用量`。

1. **`信息`**：
   - 头部：会话标题 + **软件内 ID**（位于标题下方，支持点按复制）+ 总轮次统计。
   - 概览卡片：用时、步骤、改动文件数、`tokens/秒`（不传时标 `未知`）、上下文进度条与缓存命中率。
   - 设置与操作列表：
     - **更改会话标题（备注）** `>`
     - **更改会话分组** `>`
     - 工作区、主机、当前渠道 `>`、模型 `>`、思考深度 `>`、权限模式 `>`、版本、终端 `>`、Agent 设置 `>`、换个 Agent 接着做 `>`
     - **归档会话** `>`（明确原「结束会话」语义为归档会话）
     - **【删除会话】**（最底部，**红字**高危操作，二次确认后删除，UI 风格统一）
   - 底部保留简洁的「进度」预览卡片（点 `>` 切到 `进度` Tab）。
2. **`进度`**：完整待办列表与进度条。
3. **`改动`**：改动文件数、总增删行数与逐文件 Diff 列表。
4. **`用量`（即【上下文视窗】）**：
   - 聊天栏【上下文视窗】按钮直接跳转至此。
   - 移动端采用清晰分段卡片呈现对标 `dsh-context` 的 6 大模块（去除推介广告）：**上下文统计**、**Token 统计**、**耗时统计**、**当前上下文构成**、**上下文时间线**、**上下文浏览器**。
   - 遵循数据诚实铁律：DSH 暴露字段全部吃满；其他后端尽力展示；不传的参数一律明确标注 `未知`。

---

### 3.6 三横杠设置页 · 第二种：群聊设置页

| 区块 | 规格与行为 | 明确砍掉 |
| :--- | :--- | :--- |
| **顶栏** | 返回 `<` + 标题「聊天信息」。 | 右上角三个点 `...`（外部分享加群链接） |
| **头部群卡片** | 群头像 + 群名 + **软件内群 ID**（支持复制）。 | 二维码、「可被搜索」标签 |
| **群成员区（最核心）** | 展示成员头像与群昵称 + 总人数 `N人 >` + **`+` 邀请（按软件内 ID 热插拔拉入已有单聊）** + **`-` 移除（热插拔移出群，不删单聊）**。 | — |
| **基础与管理** | - **群名称** `>`（修改群名）<br/>- **群管理** `>`（**专门用于设置主持人，且只能从已在群内的会话里选择**） | 群备注、群公告、Q 群管家、群应用、群快捷栏、个性设置 |
| **记录搜索** | **查找聊天记录** `>`（很有用；一期如实现复杂可先仅支持搜索文字）。 | — |
| **开关组** | **全部移除**。 | 设为置顶、隐藏会话、消息免打扰、消息通知设置 |
| **群成员昵称** | 改造为展开式菜单，允许用户**修改群内各个成员的昵称**（如自定义替代默认的“广陵/冬至/立夏”）。 | — |
| **底部危险区** | 1. **删除聊天记录**（减轻长群聊上下文压力）<br/>2. **解散群聊**（红字，方便随时解散重开） | — |

---

### 3.7 Tab 3 · 「备忘录」（简约多模态人机共享笔记）

- **列表页**：顶部分类下拉（如 `全部笔记 ▼`）+ `搜索笔记` + 简约卡片列表（标题 / 时间 / 摘要）+ 右下角悬浮 `+` 新建按钮。
- **编辑页**：顶栏（返回 / 撤销 / 重做 / 完成）+ 标题 / 时间 / 分类下拉 + 正文编辑区 + 底部 6 项工具栏（从左到右）：
  1. **画图**（手绘草图保存图片插入正文）
  2. **添加待办**（正文插入空圆圈，点击变对勾）
  3. **极简文字格式**（仅调整颜色、大小、粗体/斜体）
  4. **拍照 / 图片**
  5. **附件（文件类）**
  6. **录音**（留存音频并可配合转写供 Agent 理解）
- **核心能力**：所有接入的 Agent 通过 `memo_*` 工具能够**搜、看、改、写**。

---

### 3.8 全局设置页（主界面左上角头像进入）

沿用 DSH 设置页风格，**UI 入口与后台服务同步裁剪**：

| 分组 | 明确保留 | 明确连根砍掉（含对应后台服务） |
| :--- | :--- | :--- |
| **顶部** | 账号/余额信息卡；**本机引擎状态卡（保留，支持手机端读本地文件排障）** | **`鲸屿 · 专属 3D 小屋`** |
| **AI** | `模型`、`Agent`、`权限`、`个性化` | — |
| **能力** | `手机操控`、`联网搜索`、**`插件与 MCP`（极简版：仅后端已装插件启停开关/基础配置与 MCP 管理）** | **`图像与视频`**、**重型前端插件生态（创意工坊市场 / WebView 岛 / 画布 / 20+ 原生槽位）** |
| **外观** | `主题`、`对话字号`、`完成后收起过程` | **`宠物`**（鲸娘 / 宠物小插件） |
| **通用** | `语言`、`通知`、`语音`、`性能`、`后台运行`、`系统权限` | **`界面`**（旧壳切换）、**`隐私与分享`**（外部分享链） |
| **主机** | **`本机引擎`**（保留）、`远程主机`、`引擎参数` | — |
| **帮助与关于** | `诊断`、`关于` | **`使用帮助（问 AI）`**、**`社区`**（论坛） |
| **全局隐性重型模块** | — | **`酒馆（tavern）`**、**`伙伴小屋（companion）`**、**`鲸鱼娘`**、**`宠物（pets）`**、**`创意工坊（workshop）`**、**`社区论坛（forum/community）`** |

---

## 四、仓库代码裁剪与实现落点映射

基于当前 `Six-agents-go`（`da15c4d81`）实际目录结构的精确施工清单：

### 4.1 明确连根删除的目录与文件
- **Flutter 客户端 (`app/lib/`)**：
  - `[DELETE]` `whale_island/`、`ui/whale_island/`（鲸屿 3D 小屋）
  - `[DELETE]` `pets/`、`ui/pets/`（鲸娘与桌宠）
  - `[DELETE]` `tavern/`、`ui/tavern/` 及 `packages/dsh_tavern/`（酒馆）
  - `[DELETE]` `companion/`、`ui/companion/`（伙伴小屋 70+ 文件与常驻看屏后台）
  - `[DELETE]` `forum/`、`ui/forum/`、`ui/community/`（论坛社区）
  - `[DELETE]` `workshop/`、`ui/workshop/`、`plugins/`、`ui/plugins/`（连根切除 34,000+ 行重型前端插件槽位、WebView 岛、画布与创意工坊市场；改为新建几百行的极简 `ui/plugins_lite/` 仅对接后端插件启停与 MCP 管理 API）
  - `[DELETE]` `share_code/`、`share_hosted/`、`ui/share_code/`、`ui/share_hosted/`（外部分享链）
  - `[DELETE]` `media/`、`ui/settings/media/`、`ui/settings/media_settings_page.dart`（图像与视频生成渠道；保留基础图片/拍照/录音附件能力）
  - `[DELETE]` `ui/web/`、`ui/settings/interface_page.dart`（旧壳 WebView 切换入口）
- **仓库外围非必要目录**（M0 阶段评估清理依赖）：`market/`、`site/`、`runtime/media/` 等。

### 4.2 保留并重构的核心代码落点
- **宿主层 (`runtime/agent-host/lib/agents/`)**：
  - `[NEW]` `internal-registry.js`：统一软件内 ID 注册表、自定义分组、设备展示名映射、归档/删除状态持久化。
  - `[MODIFY]` `peers.js`、`rooms.js`、`room-names.js`、`room-view.js`：移除暴力 `catch { afresh?.(); }` 顶包逻辑；实现基于 `internalId` 的热插拔邀请/移除、群内主持人强校验、群成员昵称管理、清空群历史游标重置。
  - `[MODIFY]` `dsh-peer.js`、`peer-defaults.js`：修复 `acp:dsh` 新会话默认路由（优先走已登录 `deepseek-account`，杜绝误撞 `deepseek-official`）。
  - `[MODIFY]` `peers-mcp.js`、`peer-tools.js`：跨 Agent 工具切换为以 `internalId` 为一等公民，并注入 `memo_*` 共享备忘录工具。
  - `[NEW]` `context-insight.js`（配合 `dsh-history.js` / `session-cost.js`）：统一 `ContextInsightSnapshot` 聚合器，DSH 全量吃满，其余后端缺失项严格返回 `null`。
  - `[NEW]` `runtime/agent-host/lib/memo/`：共享多模态备忘录持久化、Markdown 投影、附件与录音转写联动。
  - `[MODIFY]` `commands.js`、`routes.js`：暴露单聊/群聊新协议、未读+待审批红点状态、设备展示名重命名、CLI `/xxx` 命令列表接口。
- **手机端 Flutter (`app/lib/`)**：
  - `[MODIFY]` `ui/shell/home_shell.dart`（及相关 shell 文件）：重构为 QQ 风格 3-Tab 主框架（消息 / 会话 / 备忘录）+ 全局统一顶栏与 `+` 三项气泡。
  - `[NEW]` `ui/messages/`：Tab 1 消息列表页（无搜索、可重命名设备条、时间序、红点数字聚合与消点）。
  - `[NEW]` `ui/directory/`：Tab 2 会话页（【工作区】【分组】【群聊】三子 Tab）。
  - `[MODIFY]` `ui/chat/`、`ui/hive/`：统一单聊/群聊聊天页骨架（顶栏居中规则、单聊 6 图标 / 群聊 4 图标、`/xxx` 命令自动填入不直发）。
  - `[MODIFY]` `ui/session/`、`ui/hive/`：重构单聊四 Tab 设置页（含软件内 ID、改标题、改分组、归档、红字删除）与群聊精简设置页（热插拔/主持/查文字记录/昵称展开菜单/删记录/解散）。
  - `[NEW]` `ui/context_insight/`：对标 `dsh-context` 的高密度上下文视窗（消费 `ContextInsightSnapshot`，`null` 明确渲染为 `未知`）。
  - `[NEW]` `ui/memo/`：简约多模态备忘录列表页与 6 工具栏编辑页。
  - `[MODIFY]` `ui/settings/settings_screen.dart`：按 3.8 清单裁剪全局设置页，**保留 `runtime/`、`root/` 手机本机引擎能力**。

---

## 五、分阶段实施路线图（Milestones）

严格遵守 **“先立内核与止血，再换壳瘦身，最后补全增强功能”** 的推进顺序：

| 阶段 | 核心目标 | 验收门槛 |
| :--- | :--- | :--- |
| **M0 · 瘦身与编译基线** | 跑通 `runtime/agent-host` 测试与 Flutter 编译基线；连根拔除 4.1 清单中的冗余模块与后台服务。 | 冗余后台服务清零；宿主与客户端基础编译/分析零错误；手机本机引擎完好。 |
| **M1 · 统一 ID 与反顶包内核** | 落地 `internal-registry.js`、`peers.js` 错误分级（彻底消灭静默 `afresh`）、`acp:dsh` 默认账号路由修复、以及基于 `internalId` 的群聊热插拔/主持/昵称/清历史协议。 | 写锁冲突时**绝不生成克隆分身**；同一正版会话可反复热插拔进出群；Host 隔离单测全绿。 |
| **M2 · QQ 主框架与双聊页** | 落地底部 3 Tab（消息 / 会话 / 备忘录壳）、顶栏与 `+` 三项气泡、设备展示名重命名、红点数字聚合、会话三子 Tab、单聊/群聊页与 `/xxx` 命令回填不直发、全局设置页瘦身。 | 手机端全主流程畅通，界面严格符合第三章规格，无任何已砍模块残留。 |
| **M3 · 双模式设置与上下文视窗** | 落地单聊四 Tab 设置页、群聊精简设置页，以及对标 `dsh-context` 的【用量 / 上下文视窗】。 | DSH 6 大块数据吃满；非 DSH 缺失项一律显示 `未知`；工具栏直达「用量」。 |
| **M4 · 人机共享多模态备忘录** | 落地备忘录列表与 6 工具栏编辑页（画图 / 待办 / 极简格式 / 图片 / 附件 / 录音转写），同步宿主存储并开放 `memo_*` 工具给全部 Agent。 | 手机上手绘 + 录音 + 写待办后，任意接入 Agent 均可搜到、看懂、修改并勾选待办，手机端同步刷新。 |

---

## 六、验证清单（Verification Checklist）

### 自动化测试（隔离临时目录，绝不触碰日常 `~/.dsh` 与 `~/.dsh-go`）
- Host 单测：统一软件内 ID 生命周期、写锁冲突反顶包回归、热插拔群聊与主持人约束、`ContextInsightSnapshot` 诚实空值映射、`memo_*` 工具搜/看/改/写。
- Flutter 检查：`flutter analyze` 零警告/零残留引用 + 核心交互 Widget 测试（3 Tab、`+` 3 项、单聊 6 图标 / 群聊 4 图标、`/xxx` 仅填不发、`null` 渲染 `未知`）。

### 实机端到端验收（Android 12 arm64 APK）
- [ ] 主界面无搜索框、无引擎切换栏（表层不显示引擎），首次无旧会话时纯空，绝不隐式建草稿会话；
- [ ] `+ → 新建会话` 集中配置引擎/主机/模型(默认)/思考强度(默认)/工作区，创建后才可对话；`+ → 新建群组` 仅需填群名即可创建；
- [ ] 手机（未装 Tailscale）在 4G/5G 下通过扫码配对的 Tailscale Funnel 空闲端口（`8443`/`10000` WSS）稳定直连电脑宿主，未认证请求被严格拦截；两台电脑间经 Tailscale 内网互通；
- [ ] 左上进全局设置，右上 `+` 仅 3 项，设备条支持仅改展示名，底部仅 3 Tab；
- [ ] 未读消息与待审批项汇总为红点数字，查看/处理/回复后红点消失；
- [ ] Agent 执行中发出的排队消息可一键「直接插入」或「直接撤回」；
- [ ] 「会话」Tab 下【工作区（含默认工作区）】【分组】【群聊（平铺）】结构清晰；
- [ ] 人为制造原会话写锁冲突时，手机端清晰提示占用状态且**绝不偷偷新建分身顶包**；
- [ ] 群聊设置页支持 `+`/`-` 热插拔拉入/移出正版成员、仅在群成员中选主持、改群昵称、查文字记录、删聊天记录、解散群聊；
- [ ] 单聊【上下文视窗】与三横杠「用量」合一，DSH 详度对标 `dsh-context`，非 DSH 未知项不瞎填；
- [ ] 手机备忘录支持写/画/待办/图/附件/录音，且接入的 Agent 能直接搜、看、改、写；
- [ ] 手机「本机引擎」仍可读取手机文件协助排障；所有被砍模块与后台服务彻底清除。
