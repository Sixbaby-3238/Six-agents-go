import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/settings_state.dart';
import '../../ui/engine/engine_screen.dart';
import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';
import '../widgets/six_create_sheets.dart';
import '../widgets/six_plugin_admin_page.dart';
import 'six_memo_pages.dart';
import 'six_mobile_chat_page.dart';

/// P3 Android 12 QQ 3-Tab Mobile Shell (`消息` / `会话` / `备忘录`, NO `频道`!).
/// - Left avatar -> Pruned Global Settings (KEEPS phone local DSH engine `EngineScreen`!).
/// - Right `+` -> EXACTLY 3 items: `新建会话`, `新建群组`, `扫一扫`.
/// - ZERO engine-switcher tabs on surface lists; pure empty state on fresh start!
class SixMobileShell extends ConsumerStatefulWidget {
  const SixMobileShell({super.key});

  @override
  ConsumerState<SixMobileShell> createState() => _SixMobileShellState();
}

class _SixMobileShellState extends ConsumerState<SixMobileShell> {
  int _tab = 0; // 0: 消息, 1: 会话, 2: 备忘录

  void _openConversation(String internalId, {required bool isGroup}) {
    ref.read(sixProvider.notifier).selectConversation(internalId, isGroup: isGroup);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SixMobileChatPage(internalId: internalId, isGroup: isGroup),
      ),
    );
  }

  Future<void> _showDeviceBarSheet() async {
    final devices = ref.read(sixProvider).devices;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('已登录设备（点击可修改备注名）', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            if (devices.isEmpty)
              const ListTile(title: Text('暂无已配对设备'))
            else
              for (final d in devices)
                ListTile(
                  leading: Icon(d.platform == 'android' ? Icons.phone_android : Icons.computer),
                  title: Text(d.displayName),
                  subtitle: Text('${d.platform} · ${d.online ? '在线' : '离线'}'),
                  trailing: const Icon(Icons.edit_outlined, size: SixTokens.iconSm),
                  onTap: () async {
                    final ctrl = TextEditingController(text: d.displayName);
                    final next = await showDialog<String>(
                      context: ctx,
                      builder: (dctx) => AlertDialog(
                        title: const Text('修改设备备注名'),
                        content: TextField(controller: ctrl, autofocus: true),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('取消')),
                          FilledButton(onPressed: () => Navigator.pop(dctx, ctrl.text.trim()), child: const Text('保存')),
                        ],
                      ),
                    );
                    if (next == null || next.isEmpty) return;
                    await ref.read(sixProvider.notifier).client?.renameDevice(d.deviceId, next);
                    await ref.read(sixProvider.notifier).refresh();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);

    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.all(8),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SixMobileSettingsPage()),
            ),
            child: CircleAvatar(
              backgroundColor: t.accentSoft,
              child: Icon(Icons.person_outline, color: t.accent, size: SixTokens.iconMd),
            ),
          ),
        ),
        title: Text(switch (_tab) {
          0 => '消息',
          1 => '会话',
          _ => '备忘录',
        }),
        actions: [
          // Right `+` menu: EXACTLY 3 items (`新建会话`, `新建群组`, `扫一扫`)
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: const Icon(Icons.add),
            onSelected: (v) async {
              if (v == 'session') {
                final created = await showSixCreateSessionDialog(context, ref);
                if (created != null && mounted) _openConversation(created.internalId, isGroup: false);
              } else if (v == 'group') {
                final created = await showSixCreateGroupDialog(context, ref);
                if (created != null && mounted) _openConversation(created.internalId, isGroup: true);
              } else if (v == 'scan') {
                await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const SixQrScannerPage()),
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'session',
                child: ListTile(dense: true, leading: Icon(Icons.add_comment_outlined), title: Text('新建会话')),
              ),
              PopupMenuItem(
                value: 'group',
                child: ListTile(dense: true, leading: Icon(Icons.group_add_outlined), title: Text('新建群组')),
              ),
              PopupMenuItem(
                value: 'scan',
                child: ListTile(dense: true, leading: Icon(Icons.qr_code_scanner), title: Text('扫一扫')),
              ),
            ],
          ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          _MessagesTab(
            onOpen: _openConversation,
            onTapDeviceBar: _showDeviceBarSheet,
          ),
          _DirectoryTab(onOpen: _openConversation),
          const SixMemoTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Badge(
              isLabelVisible: appState.totalBadge > 0,
              label: Text('${appState.totalBadge}'),
              child: const Icon(Icons.chat_bubble_outline),
            ),
            selectedIcon: Badge(
              isLabelVisible: appState.totalBadge > 0,
              label: Text('${appState.totalBadge}'),
              child: const Icon(Icons.chat_bubble),
            ),
            label: '消息',
          ),
          const NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: '会话',
          ),
          const NavigationDestination(
            icon: Icon(Icons.note_alt_outlined),
            selectedIcon: Icon(Icons.note_alt),
            label: '备忘录',
          ),
        ],
      ),
    );
  }
}

