# Six-agents-go · PC 端改造计划与全平台前后端分离总架构文档

> **文档定位**：本文件与 [`docs/MOBILE_REDESIGN_PLAN.md`](MOBILE_REDESIGN_PLAN.md) 共同构成 `Six-agents-go` 的**唯一权威产品与架构基线（Single Source of Truth）**。任何后续接手的 AI Agent 或开发者，通读这两份文档即可 100% 理解“双端要长成什么样、前后端边界怎么切、哪些绝不能碰、代码从哪下手”。  
> **当前状态**：PC 端产品形态、严格前后端分离架构、合规红线与插件裁剪口径已由项目发起人（六娃桑）全部确认封板。  
> **目标平台**：**Windows x64**（服务 2 台 Windows PC 经 Tailscale 内网互通 + 1 台未装 Tailscale 的 Android 12 手机经 Tailscale Funnel 直连）。  
> **Fork 基线**：基于上游 `dsh-Go` `v2.3.3`（提交 `da15c4d81`，AGPL-3.0）。

---

## 一、PC 端定位、术语统一与绝对红线

### 1.1 一句话定位
> **PC 端 = 严格前后端分离的独立常驻后端 + 官方 DSH 风格极简三栏薄前端（关窗进托盘、开机自启）。**

- **UI 风格**：沿用用户最熟悉的 **官方 DSH 桌面端左-中-右三栏布局**，第一阶段走**极简清爽深/浅色主题**（自定义壁纸/皮肤留作后期可选项，首期不堆砌）。
- **备忘录定位**：PC 端**不单独开发**备忘录 UI；若手机端备忘录采用跨端 Flutter 组件且可低成本直接复用，PC 端可顺手挂一个轻量入口，否则不硬塞。备忘录的数据存储与面向 Agent 的 `memo_*` 读写搜改服务统一由后端常驻提供。
- **插件策略终版（实测源码定案）**：
  - 原版 `dsh-go` 插件相关代码高达 **124 个文件 / 34,397 行**，其中约 90% 是与新版 UI 强冲突的**重型前端插件生态**（创意工坊市场、`islands` WebView 岛、`canvas` 画布、20+ Flutter 原生槽位钩子）→ **连根砍掉**；
  - **仅保留极轻量的「后端插件 & MCP 开关管理页」**（几百行薄视图，直接通过后端 API 查看/启停已装 DSH 插件、调整基础配置、管理 MCP 服务器）；
  - 所有装在 DSH 后端内的纯功能插件（如 `dsh-context`、`DSH-Preset-Gate` 的工具拦截逻辑与各类 MCP）本就运行在 DSH 后端进程里，砍掉前端槽位后在后端依然 **100% 正常工作**。

### 1.2 术语统一（彻底消除原版「引擎」混用歧义）
原版 `dsh-go` 把 Agent CLI 后端与 DSH 主进程混着都叫“引擎”，极易混淆。本项目统一使用以下清晰术语：
- **后端节点（Host Node）**：运行 `Six-agents-go` 独立后端守护进程的设备（主 PC、副 PC、或手机端保留的本地轻量 DSH 节点）。
- **Agent 驱动（Agent Driver）**：挂在后端节点下的具体官方 Agent CLI（`DSH`、`Codex`、`Antigravity` 等）。表层 UI 永远隐藏驱动切换胶囊，仅在「新建会话」表单内显式选择驱动。

### 1.3 零反代合规铁律与架构红线（不可违背）
1. **【合规红线】严禁任何形式的 API 反代**：
   - 后端**仅通过各厂商官方公开支持的本地进程协议**交互（`agy acp`、`codex app-server`、`dsh web` / `dsh --profile acp`），**严禁**抓取、逆向、注入或转发任何厂商底层 LLM HTTP 接口与登录凭据/OAuth Token；
   - 后端**严禁暴露** `/v1/chat/completions`、`/v1/messages` 等任何可被第三方脚本调用的通用模型代理端点；后端只对外提供「会话 UI 状态同步、审批交互、群聊编排、备忘录管理」等自用客户端控制接口；
   - 本项目严格用于个人自用远程操控，公网 Funnel 端点必须默认拒绝未认证请求（`401/403`），强制通过扫码配对签发高熵设备凭证。
