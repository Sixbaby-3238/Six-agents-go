import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/window.dart';
import '../../state/settings_state.dart';
import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';
import '../widgets/six_chat_view.dart';
import '../widgets/six_create_sheets.dart';
import '../widgets/six_plugin_admin_page.dart';
import '../widgets/six_settings_drawer.dart';

/// P2 Official DSH Minimal 3-Column Desktop Shell (Windows x64).
/// - Strict thin client: zero engine management inside GUI; closing window minimizes to system tray.
/// - ZERO top `[DSH | Codex | Antigravity]` engine-switcher pills on surface lists.
/// - Pure empty state when zero sessions exist (no implicit blank draft).
class SixDesktopShell extends ConsumerStatefulWidget {
  const SixDesktopShell({super.key});

  @override
  ConsumerState<SixDesktopShell> createState() => _SixDesktopShellState();
}

class _SixDesktopShellState extends ConsumerState<SixDesktopShell> {
  final _searchCtrl = TextEditingController();
  bool _rightDrawerOpen = false;
  int _rightDrawerTab = 0;
  String _sidebarFilter = 'all'; // all | groups | workspaces

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    final selectedId = appState.selectedConversationId;
    final selectedIsGroup = appState.selectedIsGroup;
    final activeSession = (!selectedIsGroup && selectedId != null) ? appState.sessionById(selectedId) : null;
    final activeGroup = (selectedIsGroup && selectedId != null) ? appState.groupById(selectedId) : null;

    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredSessions = [
      for (final s in appState.sessions)
        if (q.isEmpty || s.title.toLowerCase().contains(q) || s.internalId.toLowerCase().contains(q)) s,
    ];
    final filteredGroups = [
      for (final g in appState.groups)
        if (q.isEmpty || g.name.toLowerCase().contains(q) || g.internalId.toLowerCase().contains(q)) g,
    ];

