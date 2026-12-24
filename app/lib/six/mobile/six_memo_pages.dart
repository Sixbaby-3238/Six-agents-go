import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Tab 3 (`备忘录`): Shared Multimodal Memo list synced with backend & MCP tools.
class SixMemoTab extends ConsumerStatefulWidget {
  const SixMemoTab({super.key});

  @override
  ConsumerState<SixMemoTab> createState() => _SixMemoTabState();
}

class _SixMemoTabState extends ConsumerState<SixMemoTab> {
  final _searchCtrl = TextEditingController();
  String _category = '全部笔记';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openEditor(SixMemoSummary? summary) async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先连接后端以同步共享备忘录')));
      return;
    }
    SixMemoDetail? detail;
    if (summary != null) {
      try {
        detail = await client.readMemo(summary.id);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('读取失败：$e')));
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => SixMemoEditorPage(initial: detail)),
    );
    await ref.read(sixProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final memos = ref.watch(sixProvider.select((s) => s.memos));
    final categories = <String>{'全部笔记', '未分类', for (final m in memos) m.category}.toList();
    if (!categories.contains(_category)) _category = '全部笔记';

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = [
      for (final m in memos)
        if ((_category == '全部笔记' || m.category == _category) &&
            (q.isEmpty || m.title.toLowerCase().contains(q) || m.snippet.toLowerCase().contains(q)))
          m,
    ];

    return Scaffold(
      backgroundColor: t.canvas,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SixTokens.s16, SixTokens.s12, SixTokens.s16, SixTokens.s8),
            child: Row(
              children: [
                DropdownButton<String>(
                  value: _category,
                  underline: const SizedBox.shrink(),
                  items: [for (final c in categories) DropdownMenuItem(value: c, child: Text(c))],
                  onChanged: (v) => setState(() => _category = v ?? '全部笔记'),
                ),
                const SizedBox(width: SixTokens.s12),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '搜索笔记、待办或录音转写…',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      '暂无共享备忘录\n点击右下角 + 新建（所有 Agent 可通过 MCP 实时读写）',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: t.textMuted, height: 1.6),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () => ref.read(sixProvider.notifier).refresh(),
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(SixTokens.s16, 4, SixTokens.s16, 88),
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final m = filtered[i];
                        return Card(
                          margin: const EdgeInsets.only(bottom: SixTokens.s8),
                          child: ListTile(
                            title: Text(m.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (m.snippet.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(m.snippet, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: t.surfaceElevated,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(m.category, style: TextStyle(fontSize: 11, color: t.textMuted)),
                                    ),
                                    if (m.todoTotal > 0) ...[
                                      const SizedBox(width: SixTokens.s8),
                                      Text(
                                        '待办 ${m.todoDone}/${m.todoTotal}',
                                        style: TextStyle(fontSize: 11, color: t.cyan),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                            onTap: () => unawaited(_openEditor(m)),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建备忘录',
        onPressed: () => unawaited(_openEditor(null)),
        child: const Icon(Icons.add),
      ),
    );
  }
}

/// Simple Multimodal Memo Editor with exact 6 bottom tools:
/// `画图` / `待办圆圈勾选` / `极简文字格式(仅颜色/大小/粗斜体)` / `拍照/图片` / `附件` / `录音`.
class SixMemoEditorPage extends ConsumerStatefulWidget {
  const SixMemoEditorPage({super.key, this.initial});

  final SixMemoDetail? initial;

  @override
  ConsumerState<SixMemoEditorPage> createState() => _SixMemoEditorPageState();
}

class _SixMemoEditorPageState extends ConsumerState<SixMemoEditorPage> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _categoryCtrl;
  late List<SixMemoBlock> _blocks;
  int _selectedBlock = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initial?.title ?? '');
    _categoryCtrl = TextEditingController(text: widget.initial?.category ?? '未分类');
    _blocks = widget.initial != null && widget.initial!.blocks.isNotEmpty
        ? [...widget.initial!.blocks]
        : [const SixMemoBlock(id: 'b_0', type: 'text', text: '')];
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _categoryCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;
    setState(() => _saving = true);
    try {
      final title = _titleCtrl.text.trim().isEmpty ? '未命名笔记' : _titleCtrl.text.trim();
      final cat = _categoryCtrl.text.trim().isEmpty ? '未分类' : _categoryCtrl.text.trim();
      if (widget.initial == null) {
        await client.createMemo(title: title, category: cat, blocks: _blocks);
      } else {
        await client.updateMemo(
          widget.initial!.id,
          title: title,
          category: cat,
          blocks: _blocks,
          expectedRevision: widget.initial!.revision,
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败：$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addBlock(SixMemoBlock block) {
    setState(() {
      _blocks = [..._blocks, block];
      _selectedBlock = _blocks.length - 1;
    });
  }

  Future<void> _openDrawingPad() async {
    final strokes = <List<Offset>>[];
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('手绘画板'),
          content: SizedBox(
            width: 320,
            height: 260,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.black12),
              ),
              child: GestureDetector(
                onPanStart: (d) => setModal(() => strokes.add([d.localPosition])),
                onPanUpdate: (d) => setModal(() => strokes.last.add(d.localPosition)),
                child: CustomPaint(painter: _SketchPainter(strokes)),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => setModal(strokes.clear), child: const Text('清空')),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('插入画图')),
          ],
        ),
      ),
    );
    if (saved == true && strokes.isNotEmpty) {
      _addBlock(SixMemoBlock(
        id: 'b_${DateTime.now().millisecondsSinceEpoch}',
        type: 'drawing',
        caption: '手绘草图（${strokes.length} 笔）',
      ));
    }
  }

  void _openFormatSheet() {
    if (_blocks.isEmpty) return;
    final idx = _selectedBlock.clamp(0, _blocks.length - 1);
    final b = _blocks[idx];
    const palette = <String?>[null, '#DC2626', '#D97706', '#15803D', '#0891B2', '#6D28D9'];
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(SixTokens.s16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('极简文字格式（仅颜色 / 大小 / 粗斜体）', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: SixTokens.s12),
              Wrap(
                spacing: SixTokens.s8,
                children: [
                  FilterChip(
                    label: const Text('加粗'),
                    selected: b.bold,
                    onSelected: (v) {
                      setState(() => _blocks[idx] = b.copyWith(bold: v));
                      Navigator.pop(ctx);
                    },
                  ),
                  FilterChip(
                    label: const Text('斜体'),
                    selected: b.italic,
                    onSelected: (v) {
                      setState(() => _blocks[idx] = b.copyWith(italic: v));
                      Navigator.pop(ctx);
                    },
                  ),
                  for (final size in const [13.0, 15.0, 18.0, 22.0])
                    ChoiceChip(
                      label: Text('${size.toInt()}pt'),
                      selected: (b.fontSize ?? 15.0) == size,
                      onSelected: (_) {
                        setState(() => _blocks[idx] = b.copyWith(fontSize: size));
                        Navigator.pop(ctx);
                      },
                    ),
                ],
              ),
              const SizedBox(height: SixTokens.s12),
              Wrap(
                spacing: SixTokens.s12,
                children: [
                  for (final hex in palette)
                    InkWell(
                      onTap: () {
                        setState(() => _blocks[idx] = b.copyWith(colorHex: hex ?? ''));
                        Navigator.pop(ctx);
                      },
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: hex == null ? Colors.grey : Color(int.parse(hex.replaceFirst('#', '0xFF'))),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addVoiceMemo() async {
    final ctrl = TextEditingController();
    final transcript = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('语音录音与转写'),
        content: TextField(
          controller: ctrl,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(hintText: '输入或确认语音转写文本（供 AI 检索）'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存语音块')),
        ],
      ),
    );
    if (transcript == null || transcript.isEmpty) return;
    _addBlock(SixMemoBlock(
      id: 'b_${DateTime.now().millisecondsSinceEpoch}',
      type: 'audio',
      caption: '语音备忘',
      transcript: transcript,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? '新建备忘录' : '编辑备忘录'),
        actions: [
          if (widget.initial != null)
            IconButton(
              tooltip: '删除',
              icon: Icon(Icons.delete_outline, color: t.danger),
              onPressed: () async {
                await ref.read(sixProvider.notifier).client?.deleteMemo(widget.initial!.id);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('保存'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SixTokens.s16, SixTokens.s12, SixTokens.s16, SixTokens.s8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _titleCtrl,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    decoration: const InputDecoration(hintText: '标题', border: InputBorder.none, filled: false),
                  ),
                ),
                SizedBox(
                  width: 108,
                  child: TextField(
                    controller: _categoryCtrl,
                    decoration: const InputDecoration(labelText: '分类', isDense: true),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(SixTokens.s16),
              itemCount: _blocks.length,
              itemBuilder: (_, i) {
                final b = _blocks[i];
                if (b.type == 'todo') {
                  return Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          b.checked ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: b.checked ? t.accent : t.textMuted,
                        ),
                        onPressed: () => setState(() => _blocks[i] = b.copyWith(checked: !b.checked)),
                      ),
                      Expanded(
                        child: TextFormField(
                          initialValue: b.text,
                          onTap: () => _selectedBlock = i,
                          onChanged: (v) => _blocks[i] = b.copyWith(text: v),
                          style: TextStyle(
                            decoration: b.checked ? TextDecoration.lineThrough : null,
                            color: b.checked ? t.textMuted : t.textPrimary,
                          ),
                          decoration: const InputDecoration(hintText: '待办事项…', border: InputBorder.none, filled: false),
                        ),
                      ),
                    ],
                  );
                }
                if (b.type == 'text') {
                  Color? customColor;
                  if (b.colorHex != null && b.colorHex!.startsWith('#') && b.colorHex!.length == 7) {
                    customColor = Color(int.parse(b.colorHex!.replaceFirst('#', '0xFF')));
                  }
                  return TextFormField(
                    initialValue: b.text,
                    minLines: 1,
                    maxLines: null,
                    onTap: () => _selectedBlock = i,
                    onChanged: (v) => _blocks[i] = b.copyWith(text: v),
                    style: TextStyle(
                      fontSize: b.fontSize ?? 15,
                      fontWeight: b.bold ? FontWeight.w700 : FontWeight.normal,
                      fontStyle: b.italic ? FontStyle.italic : FontStyle.normal,
                      color: customColor ?? t.textPrimary,
                    ),
                    decoration: const InputDecoration(hintText: '记点什么…', border: InputBorder.none, filled: false),
                  );
                }
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  child: ListTile(
                    leading: Icon(switch (b.type) {
                      'drawing' => Icons.brush_outlined,
                      'image' => Icons.image_outlined,
                      'audio' => Icons.mic_outlined,
                      _ => Icons.attach_file,
                    }),
                    title: Text(b.caption ?? b.assetName ?? b.type),
                    subtitle: b.transcript != null ? Text('转写：${b.transcript}') : null,
                  ),
                );
              },
            ),
          ),
          // Exact 6 bottom tools: 画图 / 待办 / 文字格式 / 拍照/图片 / 附件 / 录音
          SafeArea(
            top: false,
            child: Container(
              height: 54,
              decoration: BoxDecoration(
                color: t.sidebar,
                border: Border(top: BorderSide(color: t.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  IconButton(tooltip: '画图', icon: const Icon(Icons.brush_outlined), onPressed: _openDrawingPad),
                  IconButton(
                    tooltip: '待办勾选',
                    icon: const Icon(Icons.check_circle_outline),
                    onPressed: () => _addBlock(
                      SixMemoBlock(id: 'b_${DateTime.now().millisecondsSinceEpoch}', type: 'todo', text: ''),
                    ),
                  ),
                  IconButton(tooltip: '文字格式', icon: const Icon(Icons.text_format), onPressed: _openFormatSheet),
                  IconButton(
                    tooltip: '拍照 / 图片',
                    icon: const Icon(Icons.photo_camera_outlined),
                    onPressed: () async {
                      final img = await ImagePicker().pickImage(source: ImageSource.gallery);
                      if (img != null) {
                        _addBlock(SixMemoBlock(
                          id: 'b_${DateTime.now().millisecondsSinceEpoch}',
                          type: 'image',
                          caption: img.name,
                        ));
                      }
                    },
                  ),
                  IconButton(
                    tooltip: '附件',
                    icon: const Icon(Icons.attach_file),
                    onPressed: () async {
                      final f = (await FilePicker.pickFiles()).firstOrNull;
                      if (f != null) {
                        _addBlock(SixMemoBlock(
                          id: 'b_${DateTime.now().millisecondsSinceEpoch}',
                          type: 'file',
                          caption: f.name,
                        ));
                      }
                    },
                  ),
                  IconButton(tooltip: '录音', icon: const Icon(Icons.mic_none_outlined), onPressed: _addVoiceMemo),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SketchPainter extends CustomPainter {
  const _SketchPainter(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF1E1B4B)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length; i++) {
        path.lineTo(s[i].dx, s[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SketchPainter oldDelegate) => true;
}