2. **【架构铁律】严格前后端分离（Headless Backend + Thin Client）**：
   - 前端（PC 桌面端 GUI 与手机 APK）**只负责展示从后端抓取/订阅到的信息，并将用户指令发送给后端**；
   - 前端**严禁**直接 `spawn` 任何 CLI 进程、严禁私自维护业务真相源、严禁猜测原生会话 ID；
   - 关闭或重启 PC 前端窗口，**后端纹丝不动**，所有会话、引擎与手机连接均不受任何影响。
3. **【稳定性铁律】防孤儿僵尸 + 防写锁顶包 + 防 Cookie 滚爆**：
   - 后端托管的全部子进程必须通过 **Windows Job Object / 进程树强绑定生命周期**，彻底退出时零孤儿残留；
   - 写锁冲突（`writer-held` / `thread-store conflict`）绝不触发 `afresh` 静默顶包分身；
   - `dsh web` 健康探活在首次通过 `GET /?token=...` 换得 `dsh-auth-*` 会话 cookie 后，**必须复用该 cookie 探测**，严禁反复发 `GET /?token=...` 将 `~/.dsh/.credentials.yaml` 撑爆至数万行引发超时雪崩。

---

## 二、全平台「严格前后端分离」核心架构

### 2.1 系统总拓扑图

```mermaid
flowchart TB
    subgraph Frontends["薄前端层 (Pure View + Command Dispatcher，无私有业务真相)"]
        PC1_UI["主 PC 前端 (Windows Flutter)<br/>DSH 极简三栏 · 关窗进托盘"]
        PC2_UI["副 PC 前端 (Windows Flutter)<br/>DSH 极简三栏"]
        Phone_UI["Android 12 手机前端 (APK)<br/>QQ 交互三 Tab 壳"]
    end

    subgraph Transport["自控加密传输层 (零上游第三方中继)"]
        Loopback["本机 Loopback<br/>127.0.0.1 HTTP/WS"]
        TS_LAN["双 PC 互联<br/>Tailscale 固定内网 IP"]
        TS_Funnel["免装 Tailscale 手机 4G/5G 直连<br/>Tailscale Funnel 空闲端口 8443/10000 (WSS + 设备 Token)"]
    end

    subgraph Backend["独立常驻后端服务 (Six-agents-go Daemon · 唯一真相源)"]
        API["统一网关 API (REST + WebSocket 事件流)<br/>强鉴权 / 扫码配对 / 零模型反代端点"]
        IDReg["统一软件内 ID 注册表<br/>S-xxxx / G-xxxx / 标题 / 工作区 / 自定义分组 / 设备别名"]
        RoomHub["热插拔群聊编排器<br/>成员插拔 / 主持人强校验 / 群昵称 / 清历史"]
        QueueMgr["排队消息控制器<br/>直接插入 (插队) / 直接撤回"]
        ReadMgr["跨端统一红点状态机<br/>未读数 + 待审批数 (全端实时同步消点)"]
        CtxEng["诚实分级上下文投影器<br/>ContextInsightSnapshot (DSH 吃满, 非 DSH 缺失标 null)"]
        MemoHub["人机共享多模态备忘录服务<br/>存储 + Markdown 投影 + memo_* MCP 工具"]
        PlugAPI["轻量后端插件 & MCP 管理 API<br/>已装插件启停 / 配置 / MCP 列表"]
        ProcSup["进程树托管与健康探活器<br/>Job Object / 复用 Cookie 探活 / 单驱动安全重启 / agy usage --json"]
    end

    subgraph OfficialCLIs["官方本地 CLI 驱动 (仅走官方公开协议)"]
        DSH["dsh web / dsh --profile acp"]
        Codex["codex app-server"]
        Agy["agy acp"]
    end

    subgraph PhoneLocal["手机端可选本地节点 (同协议轻量 Backend)"]
        MobileDSH["手机本机 DSH 引擎<br/>用于本地读手机文件排障"]
    end

    PC1_UI <--> Loopback <--> API
    PC2_UI <--> TS_LAN <--> API
    Phone_UI <--> TS_Funnel <--> API
    Phone_UI <-. "同一套客户端协议" .-> MobileDSH

    API --- IDReg
    API --- RoomHub
    API --- QueueMgr
    API --- ReadMgr
    API --- CtxEng
    API --- MemoHub
    API --- PlugAPI
    ProcSup <--> DSH
    ProcSup <--> Codex
    ProcSup <--> Agy
```

