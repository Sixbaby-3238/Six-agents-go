import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';
import 'six_context_insight_view.dart';

/// Single-chat `≡` 4-tab settings panel (`信息` / `进度` / `改动` / `用量`).
class SixSessionSettingsPanel extends ConsumerStatefulWidget {
  const SixSessionSettingsPanel({
    super.key,
    required this.session,
    this.initialTab = 0,
    this.onDeleted,
  });

  final SixSession session;
  final int initialTab;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<SixSessionSettingsPanel> createState() => _SixSessionSettingsPanelState();
}

class _SixSessionSettingsPanelState extends ConsumerState<SixSessionSettingsPanel> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  List<Map<String, Object?>> _progress = const [];
  List<Map<String, Object?>> _changes = const [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3));
    unawaited(_loadAux());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadAux() async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;
    try {
      final res = await Future.wait([
        client.getProgress(widget.session.internalId),
        client.getChanges(widget.session.internalId),
      ]);
      if (mounted) {
        setState(() {
          _progress = res[0];
          _changes = res[1];
        });
      }
    } catch (_) {}
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: widget.session.title);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改会话名称'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    if (next == null || next.isEmpty) return;
    await ref.read(sixProvider.notifier).client?.updateSession(widget.session.internalId, title: next);
    await ref.read(sixProvider.notifier).refresh();
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('确认彻底删除「${widget.session.title}」（${widget.session.internalId}）？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SixTokens.of(ctx).danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(sixProvider.notifier).client?.deleteSession(widget.session.internalId);
      ref.read(sixProvider.notifier).selectConversation(null);
      await ref.read(sixProvider.notifier).refresh();
      widget.onDeleted?.call();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final live = ref.watch(sixProvider).sessionById(widget.session.internalId) ?? widget.session;
    final customGroups = ref.watch(sixProvider.select((s) => s.customGroups));

    return Column(
      children: [
        TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '信息'),
            Tab(text: '进度'),
            Tab(text: '改动'),
            Tab(text: '用量'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              // 1. 信息
              ListView(
                padding: const EdgeInsets.all(SixTokens.s16),
                children: [
                  Card(
                    child: ListTile(
                      title: Text(live.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('内部 ID：${live.internalId}'),
                      trailing: IconButton(
                        tooltip: '重命名',
                        icon: const Icon(Icons.edit_outlined, size: SixTokens.iconSm),
                        onPressed: _rename,
                      ),
                    ),
                  ),
                  const SizedBox(height: SixTokens.s12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(SixTokens.s12),
                      child: DropdownButtonFormField<String?>(
                        initialValue: customGroups.any((g) => g.id == live.customGroupId) ? live.customGroupId : null,
                        decoration: const InputDecoration(labelText: '所属自定义分组'),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('未分组')),
                          for (final g in customGroups) DropdownMenuItem<String?>(value: g.id, child: Text(g.name)),
                        ],
                        onChanged: (v) async {
                          await ref.read(sixProvider.notifier).client?.updateSession(
                            live.internalId,
                            customGroupId: v,
                            clearCustomGroup: v == null,
                          );
                          await ref.read(sixProvider.notifier).refresh();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: SixTokens.s12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.archive_outlined),
                      title: Text(live.archived ? '取消归档' : '归档会话'),
                      onTap: () async {
                        await ref.read(sixProvider.notifier).client?.updateSession(
                          live.internalId,
                          archived: !live.archived,
                        );
                        await ref.read(sixProvider.notifier).refresh();
                      },
                    ),
                  ),
                  const SizedBox(height: SixTokens.s20),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('删除会话'),
                  ),
                ],
              ),
              // 2. 进度
              _progress.isEmpty
                  ? Center(child: Text('暂无任务进度', style: TextStyle(color: t.textMuted)))
                  : ListView.builder(
                      padding: const EdgeInsets.all(SixTokens.s16),
                      itemCount: _progress.length,
                      itemBuilder: (_, i) => Card(
                        child: ListTile(
                          leading: const Icon(Icons.check_circle_outline),
                          title: Text((_progress[i]['content'] ?? _progress[i]['title'] ?? '').toString()),
                          subtitle: Text((_progress[i]['status'] ?? '').toString()),
                        ),
                      ),
                    ),
              // 3. 改动
              _changes.isEmpty
                  ? Center(child: Text('暂无文件改动记录', style: TextStyle(color: t.textMuted)))
                  : ListView.builder(
                      padding: const EdgeInsets.all(SixTokens.s16),
                      itemCount: _changes.length,
                      itemBuilder: (_, i) => Card(
                        child: ListTile(
                          leading: const Icon(Icons.difference_outlined),
                          title: Text((_changes[i]['path'] ?? '').toString()),
                          subtitle: Text((_changes[i]['summary'] ?? '').toString()),
                        ),
                      ),
                    ),
              // 4. 用量 (6-section context insight)
              SixContextInsightView(session: live),
            ],
          ),
        ),
      ],
    );
  }
}