    return Scaffold(
      backgroundColor: t.canvas,
      body: Column(
        children: [
          const _DesktopTitleBar(),
          Expanded(
            child: Row(
        children: [
          // ── Column 1: Minimal Left Navigation Sidebar (276px, ZERO engine tabs!) ──
          Container(
            width: 276,
            decoration: BoxDecoration(
              color: t.sidebar,
              border: Border(right: BorderSide(color: t.border)),
            ),
            child: Column(
              children: [
                // Header: Brand + explicit `+` creation menu
                Padding(
                  padding: const EdgeInsets.fromLTRB(SixTokens.s16, SixTokens.s16, SixTokens.s12, SixTokens.s8),
                  child: Row(
                    children: [
                      Icon(Icons.hub_outlined, size: SixTokens.iconMd, color: t.accent),
                      const SizedBox(width: SixTokens.s8),
                      Expanded(
                        child: Text(
                          'Six-agents-go',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.textPrimary),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '新建对象',
                        icon: Icon(Icons.add_circle_outline, size: SixTokens.iconMd, color: t.textPrimary),
                        onSelected: (v) async {
                          if (v == 'session') {
                            await showSixCreateSessionDialog(context, ref);
                          } else if (v == 'group') {
                            await showSixCreateGroupDialog(context, ref);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'session', child: Text('新建会话')),
                          PopupMenuItem(value: 'group', child: Text('新建群组')),
                        ],
                      ),
                    ],
                  ),
                ),

                // Search input
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SixTokens.s12, vertical: 4),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '搜索会话或群组…',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                    ),
                  ),
                ),

                // View filter: 全部 / 群组 / 工作区 (NO engine tabs!)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SixTokens.s12, vertical: SixTokens.s8),
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'all', label: Text('全部')),
                      ButtonSegment(value: 'groups', label: Text('群组')),
                      ButtonSegment(value: 'workspaces', label: Text('工作区')),
                    ],
                    selected: {_sidebarFilter},
                    onSelectionChanged: (set) => setState(() => _sidebarFilter = set.first),
                  ),
                ),

                // Conversation List
                Expanded(
                  child: appState.status == SixConnectionStatus.unconfigured
                      ? _DesktopUnconfiguredCard(onConnect: () => showSixConnectDialog(context, ref))
                      : (filteredSessions.isEmpty && filteredGroups.isEmpty)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(SixTokens.s20),
                                child: Text(
                                  '尚无会话对象\n点击右上角 + 创建会话或群组',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13, color: t.textMuted, height: 1.6),
                                ),
                              ),
                            )
                          : _buildSidebarList(t, appState, filteredSessions, filteredGroups),
                ),

                // Bottom Utility Strip: Daemon status, QR Pair, Plugins/MCP, Theme, Settings
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: SixTokens.s12, vertical: SixTokens.s8),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: t.border))),
                  child: Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 9,
                        color: appState.status == SixConnectionStatus.connected ? t.success : t.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          appState.status == SixConnectionStatus.connected ? '后端在线' : '未连后端',
                          style: TextStyle(fontSize: 12, color: t.textMuted),
                        ),
                      ),
                      IconButton(
                        tooltip: '扫码配对手机端',
                        icon: const Icon(Icons.qr_code_2, size: SixTokens.iconSm),
                        onPressed: () => unawaited(showSixDesktopQrPairingDialog(context, ref)),
                      ),
                      IconButton(
                        tooltip: '驱动、插件与 MCP 管理',
                        icon: const Icon(Icons.extension_outlined, size: SixTokens.iconSm),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const SixPluginAdminPage()),
                        ),
                      ),
                      IconButton(
                        tooltip: '切换浅色/深色',
                        icon: Icon(
                          themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                          size: SixTokens.iconSm,
                        ),
                        onPressed: () => unawaited(
                          ref.read(settingsProvider.notifier).setThemeMode(
                            themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '连接配置',
                        icon: const Icon(Icons.tune_outlined, size: SixTokens.iconSm),
                        onPressed: () => unawaited(showSixConnectDialog(context, ref)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── Column 2: Center Main Chat Stage ──
          Expanded(
            child: (activeSession == null && activeGroup == null)
                ? _DesktopEmptyStage(
                    connected: appState.status == SixConnectionStatus.connected,
                    onCreateSession: () => showSixCreateSessionDialog(context, ref),
                    onCreateGroup: () => showSixCreateGroupDialog(context, ref),
                    onConnect: () => showSixConnectDialog(context, ref),
                  )
                : Column(
                    children: [
                      // Clean top bar: centered title + subtitle, right `≡` only
                      Container(
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: SixTokens.s16),
                        decoration: BoxDecoration(
                          color: t.sidebar,
                          border: Border(bottom: BorderSide(color: t.border)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    activeGroup != null ? activeGroup.name : activeSession!.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.textPrimary),
                                  ),
                                  if (activeSession != null)
                                    Text(
                                      '${activeSession.model ?? '默认模型'} · ${activeSession.connectionStateLabel}',
                                      style: TextStyle(fontSize: 11, color: t.textMuted),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: activeGroup != null ? '群聊设置' : '会话设置与上下文透视',
                              icon: Icon(_rightDrawerOpen ? Icons.menu_open : Icons.menu),
                              onPressed: () => setState(() => _rightDrawerOpen = !_rightDrawerOpen),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SixChatView(
                          internalId: activeGroup != null ? activeGroup.internalId : activeSession!.internalId,
                          isGroup: activeGroup != null,
                          onOpenUsageTab: activeGroup != null
                              ? null
                              : () => setState(() {
                                    _rightDrawerOpen = true;
                                    _rightDrawerTab = 3;
                                  }),
                        ),
                      ),
                    ],
                  ),
          ),

          // ── Column 3: Optional Collapsible Detail / Settings Drawer (344px) ──
          if (_rightDrawerOpen && (activeSession != null || activeGroup != null))
            Container(
              width: 344,
              decoration: BoxDecoration(
                color: t.sidebar,
                border: Border(left: BorderSide(color: t.border)),
              ),
              child: activeGroup != null
                  ? SixGroupSettingsPanel(
                      group: activeGroup,
                      onDissolved: () => setState(() => _rightDrawerOpen = false),
                    )
                  : SixSessionSettingsPanel(
                      key: ValueKey('${activeSession!.internalId}:$_rightDrawerTab'),
                      session: activeSession,
                      initialTab: _rightDrawerTab,
                      onDeleted: () => setState(() => _rightDrawerOpen = false),
                    ),
            ),
        ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebarList(
    SixTokens t,
    SixAppState appState,
    List<SixSession> sessions,
    List<SixGroup> groups,
  ) {
    if (_sidebarFilter == 'groups') {
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [for (final g in groups) _groupTile(t, appState, g)],
      );
    }
    if (_sidebarFilter == 'workspaces') {
      final byWs = <String, List<SixSession>>{};
      for (final s in sessions) {
        (byWs[s.workspaceLabel] ??= []).add(s);
      }
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [
          for (final entry in byWs.entries)
            ExpansionTile(
              initiallyExpanded: true,
              title: Text(entry.key, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textSecondary)),
              children: [for (final s in entry.value) _sessionTile(t, appState, s)],
            ),
        ],
      );
    }

    // Chronological mixed DM + Group list (no engine grouping!)
    final items = <({int ts, Widget tile})>[
      for (final s in sessions) (ts: s.updatedAt, tile: _sessionTile(t, appState, s)),
      for (final g in groups) (ts: g.updatedAt, tile: _groupTile(t, appState, g)),
    ]..sort((a, b) => b.ts.compareTo(a.ts));

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: items.length,
      itemBuilder: (_, i) => items[i].tile,
    );
  }

  Widget _sessionTile(SixTokens t, SixAppState appState, SixSession s) {
    final selected = !appState.selectedIsGroup && appState.selectedConversationId == s.internalId;
    final badge = appState.readStateOf(s.internalId).badgeCount;
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: t.accentSoft,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: selected ? t.accent : t.surfaceElevated,
        child: Text(
          s.title.isNotEmpty ? s.title.substring(0, 1) : 'S',
          style: TextStyle(fontSize: 12, color: selected ? t.onAccent : t.textPrimary),
        ),
      ),
      title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        s.isHealthy ? s.internalId : '${s.internalId} · ${s.connectionStateLabel}',
        style: TextStyle(fontSize: 11, color: s.isHealthy ? t.textMuted : t.warning),
      ),
      trailing: badge > 0
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: t.badgeRed, borderRadius: BorderRadius.circular(10)),
              child: Text('$badge', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
            )
          : null,
      onTap: () => ref.read(sixProvider.notifier).selectConversation(s.internalId, isGroup: false),
    );
  }

  Widget _groupTile(SixTokens t, SixAppState appState, SixGroup g) {
    final selected = appState.selectedIsGroup && appState.selectedConversationId == g.internalId;
    final badge = appState.readStateOf(g.internalId).badgeCount;
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: t.accentSoft,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: selected ? t.cyan : t.surfaceElevated,
        child: Icon(Icons.groups_outlined, size: 16, color: selected ? Colors.white : t.textPrimary),
      ),
      title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${g.internalId} · ${g.members.length} 人', style: TextStyle(fontSize: 11, color: t.textMuted)),
      trailing: badge > 0
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: t.badgeRed, borderRadius: BorderRadius.circular(10)),
              child: Text('$badge', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
            )
          : null,
      onTap: () => ref.read(sixProvider.notifier).selectConversation(g.internalId, isGroup: true),
    );
  }
}