### 2.2 后端与前端的严格职责切分表

| 能力领域 | 后端（Daemon，唯一真相源） | 前端（PC / 手机薄客户端） |
| :--- | :--- | :--- |
| **驱动进程维护** | 启动、Job Object 托管、端口/心跳探活、回合假死检测、单驱动重启、`dsh web` cookie 复用 | 仅展示后端推送的状态灯与原因，点击「重启某驱动」发送指令 |
| **软件内 ID 与目录** | 分配 `S-xxxx`/`G-xxxx`、维护 `internalId <-> nativeHandle`、工作区（含默认工作区）、自定义分组、归档与真删 | 永远只向后端传 `internalId`，按后端下发的目录树直接渲染 |
| **单聊与群聊流** | 转发消息、管理审批交互、维护排队队列（插队/撤回）、维护热插拔成员/主持人/群昵称/清历史 | 渲染气泡、思考/工具折叠块、审批按钮、排队条「插入/撤回」按钮 |
| **跨端未读红点** | 统一维护每个 `internalId` 的 `unread + pendingApprovals`，任意一端读完/回复即广播清零 | 纯响应式渲染红点数字（彻底解决官方多端已读不同步问题） |
| **上下文视窗与配额** | 投影 `ContextInsightSnapshot`（DSH 吃满 `dsh-context` 口径，非 DSH 缺失返回 `null`）；采集 `agy usage --json` 等官方配额 | 将数值渲染为仪表盘，**遇到 `null` 一律明示「未知」** |
| **命令列表** | 各驱动枚举 `/xxx` 斜杠命令及说明并推送 | 点击命令仅**填入输入框不直接发送** |
| **插件与 MCP** | 读写 DSH 后端已装插件列表/启停状态/基础配置与 MCP 列表 | 仅呈现轻量开关列表与表单，不加载任何前端插件 WebView/槽位 |
| **共享备忘录** | 落盘 `memos/`、生成 Markdown 投影、录音转写、暴露 `memo_*` MCP 给全部 Agent | 手机端渲染极简列表+6工具栏编辑器；PC 端不强求（可低成本复用） |

### 2.3 统一前后端通信协议边界（REST + WebSocket）

所有客户端（主 PC、副 PC、Android 12 手机）严格共用同一套版本化协议（`/api/v1/*` + `/api/v1/events` WebSocket）：

- **鉴权与配对**：
  - 本机 loopback：自动读取本地高熵运行令牌；
  - 远程（Tailscale 内网 / Funnel `8443` 或 `10000`）：`POST /api/v1/pair/claim` 一次性扫码配对换取长效设备 Token，此后全部请求携带 `Authorization: Bearer <deviceToken>`。
- **核心资源端点（精简清单）**：
  - `GET /api/v1/bootstrap`：一次性拉取设备列表（含展示名）、驱动健康状态、未归档会话列表、群聊列表、自定义分组、全局聚合红点与配额快照。
  - `POST /api/v1/sessions`（显式新建会话：驱动/节点/模型/思考强度/工作区/标题/分组）、`PATCH /api/v1/sessions/:id`（改标题/改分组/改模型/归档）、`DELETE /api/v1/sessions/:id`（真删）。
  - `GET /api/v1/sessions/:id/messages`、`POST /api/v1/sessions/:id/messages`、`POST /api/v1/sessions/:id/queue/:msgId/{inject|withdraw}`（排队消息直接插入或直接撤回）。
  - `GET /api/v1/sessions/:id/context-insight`（返回 `ContextInsightSnapshot`）、`GET /api/v1/sessions/:id/commands`（返回 `/xxx` 列表）、`GET /api/v1/sessions/:id/changes`（改动文件与 Diff）、`GET /api/v1/sessions/:id/progress`（待办进度）。
  - `POST /api/v1/groups`（仅需群名）、`PATCH /api/v1/groups/:id`（群名/主持人强校验/成员群昵称）、`POST /api/v1/groups/:id/members`（按 `internalId` 热插拔拉入）、`DELETE /api/v1/groups/:id/members/:sid`（热插拔移出，不删单聊）、`GET /api/v1/groups/:id/search?q=...`（文字搜聊天记录）、`DELETE /api/v1/groups/:id/messages`（删除聊天记录减压）、`DELETE /api/v1/groups/:id`（解散群聊）。
  - `GET /api/v1/drivers`、`POST /api/v1/drivers/:name/restart`（单后端驱动安全重启，不伤其他在线室友）。
  - `GET /api/v1/plugins`、`PATCH /api/v1/plugins/:id`、`GET/PUT /api/v1/mcp`（轻量后端插件与 MCP 管理）。
  - `GET/POST/PATCH/DELETE /api/v1/memos*`（共享备忘录同步接口）。
  - `WS /api/v1/events`：实时推送消息增量、审批弹窗、排队队列变化、红点变更、驱动健康态与设备在线态。