/// Group-chat `≡` settings panel (NO top-right `...`, NO pin/hide/mute/notify toggles).
/// Core feature: Hot-plug `+` invite existing DM by internalId / `-` remove without deleting DM.
class SixGroupSettingsPanel extends ConsumerStatefulWidget {
  const SixGroupSettingsPanel({super.key, required this.group, this.onDissolved});

  final SixGroup group;
  final VoidCallback? onDissolved;

  @override
  ConsumerState<SixGroupSettingsPanel> createState() => _SixGroupSettingsPanelState();
}

class _SixGroupSettingsPanelState extends ConsumerState<SixGroupSettingsPanel> {
  bool _nicknamesExpanded = false;

  Future<void> _inviteMember(SixGroup live) async {
    final allSessions = ref.read(sixProvider).sessions;
    final memberIds = {for (final m in live.members) m.internalId};
    final candidates = [for (final s in allSessions) if (!memberIds.contains(s.internalId)) s];

    final picked = await showDialog<SixSession>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('拉入已有单聊成员'),
        content: SizedBox(
          width: 360,
          child: candidates.isEmpty
              ? const Text('所有现有会话都已在群中；可先点击右上角“+ 新建会话”创建新对象。')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (_, i) {
                    final s = candidates[i];
                    return ListTile(
                      title: Text(s.title),
                      subtitle: Text(s.internalId),
                      onTap: () => Navigator.pop(ctx, s),
                    );
                  },
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消'))],
      ),
    );
    if (picked == null) return;
    await ref.read(sixProvider.notifier).client?.addGroupMember(live.internalId, picked.internalId);
    await ref.read(sixProvider.notifier).refresh();
  }

  Future<void> _removeMember(SixGroup live) async {
    if (live.members.isEmpty) return;
    final sessions = ref.read(sixProvider);
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移出群成员（保留原单聊）'),
        content: SizedBox(
          width: 360,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: live.members.length,
            itemBuilder: (_, i) {
              final m = live.members[i];
              final s = sessions.sessionById(m.internalId);
              return ListTile(
                title: Text(m.nickname ?? s?.title ?? m.internalId),
                subtitle: Text(m.internalId),
                trailing: const Icon(Icons.remove_circle_outline),
                onTap: () => Navigator.pop(ctx, m.internalId),
              );
            },
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消'))],
      ),
    );
    if (picked == null) return;
    await ref.read(sixProvider.notifier).client?.removeGroupMember(live.internalId, picked);
    await ref.read(sixProvider.notifier).refresh();
  }

  Future<void> _searchHistory(SixGroup live) async {
    final ctrl = TextEditingController();
    List<SixChatMessage> hits = const [];
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('查找聊天记录'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  decoration: InputDecoration(
                    hintText: '输入关键词搜索',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.search),
                      onPressed: () async {
                        final res = await ref.read(sixProvider.notifier).client?.searchGroupMessages(
                          live.internalId,
                          ctrl.text.trim(),
                        );
                        setModal(() => hits = res ?? const []);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: SixTokens.s12),
                SizedBox(
                  height: 220,
                  child: hits.isEmpty
                      ? const Center(child: Text('暂无匹配记录'))
                      : ListView.builder(
                          itemCount: hits.length,
                          itemBuilder: (_, i) => ListTile(
                            dense: true,
                            title: Text(hits[i].sender),
                            subtitle: Text(hits[i].text, maxLines: 2, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭'))],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);
    final live = appState.groupById(widget.group.internalId) ?? widget.group;

    return ListView(
      padding: const EdgeInsets.all(SixTokens.s16),
      children: [
        // Hot-plug Member Grid (+ invite existing DM / - remove without deleting DM)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(SixTokens.s12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('群成员（${live.members.length}）· 热插拔', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: SixTokens.s12),
                Wrap(
                  spacing: SixTokens.s12,
                  runSpacing: SixTokens.s12,
                  children: [
                    for (final m in live.members)
                      Chip(
                        avatar: CircleAvatar(
                          backgroundColor: t.accentSoft,
                          child: Text(
                            (m.nickname ?? appState.sessionById(m.internalId)?.title ?? m.internalId).substring(0, 1),
                            style: TextStyle(fontSize: 12, color: t.accent),
                          ),
                        ),
                        label: Text(
                          '${m.nickname ?? appState.sessionById(m.internalId)?.title ?? m.internalId}'
                          '${live.hostMemberInternalId == m.internalId ? ' (群主)' : ''}',
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('拉人'),
                      onPressed: () => unawaited(_inviteMember(live)),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.remove, size: 16),
                      label: const Text('移出'),
                      onPressed: live.members.isEmpty ? null : () => unawaited(_removeMember(live)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: SixTokens.s12),
        // Group name
        Card(
          child: ListTile(
            title: const Text('群聊名称'),
            subtitle: Text('${live.name} · ${live.internalId}'),
            trailing: const Icon(Icons.edit_outlined, size: SixTokens.iconSm),
            onTap: () async {
              final ctrl = TextEditingController(text: live.name);
              final next = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('修改群聊名称'),
                  content: TextField(controller: ctrl, autofocus: true),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
                  ],
                ),
              );
              if (next == null || next.isEmpty) return;
              await ref.read(sixProvider.notifier).client?.updateGroup(live.internalId, name: next);
              await ref.read(sixProvider.notifier).refresh();
            },
          ),
        ),
        const SizedBox(height: SixTokens.s8),
        // Group management: pick host strictly from in-group members
        Card(
          child: Padding(
            padding: const EdgeInsets.all(SixTokens.s12),
            child: DropdownButtonFormField<String?>(
              initialValue: live.members.any((m) => m.internalId == live.hostMemberInternalId)
                  ? live.hostMemberInternalId
                  : null,
              decoration: const InputDecoration(labelText: '群管理 · 群主（严格限群内成员）'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('未指定群主')),
                for (final m in live.members)
                  DropdownMenuItem<String?>(
                    value: m.internalId,
                    child: Text('${m.nickname ?? appState.sessionById(m.internalId)?.title ?? m.internalId} (${m.internalId})'),
                  ),
              ],
              onChanged: (v) async {
                if (v == null) return;
                await ref.read(sixProvider.notifier).client?.updateGroup(live.internalId, hostMemberInternalId: v);
                await ref.read(sixProvider.notifier).refresh();
              },
            ),
          ),
        ),
        const SizedBox(height: SixTokens.s8),
        // Search chat history
        Card(
          child: ListTile(
            leading: const Icon(Icons.search),
            title: const Text('查找聊天记录'),
            onTap: () => unawaited(_searchHistory(live)),
          ),
        ),
        const SizedBox(height: SixTokens.s8),
        // Expandable member nicknames
        Card(
          child: ExpansionTile(
            initiallyExpanded: _nicknamesExpanded,
            onExpansionChanged: (v) => setState(() => _nicknamesExpanded = v),
            leading: const Icon(Icons.badge_outlined),
            title: const Text('成员群昵称'),
            children: [
              if (live.members.isEmpty)
                const ListTile(title: Text('暂无成员'))
              else
                for (final m in live.members)
                  ListTile(
                    title: Text(appState.sessionById(m.internalId)?.title ?? m.internalId),
                    subtitle: Text('昵称：${m.nickname ?? '（默认）'}'),
                    trailing: const Icon(Icons.edit_outlined, size: SixTokens.iconSm),
                    onTap: () async {
                      final ctrl = TextEditingController(text: m.nickname ?? '');
                      final next = await showDialog<String>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('设置群昵称'),
                          content: TextField(controller: ctrl, autofocus: true),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
                          ],
                        ),
                      );
                      if (next == null) return;
                      await ref.read(sixProvider.notifier).client?.setGroupMemberNickname(
                        live.internalId,
                        m.internalId,
                        next,
                      );
                      await ref.read(sixProvider.notifier).refresh();
                    },
                  ),
            ],
          ),
        ),
        const SizedBox(height: SixTokens.s12),
        // Clear history & Dissolve group
        OutlinedButton.icon(
          onPressed: () async {
            await ref.read(sixProvider.notifier).client?.clearGroupHistory(live.internalId);
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已清空本群聊天记录')));
          },
          icon: const Icon(Icons.cleaning_services_outlined),
          label: const Text('删除聊天记录'),
        ),
        const SizedBox(height: SixTokens.s8),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
          onPressed: () async {
            await ref.read(sixProvider.notifier).client?.dissolveGroup(live.internalId);
            ref.read(sixProvider.notifier).selectConversation(null);
            await ref.read(sixProvider.notifier).refresh();
            widget.onDissolved?.call();
          },
          icon: const Icon(Icons.delete_forever_outlined),
          label: const Text('解散群聊'),
        ),
      ],
    );
  }
}