/// Tab 1 (`消息`): NO search bar; device status bar + chronological mixed DM/Group list with numeric red dots.
class _MessagesTab extends ConsumerWidget {
  const _MessagesTab({required this.onOpen, required this.onTapDeviceBar});

  final void Function(String internalId, {required bool isGroup}) onOpen;
  final VoidCallback onTapDeviceBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);

    final items = <({int ts, Widget row})>[
      for (final s in appState.sessions)
        (
          ts: s.updatedAt,
          row: ListTile(
            minVerticalPadding: 12,
            leading: CircleAvatar(
              backgroundColor: t.accentSoft,
              child: Text(
                s.title.isNotEmpty ? s.title.substring(0, 1) : 'S',
                style: TextStyle(color: t.accent, fontWeight: FontWeight.w600),
              ),
            ),
            title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              s.lastPreview.isNotEmpty ? s.lastPreview : (s.isHealthy ? s.internalId : s.connectionStateLabel),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.isHealthy ? t.textMuted : t.warning),
            ),
            trailing: _BadgeDot(count: appState.readStateOf(s.internalId).badgeCount),
            onTap: () => onOpen(s.internalId, isGroup: false),
          ),
        ),
      for (final g in appState.groups)
        (
          ts: g.updatedAt,
          row: ListTile(
            minVerticalPadding: 12,
            leading: CircleAvatar(
              backgroundColor: t.cyan.withValues(alpha: 0.16),
              child: Icon(Icons.groups_outlined, color: t.cyan),
            ),
            title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              g.lastPreview.isNotEmpty ? g.lastPreview : '${g.members.length} 位成员',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.textMuted),
            ),
            trailing: _BadgeDot(count: appState.readStateOf(g.internalId).badgeCount),
            onTap: () => onOpen(g.internalId, isGroup: true),
          ),
        ),
    ]..sort((a, b) => b.ts.compareTo(a.ts));

    return Column(
      children: [
        // Logged-in devices status bar (tap to rename display alias)
        InkWell(
          onTap: appState.status == SixConnectionStatus.connected
              ? onTapDeviceBar
              : () => unawaited(showSixConnectDialog(context, ref)),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: SixTokens.s16, vertical: 10),
            decoration: BoxDecoration(
              color: t.surfaceElevated,
              border: Border(bottom: BorderSide(color: t.border)),
            ),
            child: Row(
              children: [
                Icon(
                  appState.status == SixConnectionStatus.connected ? Icons.laptop_windows : Icons.link_off,
                  size: SixTokens.iconSm,
                  color: appState.status == SixConnectionStatus.connected ? t.success : t.warning,
                ),
                const SizedBox(width: SixTokens.s8),
                Expanded(
                  child: Text(
                    appState.status == SixConnectionStatus.connected
                        ? '已连接后端 · ${appState.devices.length} 台设备已登记（点击管理备注）'
                        : '尚未连接电脑后端（点击扫码配对或填写 Tailscale Funnel 地址）',
                    style: TextStyle(fontSize: 12, color: t.textSecondary),
                  ),
                ),
                Icon(Icons.chevron_right, size: SixTokens.iconSm, color: t.textMuted),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(SixTokens.s24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.inbox_outlined, size: 40, color: t.textMuted),
                        const SizedBox(height: SixTokens.s12),
                        Text(
                          '当前没有任何会话',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.textPrimary),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '请点击右上角“+”选择“新建会话”或“新建群组”',
                          style: TextStyle(fontSize: 13, color: t.textMuted),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => ref.read(sixProvider.notifier).refresh(),
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => Divider(height: 1, indent: 72, color: t.border),
                    itemBuilder: (_, i) => items[i].row,
                  ),
                ),
        ),
      ],
    );
  }
}

/// Tab 2 (`会话`): NO `扩列/联系人` header; exact 3 sub-tabs (`工作区` / `分组` / `群聊`).
class _DirectoryTab extends ConsumerWidget {
  const _DirectoryTab({required this.onOpen});