---

## 三、PC 端完整 UI 规格（官方 DSH 桌面端极简三栏风格）

### 3.1 总体窗口布局（宽屏三栏，极简深/浅色主题）

```text
+--------------------+----------------------------------------------+------------------------+
| [Six-agents-go]    |  会话名 / 模型 / 连接状态  [对话] [上下文]    |  [信息][进度][改动][用] |
| [+会话] [+群组]    |  (群聊时仅显示: 群名)                        |  (或群聊设置面板)       |
+--------------------+----------------------------------------------+------------------------+
| [消息] [会话]      |                                              |  星璃                   |
| (可选:[备忘录])    |   ┌────────────────────────────────────┐     |  ID: S-0001 [复制]      |
|                    |   │  标准左右聊天气泡                     │     |  共 51 轮               |
| ▼ 工作区 / 分组    |   │  思考过程 & 工具调用折叠块            │     |  [概览卡片 / 进度条]    |
|   ● 星璃     [2]   |   │  待批准 / 审核交互卡片               │     |  标题(备注)        >    |
|   ● 霁岚           |   └────────────────────────────────────┘     |  分组              >    |
|   ● 阿枢           |                                              |  工作区 / 主机 / 模型   |
|   ● 曦砚           |   ┌────────────────────────────────────┐     |  思考深度 / 权限模式    |
| ▼ 群聊             |   │ 排队中: "把那个改成..." [插入][撤回] │     |  终端 / 换 Agent        |
|   # AI合租房客厅   |   └────────────────────────────────────┘     |  归档会话          >    |
|                    |   [输入框...                         ] [发送]|  [红字] 删除会话        |
+--------------------+   [图] [文件] [/命令] [上下文]               |                        |
| 🖥 本机 · 手机在线 |                                              |  (右上角按钮可一键折叠) |
| ⚙ 设置 (Ctrl+,)   |                                              |                        |
+--------------------+----------------------------------------------+------------------------+
```

### 3.2 各区域精确规格

#### 1. 左侧栏（导航与目录）
- **顶部操作区**：
  - **`+ 新建会话`** 与 **`+ 新建群组`** 两个明确入口（严格遵循**显式创建对象**铁律：无旧会话时主区纯空，绝不自动生成空白草稿；**引擎/驱动仅在「新建会话」弹窗内显示与选择**，默认填模型默认、思考强度默认 + 工作区；新建群组只需填一个群名）。
  - **绝不显示**原版 `[DSH] [Codex] [Antigravity]` 引擎切换胶囊；会话表层不展示所属驱动。
- **目录视图切换**：
  - **消息**：所有单聊与群聊按最近活跃时间倒序混合排列，显示未读 + 待审批红点数字，处理/回复后双端同步消点。
  - **会话**：沿用手机端同款三分类——**【工作区】**（折叠树，未指定工作区归入「默认工作区」）、**【分组】**（自定义分组折叠树）、**【群聊】**（平铺）。
  - *(可选)* **备忘录**：仅在直接复用手机端跨端 Flutter 备忘录模块时提供入口；不单独为 PC 端造第二套备忘录。
- **左下角状态与设置栏**：
  - **互联设备状态条**：显示本机、另一台 PC、手机连接状态；点击进入设备管理，支持**重命名已有设备（仅影响展示名）**以及**一键展示手机扫码配对二维码**（内含 Tailscale Funnel `8443`/`10000` WSS 端点与一次性配对码）。
  - **`设置 (Ctrl+,)`**：打开官方 DSH 风格的居中模态设置窗口。

