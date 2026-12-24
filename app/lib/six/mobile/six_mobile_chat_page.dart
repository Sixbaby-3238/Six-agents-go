import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/six_providers.dart';
import '../theme/six_tokens.dart';
import '../widgets/six_chat_view.dart';
import '../widgets/six_settings_drawer.dart';

/// Mobile Single / Group Chat Page.
/// - Single chat header: centered `sessionName` + `model · connectionState`, right `≡` ONLY (no ghost icon!).
/// - Group chat header: centered `groupName` ONLY, right `≡` ONLY (no top-right `...`).
class SixMobileChatPage extends ConsumerWidget {
  const SixMobileChatPage({super.key, required this.internalId, required this.isGroup});

  final String internalId;
  final bool isGroup;

  void _openSettings(BuildContext context, WidgetRef ref, {int initialTab = 0}) {
    final state = ref.read(sixProvider);
    if (isGroup) {
      final group = state.groupById(internalId);
      if (group == null) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('群聊设置')),
            body: SixGroupSettingsPanel(
              group: group,
              onDissolved: () {
                if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
              },
            ),
          ),
        ),
      );
      return;
    }

    final session = state.sessionById(internalId);
    if (session == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('会话设置')),
          body: SixSessionSettingsPanel(
            session: session,
            initialTab: initialTab,
            onDeleted: () {
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);
    final session = isGroup ? null : appState.sessionById(internalId);
    final group = isGroup ? appState.groupById(internalId) : null;

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: isGroup
            ? Text(group?.name ?? internalId)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(session?.title ?? internalId, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  Text(
                    '${session?.model ?? '默认模型'} · ${session?.connectionStateLabel ?? '未知'}',
                    style: TextStyle(fontSize: 11, color: t.textMuted),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: isGroup ? '群聊设置' : '会话设置',
            icon: const Icon(Icons.menu),
            onPressed: () => _openSettings(context, ref),
          ),
        ],
      ),
      body: SixChatView(
        internalId: internalId,
        isGroup: isGroup,
        onOpenUsageTab: isGroup ? null : () => _openSettings(context, ref, initialTab: 3),
      ),
    );
  }
}
