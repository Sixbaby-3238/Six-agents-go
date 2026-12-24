import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:image_picker/image_picker.dart';

import '../../desktop/platform.dart';
import '../../state/voice_state.dart';
import '../../voice/voice_bridge.dart';
import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Shared thin-client chat view for both Single Session (`S-xxxx`) and Group (`G-xxxx`).
/// - Single chat bottom bar (exact 6 tools): 语音 / 发图 / 拍照 / 上下文视窗 / 命令 / +发文件
/// - Group chat bottom bar (exact 4 tools): 语音 / 发图 / 拍照 / +发文件 (plus `@` member mention)
/// - Queued messages always expose explicit `直接插入` & `直接撤回`.
class SixChatView extends ConsumerStatefulWidget {
  const SixChatView({
    super.key,
    required this.internalId,
    required this.isGroup,
    this.onOpenUsageTab,
  });

  final String internalId;
  final bool isGroup;
  final VoidCallback? onOpenUsageTab;

  @override
  ConsumerState<SixChatView> createState() => _SixChatViewState();
}

class _SixChatViewState extends ConsumerState<SixChatView> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<SixChatMessage> _messages = const [];
  List<SixQueuedMessage> _queue = const [];
  bool _loading = true;
  bool _sending = false;
  bool _listening = false;
  StreamSubscription<VoiceEvent>? _voiceSub;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant SixChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.internalId != widget.internalId || oldWidget.isGroup != widget.isGroup) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    unawaited(_voiceSub?.cancel());
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = widget.isGroup
          ? await client.getGroupMessages(widget.internalId)
          : await client.getSessionMessages(widget.internalId);
      if (mounted) {
        setState(() {
          _messages = res.messages;
          _queue = res.queue;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      if (widget.isGroup) {
        await client.sendGroupMessage(widget.internalId, text);
      } else {
        await client.sendSessionMessage(widget.internalId, text);
      }
      _inputCtrl.clear();
      await _load();
      await ref.read(sixProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source);
      if (picked == null) return;
      _insertAtEnd(' [图片: ${picked.name}] ');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('选择图片失败：$e')));
    }
  }

  Future<void> _pickFile() async {
    try {
      final res = await FilePicker.pickFiles();
      final f = res.firstOrNull;
      if (f == null) return;
      _insertAtEnd(' [文件: ${f.name}] ');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('选择文件失败：$e')));
    }
  }

  Future<void> _toggleVoice() async {
    final bridge = ref.read(voiceBridgeProvider);
    if (_listening) {
      await bridge.stop();
      await _voiceSub?.cancel();
      _voiceSub = null;
      if (mounted) setState(() => _listening = false);
      return;
    }
    try {
      final perm = await bridge.requestPermission();
      if (perm != VoicePermission.granted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先授予麦克风权限')));
        return;
      }
      await _voiceSub?.cancel();
      _voiceSub = bridge.events.listen((event) {
        if (!mounted) return;
        if (event is VoiceFinal && event.text.trim().isNotEmpty) {
          _insertAtEnd(event.text.trim());
        } else if (event is VoiceEnd || event is VoiceError) {
          setState(() => _listening = false);
        }
      });
      setState(() => _listening = true);
      await bridge.startRecognizer(language: 'zh-CN');
    } catch (_) {
      if (mounted) {
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('当前平台语音转文字未就绪')));
      }
    }
  }

  Future<void> _showCommandsSheet() async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;
    final commands = await client.listCommands(widget.internalId).catchError((_) => <Map<String, Object?>>[]);
    if (!mounted) return;
    final items = commands.isNotEmpty
        ? commands
        : const [
            {'name': '/compact', 'description': '压缩当前会话上下文', 'category': 'builtin'},
            {'name': '/context', 'description': '查看当前上下文构成与占用详情', 'category': 'builtin'},
            {'name': '/status', 'description': '查看当前会话与上下文状态', 'category': 'builtin'},
            {'name': '/usage', 'description': '查看 Token 消耗与缓存命中', 'category': 'builtin'},
            {'name': '/model', 'description': '查看或切换当前模型', 'category': 'builtin'},
            {'name': '/plan', 'description': '进入规划模式，先出方案再执行', 'category': 'builtin'},
            {'name': '/review', 'description': '对当前工作区改动进行代码审查', 'category': 'builtin'},
            {'name': '/diff', 'description': '查看未提交的代码变更差异', 'category': 'builtin'},
            {'name': '/skills', 'description': '查看已加载的本机 Skills', 'category': 'builtin'},
            {'name': '/mcp', 'description': '查看已挂载的 MCP 工具服务', 'category': 'builtin'},
            {'name': '/clear', 'description': '清理上下文缓存', 'category': 'builtin'},
            {'name': '/help', 'description': '显示全部可用命令帮助', 'category': 'builtin'},
          ];

    final picked = isDesktop
        ? await showDialog<String>(
            context: context,
            builder: (ctx) => Dialog(
              backgroundColor: SixTokens.of(ctx).surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540, maxHeight: 560),
                child: _CommandPickerBody(items: items),
              ),
            ),
          )
        : await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            builder: (ctx) => SafeArea(
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.68,
                child: _CommandPickerBody(items: items),
              ),
            ),
          );
    if (picked != null && picked.isNotEmpty) {
      final cmd = picked.startsWith('/') ? picked : '/$picked';
      _inputCtrl.text = '$cmd ';
      _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
    }
  }

  Future<void> _showMentionSheet(SixGroup group) async {
    final appState = ref.read(sixProvider);
    if (group.members.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('群里暂无成员，请先在右上角 ≡ 拉入成员')));
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('选择要 @ 的群成员', style: TextStyle(fontWeight: FontWeight.w600))),
            for (final m in group.members)
              ListTile(
                title: Text(m.nickname ?? appState.sessionById(m.internalId)?.title ?? m.internalId),
                subtitle: Text(m.internalId),
                onTap: () => Navigator.pop(ctx, m.nickname ?? appState.sessionById(m.internalId)?.title ?? m.internalId),
              ),
          ],
        ),
      ),
    );
    if (picked != null && picked.isNotEmpty) {
      _insertAtEnd('@$picked ');
    }
  }

  void _insertAtEnd(String snippet) {
    _inputCtrl.text = '${_inputCtrl.text}$snippet';
    _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final appState = ref.watch(sixProvider);
    final session = widget.isGroup ? null : appState.sessionById(widget.internalId);
    final group = widget.isGroup ? appState.groupById(widget.internalId) : null;

    return Column(
      children: [
        // Anti-hijack explicit connection state banner (never silent-clones!)
        if (session != null && !session.isHealthy)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: SixTokens.s16, vertical: SixTokens.s8),
            decoration: BoxDecoration(
              color: t.warning.withValues(alpha: 0.14),
              border: Border(bottom: BorderSide(color: t.border)),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: SixTokens.iconSm, color: t.warning),
                const SizedBox(width: SixTokens.s8),
                Expanded(
                  child: Text(
                    '状态：${session.connectionStateLabel}${session.failureReason != null ? ' · ${session.failureReason}' : ''}（绝不自动新建替身会话）',
                    style: TextStyle(fontSize: 12, color: t.textPrimary),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    await ref.read(sixProvider.notifier).client?.retrySession(session.internalId);
                    await ref.read(sixProvider.notifier).refresh();
                  },
                  child: const Text('重试连接'),
                ),
              ],
            ),
          ),

        // Message list
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? Center(
                      child: Text(
                        widget.isGroup ? '开始群聊，支持 @ 指定成员回复' : '会话已就绪（${widget.internalId}），发送消息开始对话',
                        style: TextStyle(color: t.textMuted),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.symmetric(horizontal: SixTokens.s16, vertical: SixTokens.s12),
                      itemCount: _messages.length,
                      itemBuilder: (_, i) {
                        final msg = _messages[i];
                        return Align(
                          alignment: msg.isUser ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 680),
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: msg.isUser ? t.userBubble : t.assistantBubble,
                              borderRadius: BorderRadius.circular(14),
                              border: msg.isUser ? null : Border.all(color: t.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (widget.isGroup && !msg.isUser)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      msg.sender,
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.accent),
                                    ),
                                  ),
                                DefaultTextStyle.merge(
                                  style: TextStyle(
                                    color: msg.isUser ? t.userBubbleText : t.textPrimary,
                                    fontSize: 14.5,
                                    height: 1.5,
                                  ),
                                  child: msg.isUser ? SelectableText(msg.text) : GptMarkdown(msg.text),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),

        // Queued messages strip with explicit `直接插入` & `直接撤回`
        if (_queue.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: SixTokens.s12, vertical: SixTokens.s8),
            decoration: BoxDecoration(
              color: t.surfaceElevated,
              border: Border(top: BorderSide(color: t.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('排队中消息（${_queue.length}）', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.textMuted)),
                const SizedBox(height: 4),
                for (final item in _queue)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: t.textPrimary),
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            await ref.read(sixProvider.notifier).client?.injectQueue(
                              widget.internalId,
                              item.msgId,
                              isGroup: widget.isGroup,
                            );
                            await _load();
                          },
                          child: const Text('直接插入'),
                        ),
                        TextButton(
                          onPressed: () async {
                            await ref.read(sixProvider.notifier).client?.withdrawQueue(
                              widget.internalId,
                              item.msgId,
                              isGroup: widget.isGroup,
                            );
                            _inputCtrl.text = item.text;
                            await _load();
                          },
                          child: Text('直接撤回', style: TextStyle(color: t.danger)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SixTokens.s16, vertical: 4),
            child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
          ),

        // Composer + exact 6 (single) or 4 (group) bottom tools
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(SixTokens.s12, SixTokens.s8, SixTokens.s12, SixTokens.s8),
            decoration: BoxDecoration(
              color: t.sidebar,
              border: Border(top: BorderSide(color: t.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (widget.isGroup && group != null)
                      IconButton(
                        tooltip: '@ 成员',
                        icon: const Icon(Icons.alternate_email, size: SixTokens.iconMd),
                        onPressed: () => unawaited(_showMentionSheet(group)),
                      ),
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText: widget.isGroup ? '发消息，输入 @ 指定群成员…' : '输入消息…',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: SixTokens.s8),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        onPressed: _sending ? null : _send,
                        child: _sending
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.send_rounded, size: SixTokens.iconSm),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _ToolChip(
                        icon: _listening ? Icons.mic : Icons.mic_none_outlined,
                        label: _listening ? '停止语音' : '语音',
                        active: _listening,
                        onTap: () => unawaited(_toggleVoice()),
                      ),
                      _ToolChip(
                        icon: Icons.photo_outlined,
                        label: '发图',
                        onTap: () => unawaited(_pickImage(ImageSource.gallery)),
                      ),
                      _ToolChip(
                        icon: Icons.photo_camera_outlined,
                        label: '拍照',
                        onTap: () => unawaited(_pickImage(ImageSource.camera)),
                      ),
                      if (!widget.isGroup) ...[
                        _ToolChip(
                          icon: Icons.donut_large_outlined,
                          label: '上下文视窗',
                          onTap: widget.onOpenUsageTab,
                        ),
                        _ToolChip(
                          icon: Icons.terminal_outlined,
                          label: '命令',
                          onTap: () => unawaited(_showCommandsSheet()),
                        ),
                      ],
                      _ToolChip(
                        icon: Icons.add_circle_outline,
                        label: '发文件',
                        onTap: () => unawaited(_pickFile()),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({required this.icon, required this.label, this.active = false, this.onTap});

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: SixTokens.s8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active ? t.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: SixTokens.iconSm, color: active ? t.accent : t.textSecondary),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 12, color: active ? t.accent : t.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommandPickerBody extends StatefulWidget {
  const _CommandPickerBody({required this.items});

  final List<Map<String, Object?>> items;

  @override
  State<_CommandPickerBody> createState() => _CommandPickerBodyState();
}

class _CommandPickerBodyState extends State<_CommandPickerBody> {
  final _searchCtrl = TextEditingController();
  String _category = 'all'; // all | builtin | skill

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final q = _searchCtrl.text.trim().toLowerCase();
    final builtinCount = widget.items.where((i) => (i['category'] ?? 'builtin') == 'builtin').length;
    final skillCount = widget.items.where((i) => i['category'] == 'skill').length;

    final filtered = [
      for (final item in widget.items)
        if ((_category == 'all' || (item['category'] ?? 'builtin') == _category) &&
            (q.isEmpty ||
                (item['name'] ?? '').toString().toLowerCase().contains(q) ||
                (item['description'] ?? '').toString().toLowerCase().contains(q)))
          item,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
          child: Row(
            children: [
              Icon(Icons.terminal_rounded, size: 18, color: t.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '命令与本机 Skills（共 ${widget.items.length} 项 · 点击填入输入框）',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: t.textPrimary),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _searchCtrl,
            autofocus: isDesktop,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: '搜索命令或 Skill 名称…',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text('全部 (${widget.items.length})'),
                selected: _category == 'all',
                onSelected: (_) => setState(() => _category = 'all'),
              ),
              ChoiceChip(
                label: Text('内置命令 ($builtinCount)'),
                selected: _category == 'builtin',
                onSelected: (_) => setState(() => _category = 'builtin'),
              ),
              if (skillCount > 0)
                ChoiceChip(
                  label: Text('本机 Skills ($skillCount)'),
                  selected: _category == 'skill',
                  onSelected: (_) => setState(() => _category = 'skill'),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? Center(child: Text('没有匹配的命令', style: TextStyle(fontSize: 13, color: t.textMuted)))
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (ctx, idx) {
                    final item = filtered[idx];
                    final isSkill = item['category'] == 'skill';
                    final name = (item['name'] ?? '').toString();
                    final desc = (item['description'] ?? '').toString();
                    final source = (item['source'] ?? '').toString();
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        isSkill ? Icons.auto_awesome_outlined : Icons.terminal_rounded,
                        size: SixTokens.iconSm,
                        color: isSkill ? t.cyan : t.accent,
                      ),
                      title: Row(
                        children: [
                          Text(name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: isSkill ? t.cyan.withValues(alpha: 0.14) : t.accentSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isSkill ? (source.isNotEmpty ? source : 'Skill') : '内置',
                              style: TextStyle(fontSize: 10, color: isSkill ? t.cyan : t.accent),
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => Navigator.of(context).pop(name),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