class _DesktopUnconfiguredCard extends StatelessWidget {
  const _DesktopUnconfiguredCard({required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(SixTokens.s20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.link_off_outlined, size: 32, color: t.textMuted),
            const SizedBox(height: SixTokens.s12),
            Text('尚未连接 Six 后端守护进程', style: TextStyle(color: t.textPrimary, fontWeight: FontWeight.w600)),
            const SizedBox(height: SixTokens.s8),
            FilledButton(onPressed: onConnect, child: const Text('配置连接')),
          ],
        ),
      ),
    );
  }
}

class _DesktopEmptyStage extends StatelessWidget {
  const _DesktopEmptyStage({
    required this.connected,
    required this.onCreateSession,
    required this.onCreateGroup,
    required this.onConnect,
  });

  final bool connected;
  final VoidCallback onCreateSession;
  final VoidCallback onCreateGroup;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline_rounded, size: 42, color: t.textMuted),
            const SizedBox(height: SixTokens.s16),
            Text(
              connected ? '请选择左侧会话，或新建对话对象' : '请先连接本地或 Tailscale 后端守护进程',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: t.textPrimary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: SixTokens.s8),
            Text(
              '严格前后端分离：前端仅展示与下发指令，所有会话对象均须显式创建。',
              style: TextStyle(fontSize: 13, color: t.textMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: SixTokens.s20),
            if (connected)
              Wrap(
                spacing: SixTokens.s12,
                children: [
                  FilledButton.icon(
                    onPressed: onCreateSession,
                    icon: const Icon(Icons.add),
                    label: const Text('新建会话'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onCreateGroup,
                    icon: const Icon(Icons.group_add_outlined),
                    label: const Text('新建群组'),
                  ),
                ],
              )
            else
              FilledButton.icon(
                onPressed: onConnect,
                icon: const Icon(Icons.link),
                label: const Text('连接后端'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Custom frameless Windows/Desktop title bar:
/// - Drag anywhere on the bar to move window; double-click to maximize/restore.
/// - Right-aligned native-style Minimize, Maximize/Restore, and Close (to tray) buttons.
class _DesktopTitleBar extends StatelessWidget {
  const _DesktopTitleBar();

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final win = DesktopWindow.instance;
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: t.sidebar,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => win.startDragging(),
              onDoubleTap: win.toggleMaximize,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(Icons.hub_outlined, size: 15, color: t.accent),
                    const SizedBox(width: 8),
                    Text(
                      'Six-agents-go',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _WindowCaptionButton(
            tooltip: '最小化',
            icon: Icons.remove_rounded,
            onPressed: win.minimize,
          ),
          ValueListenableBuilder<bool>(
            valueListenable: win.maximized,
            builder: (context, isMax, _) => _WindowCaptionButton(
              tooltip: isMax ? '向下还原' : '最大化',
              icon: isMax ? Icons.filter_none_rounded : Icons.crop_square_rounded,
              iconSize: isMax ? 13 : 15,
              onPressed: win.toggleMaximize,
            ),
          ),
          _WindowCaptionButton(
            tooltip: '关闭（最小化到托盘）',
            icon: Icons.close_rounded,
            isClose: true,
            onPressed: win.close,
          ),
        ],
      ),
    );
  }
}

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.isClose = false,
    this.iconSize = 16,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool isClose;
  final double iconSize;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final bg = _hovered
        ? (widget.isClose ? const Color(0xFFE81123) : t.surfaceElevated)
        : Colors.transparent;
    final fg = _hovered && widget.isClose ? Colors.white : t.textSecondary;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: 46,
            height: 36,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}