#### 2. 中间主工作区（单聊 & 群聊）
- **单聊顶栏**：显示 `会话名称 / 所选模型 / 连接状况`，以及官方 DSH 风格的轻量切页：**`对话`** ｜ **`上下文`**（切到 `上下文` 直接在宽屏主区多栏平铺展示完整的 **`dsh-context` 级别 6 大模块仪表盘**——统计 / Token / 耗时 / 当前上下文 / 时间线 / 上下文浏览器；非 DSH 后端缺失字段严格标 `未知`）。
- **群聊顶栏**：**仅显示群名称**（不显示成员连接状态），无 `上下文` 切页。
- **排队消息条（单聊/群聊通用）**：当 Agent 正在执行当前回合、用户新发消息进入排队时，每条排队消息旁清晰展示 **`[直接插入]`**（立即插队注入/打断）与 **`[直接撤回]`**（取消排队或退回输入框编辑）。
- **底部输入区**：
  - 单聊工具按钮：发图 / 发文件 / **`/命令`**（列出当前驱动支持的全部 `/xxx` 命令，点击仅自动填入输入框不直接发送）/ **`上下文`**（直达全幅上下文视图）；支持粘贴/拖拽文件与图片。
  - 群聊工具按钮：去掉 `/命令` 与 `上下文`，支持 `@` 提及群内成员。

#### 3. 右侧可折叠详情栏（平替手机端三横杠 `≡`）
- 支持顶部按钮一键折叠/展开，保持宽屏效率。
- **单聊模式**：4 个子 Tab（`信息` / `进度` / `改动` / `用量`），与手机端单聊设置页 100% 信息对齐——`信息` 顶部展示标题 + **软件内 ID（可复制）**，支持改标题、改分组、查看/调整模型/思考深度/权限/工作区、**归档会话**、最底部**红字【删除会话】**；`用量` 展示概览并可一键展开至中栏全幅上下文视窗。
- **群聊模式**：与手机端群聊设置页 100% 对齐——群名称 + **软件内群 ID**、**群成员热插拔（`+` 拉入已有单聊 / `-` 移出群不删单聊）**、**群名称**修改、**群管理（设置主持人，仅限已在群内成员）**、**查找聊天记录（文字搜索）**、**展开式群成员昵称管理**、**删除聊天记录**、**红字解散群聊**（同样**去掉**置顶/隐藏/免打扰/通知等冗余开关）。

#### 4. 全局设置弹窗（`Ctrl+,` — 官方 DSH 居中弹窗风格）
左侧精简分组导航 + 右侧卡片区（彻底切除鲸屿、酒馆、伙伴小屋、宠物、生图视频、创意工坊市场、论坛、问 AI 帮助、外部分享链）：
- **常规与外观**：极简深/浅色主题、对话字号、完成后收起过程、语言、通知、**开机自启开关**、**关闭窗口行为（默认最小化到系统托盘）**。
- **后端与驱动**：本机/远程后端节点状态、各 Agent 驱动（DSH / Codex / Antigravity）实时健康态与**一键单驱动安全重启**、实时配额展示（如 `agy usage --json`）、设备展示名与手机配对二维码、Funnel 端口配置。
- **模型与默认项**：新建会话的默认模型 / 思考强度 / 权限预设、联网搜索。
- **插件与 MCP（极简版）**：仅保留后端已装 DSH 插件列表（启用/禁用开关 + 基础配置）与 MCP 服务器列表管理；绝不包含前端槽位/市场/WebView 岛。
- **诊断与关于**：后端日志速览、连接自检、版本信息。

#### 5. 系统托盘与生命周期行为（Windows 原生体验）
- **开机自启**：通过 Windows 注册表 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 或计划任务可选启用（后端 Daemon 随系统启动，不强制弹出主窗口，手机随时可连）。
- **关闭窗口（右上角 `×`）**：默认**仅隐藏/关闭前端 GUI 窗口并最小化到系统托盘**，后端 Daemon 继续平稳运行，不中断任何进行中的会话与手机连接。
- **托盘右键菜单**：
  1. `打开 Six-agents-go`（唤起/重建前端窗口）
  2. `后端状态`（概览：DSH / Codex / Antigravity 在线态 + 手机连接态）
  3. `重启单个驱动 ▸`（单独重启 DSH / Codex / Antigravity，互不干扰）
  4. `彻底退出（停止后端与所有驱动）`：先优雅通知各驱动收尾，再通过 **Windows Job Object / 进程树清理**确保零僵尸孤儿进程残留后退出。