  final void Function(String internalId, {required bool isGroup}) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);

    final byWs = <String, List<SixSession>>{};
    for (final s in appState.sessions) {
      (byWs[s.workspaceLabel] ??= []).add(s);
    }

    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: '工作区'),
              Tab(text: '分组'),
              Tab(text: '群聊'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // 1. 工作区 (unspecified -> 默认工作区)
                byWs.isEmpty
                    ? Center(child: Text('暂无会话工作区', style: TextStyle(color: t.textMuted)))
                    : ListView(
                        children: [
                          for (final entry in byWs.entries)
                            ExpansionTile(
                              initiallyExpanded: true,
                              leading: const Icon(Icons.folder_outlined),
                              title: Text('${entry.key}（${entry.value.length}）'),
                              children: [
                                for (final s in entry.value)
                                  ListTile(
                                    title: Text(s.title),
                                    subtitle: Text(s.internalId),
                                    onTap: () => onOpen(s.internalId, isGroup: false),
                                  ),
                              ],
                            ),
                        ],
                      ),
                // 2. 分组 (custom groups + create custom group)
                ListView(
                  children: [
                    ListTile(
                      leading: Icon(Icons.create_new_folder_outlined, color: t.accent),
                      title: const Text('新建自定义分组'),
                      onTap: () async {
                        final ctrl = TextEditingController();
                        final name = await showDialog<String>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('新建自定义分组'),
                            content: TextField(controller: ctrl, autofocus: true),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                              FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('创建')),
                            ],
                          ),
                        );
                        if (name == null || name.isEmpty) return;
                        await ref.read(sixProvider.notifier).client?.createCustomGroup(name);
                        await ref.read(sixProvider.notifier).refresh();
                      },
                    ),
                    for (final cg in appState.customGroups)
                      ExpansionTile(
                        title: Text(cg.name),
                        children: [
                          for (final s in appState.sessions.where((x) => x.customGroupId == cg.id))
                            ListTile(
                              title: Text(s.title),
                              subtitle: Text(s.internalId),
                              onTap: () => onOpen(s.internalId, isGroup: false),
                            ),
                        ],
                      ),
                  ],
                ),
                // 3. 群聊 (flat list)
                appState.groups.isEmpty
                    ? Center(child: Text('暂无群聊，点右上角 + 新建群组', style: TextStyle(color: t.textMuted)))
                    : ListView.builder(
                        itemCount: appState.groups.length,
                        itemBuilder: (_, i) {
                          final g = appState.groups[i];
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: t.cyan.withValues(alpha: 0.16),
                              child: Icon(Icons.groups_outlined, color: t.cyan),
                            ),
                            title: Text(g.name),
                            subtitle: Text('${g.internalId} · ${g.members.length} 位成员'),
                            onTap: () => onOpen(g.internalId, isGroup: true),
                          );
                        },
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BadgeDot extends StatelessWidget {
  const _BadgeDot({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final t = SixTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: t.badgeRed, borderRadius: BorderRadius.circular(10)),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Pruned Global Settings Page (DSH style):
/// - KEEPS phone local DSH engine (`EngineScreen`) for debugging local phone files!
/// - Removes whale_island, pets, tavern, companion, forum/community, workshop, share_code, media, ui/web, 问AI帮助!
class SixMobileSettingsPage extends ConsumerWidget {
  const SixMobileSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    return Scaffold(
      appBar: AppBar(title: const Text('全局设置')),
      body: ListView(
        padding: const EdgeInsets.all(SixTokens.s16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.link, color: t.accent),
                  title: const Text('后端守护进程连接'),
                  subtitle: Text(
                    appState.endpointUrl.isEmpty ? '未配置' : '${appState.endpointUrl} (${appState.status.name})',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => unawaited(showSixConnectDialog(context, ref)),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.qr_code_scanner, color: t.cyan),
                  title: const Text('扫一扫配对电脑端'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const SixQrScannerPage()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: SixTokens.s12),
          Card(
            child: Column(
              children: [
                // Explicitly KEPT: Phone Local DSH Engine for reading/debugging local phone files!
                ListTile(
                  leading: Icon(Icons.developer_board_outlined, color: t.accent),
                  title: const Text('手机本机引擎（DSH Local）'),
                  subtitle: const Text('保留用于手机本地文件读取与调试'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const EngineScreen()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.extension_outlined),
                  title: const Text('驱动、插件与 MCP 管理'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const SixPluginAdminPage()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: SixTokens.s12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.brightness_6_outlined),
              title: const Text('外观主题'),
              trailing: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('系统')),
                  ButtonSegment(value: ThemeMode.light, label: Text('浅')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('深')),
                ],
                selected: {themeMode},
                onSelectionChanged: (set) => unawaited(ref.read(settingsProvider.notifier).setThemeMode(set.first)),
              ),
            ),
          ),
          if (appState.status != SixConnectionStatus.unconfigured) ...[
            const SizedBox(height: SixTokens.s20),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: t.danger),
              onPressed: () async {
                await ref.read(sixProvider.notifier).disconnect();
                if (context.mounted) Navigator.of(context).pop();
              },
              icon: const Icon(Icons.logout),
              label: const Text('断开当前后端连接'),
            ),
          ],
        ],
      ),
    );
  }
}