---

## 四、代码落点与重构映射

### 4.1 后端服务独立化 (`runtime/agent-host/` → 核心 Daemon)
- `[MODIFY]` `bin/dsh-go-agents.js` & `lib/server.js`：演化为独立常驻的 `six-agents-daemon`，支持与 GUI 生命周期彻底解耦、开机自启托管与优雅退出的进程树级联清理。
- `[MODIFY]` `lib/dsh.js`：修复 `answers()` 探活逻辑——首次换取 `dsh-auth-*` cookie 后复用该 cookie 探活，彻底根治 `.credentials.yaml` 过期设备凭据无限膨胀；引入 Windows Job Object 管理 `dsh web` / `codex` / `agy` 子进程树。
- `[NEW]` `lib/agents/internal-registry.js`：统一软件内 ID（`S-xxxx` / `G-xxxx`）、标题、工作区、自定义分组、设备别名、归档/删除真相源。
- `[MODIFY]` `lib/agents/peers.js` & `lib/agents/rooms.js`：移除静默 `catch { afresh?.(); }` 顶包；实现基于 `internalId` 的热插拔群聊、主持人强校验、群昵称、清空群历史游标；修复 `acp:dsh` 默认账号路由。
- `[NEW]` `lib/agents/queue-controller.js`：排队消息队列的「直接插入」与「直接撤回」状态机。
- `[NEW]` `lib/agents/read-state.js`：跨端统一的未读消息 + 待审批红点状态机（任意端处理后全端广播消点）。
- `[NEW]` `lib/agents/context-insight.js`：对标 `dsh-context` 的 `ContextInsightSnapshot` 聚合器 + `agy usage --json` 配额采集。
- `[NEW]` `lib/agents/plugin-admin.js`：极简后端 DSH 插件 & MCP 开关管理接口（只操作后端配置，零前端插件运行时）。
- `[NEW]` `lib/memo/`：人机共享多模态备忘录存储、Markdown 投影、录音转写与 `memo_*` MCP 工具。
- `[NEW]` `lib/security/pairing.js`：Tailscale Funnel（`8443`/`10000` WSS）与局域网直连的扫码一次性配对 + 高熵设备 Token 鉴权中间件（所有未认证请求一律 `401/403`，严禁暴露任何通用模型代理接口）。

### 4.2 PC 端薄前端改造 (`app/lib/`)
- `[DELETE]` 连根删除 ~34,000 行重型前端插件生态及已淘汰模块：`plugins/`、`ui/plugins/`（`islands/`、`canvas/`、`native/`、`seats/`、`market_tab.dart` 等）、`workshop/`、`ui/workshop/`、`companion/`、`ui/companion/`、`whale_island/`、`ui/whale_island/`、`pets/`、`ui/pets/`、`tavern/`、`ui/tavern/`、`packages/dsh_tavern/`、`forum/`、`ui/forum/`、`ui/community/`、`share_code/`、`share_hosted/`、`media/`、`ui/web/`。
- `[NEW]` `lib/api_client/`：统一 `SixBackendClient`（封装 HTTP + WS 订阅，供 PC 与手机前端 100% 共用，彻底隔离任何进程管理与底层状态）。
- `[MODIFY]` `lib/desktop/`：保留并精简 Windows 窗口管理、系统托盘（关窗进托盘 + 托盘菜单重启单驱动/彻底退出）与开机自启注册，移除前端直接拉起/强杀引擎的紧耦合逻辑。
- `[NEW]` `lib/ui/desktop_shell/`：官方 DSH 风格的极简深/浅色三栏主框架（左目录 + 中工作区 + 右可折叠详情栏 + `Ctrl+,` 居中设置弹窗 + 极简插件/MCP 管理页）。
- `[SHARE]` 与手机端共享同一套视图组件逻辑：`ui/context_insight/`（PC 宽屏多栏平铺 / 手机竖屏卡片流）、`ui/chat/` 气泡/思考/工具/审批/排队条、显式新建会话与新建群组表单。

---

## 五、分阶段实施路线图（后端先行，双端共享）

| 阶段 | 核心目标 | 验收门槛 |
| :--- | :--- | :--- |
| **P0 · 源码大瘦身与编译基线** | 连根切除 4.2 清单（含 3 万行重型前端插件生态、伙伴小屋、鲸屿、酒馆、宠物、论坛、生图）；跑通 Node 后端测试与 Windows Flutter 构建基线。 | `flutter analyze` 与后端单测全绿；代码体量大幅精简，无僵尸后台引用。 |
| **P1 · 独立后端 Daemon 核心（双端共用底座）** | 落地严格前后端分离的 `six-agents-daemon`：Job Object 进程树托管、`dsh web` Cookie 复用探活、统一软件内 ID、反顶包、热插拔群聊、排队插队/撤回、跨端红点、`ContextInsightSnapshot`、极简插件/MCP API、扫码配对强鉴权。 | 后端可脱离 GUI 独立 24 小时运行；模拟写锁冲突绝不顶包；反复探活 `.credentials.yaml` 体积恒定不膨胀；未认证公网请求 100% 401/403；单测全绿。 |
| **P2 · PC 端 DSH 极简三栏薄前端 + 托盘保活** | 落地 PC 端左-中-右三栏、显式新建会话/群组（零引擎切换胶囊）、单聊 `对话|上下文` 宽屏切页、右侧折叠详情栏（单聊 4 Tab / 群聊热插拔）、`Ctrl+,` 精简设置与插件/MCP 开关页、关窗进托盘与开机自启。 | 关闭/重开 PC 前端窗口时，正在跑的会话与手机连接**零中断**；单后端重启互不影响；无任何前端直接 spawn CLI 行为。 |
| **P3 · 手机端 QQ 壳接入同一后端** | 按 [`MOBILE_REDESIGN_PLAN.md`](MOBILE_REDESIGN_PLAN.md) 落地 Android 12 APK QQ 3-Tab 壳，通过扫码配对接入同一后端（含手机本机 DSH 引擎同协议节点与多模态共享备忘录）。 | PC 与手机双端未读红点、标题、分组、群成员、排队消息 100% 实时同步；手机 4G/5G 经 Funnel 空闲端口直连丝滑稳定。 |

---

## 六、验证清单（Verification Checklist）

### 自动化测试（隔离临时目录，严禁触碰日常 `~/.dsh` 与 `~/.dsh-go`）
- 后端协议与合规测试：确认零 `/v1/chat/completions` 等模型反代端点；未携带合法设备 Token 的请求一律拒绝；
- 进程树与探活回归测试：模拟宿主退出验证零孤儿 `dsh` / `codex` / `agy` 残留；连续 100 次 `dsh web` 探活验证 `.credentials.yaml` 行数零增长；
- 写锁冲突反顶包、统一软件内 ID 生命周期、热插拔群聊、排队消息插入/撤回、`ContextInsightSnapshot` 诚实 `null` 断言、极简插件/MCP 管理单测全绿。

### Windows 实机验收
- [ ] 开机自启后后端静默就绪，系统托盘可见状态；关闭 PC 主窗口仅最小化到托盘，进行中的对话与手机连接不断线；
- [ ] 点「彻底退出」后任务管理器零残留孤儿 `DeepSeek Harness` / `codex` / `agy` 进程；
- [ ] PC 端左侧彻底无 `[DSH / Codex / Antigravity]` 引擎切换胶囊，无旧会话时纯空；新建会话集中选驱动/模型/思考强度/工作区，新建群组仅填群名；
- [ ] 单聊中栏可一键切到全幅 `dsh-context` 级别 6 大模块上下文视窗，非 DSH 未知项一律明示「未知」；
- [ ] Agent 回复中途发送排队消息，可一键「直接插入」或「直接撤回」；
- [ ] 右侧栏在单聊与群聊间平滑切换，群聊热插拔成员、限群内选主持、改群昵称、搜文字记录、清历史、解散均实时同步至手机端；
- [ ] `Ctrl+,` 设置弹窗干净极简，可在「插件与 MCP」页开关已装 DSH 插件与 MCP（无创意工坊/WebView 岛/冗余功能残留）。
