import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Full `dsh-context`-level 6-section context insight panel.
/// Strict Honesty Rule: any null field from the backend is rendered as `未知`, NEVER fabricated!
class SixContextInsightView extends ConsumerStatefulWidget {
  const SixContextInsightView({super.key, required this.session});

  final SixSession session;

  @override
  ConsumerState<SixContextInsightView> createState() => _SixContextInsightViewState();
}

class _SixContextInsightViewState extends ConsumerState<SixContextInsightView> {
  Map<String, Object?>? _snapshot;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant SixContextInsightView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.internalId != widget.session.internalId) {
      unawaited(_load());
    }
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
      final data = await client.getContextInsight(widget.session.internalId);
      if (mounted) setState(() => _snapshot = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _val(Object? v, {String suffix = ''}) {
    if (v == null) return '未知';
    if (v is num) {
      if (v is double) return '${v.toStringAsFixed(1)}$suffix';
      return '$v$suffix';
    }
    final s = v.toString().trim();
    return s.isEmpty ? '未知' : '$s$suffix';
  }

  Map<String, Object?> _section(String key) {
    final raw = _snapshot?[key];
    return raw is Map<String, Object?> ? raw : const {};
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final quota = ref.watch(sixProvider.select((s) => s.quota));
    if (_loading) return const Center(child: CircularProgressIndicator());

    final usage = _section('usage');
    final cache = _section('cache');
    final comp = _section('composition');
    final tools = _section('tools');
    final compact = _section('compaction');
    final meta = _section('session');

    final ratio = (usage['utilizationPercent'] as num?)?.toDouble();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(SixTokens.s16),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: SixTokens.s12),
              child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
            ),
          _InsightCard(
            title: '1. 用量与上下文窗口',
            icon: Icons.donut_large_outlined,
            children: [
              if (ratio != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (ratio / 100).clamp(0.0, 1.0),
                    minHeight: 8,
                    backgroundColor: t.surfaceElevated,
                    color: ratio > 85 ? t.danger : (ratio > 65 ? t.warning : t.accent),
                  ),
                ),
                const SizedBox(height: SixTokens.s8),
              ],
              _kv(t, '已用上下文', _val(usage['usedTokens'], suffix: ' tokens')),
              _kv(t, '窗口上限', _val(usage['windowLimitTokens'], suffix: ' tokens')),
              _kv(t, '占用比例', _val(usage['utilizationPercent'], suffix: '%')),
              _kv(t, '当前轮输入 / 输出', '${_val(usage['inputTokens'])} / ${_val(usage['outputTokens'])}'),
              _kv(t, '推理思考 Token', _val(usage['reasoningTokens'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          _InsightCard(
            title: '2. 缓存与上下文健康度',
            icon: Icons.bolt_outlined,
            children: [
              _kv(t, 'Cache Hit 命中率', _val(cache['hitRatePercent'], suffix: '%')),
              _kv(t, '缓存读取 / 未命中', '${_val(cache['cachedReadTokens'])} / ${_val(cache['cacheMissTokens'])}'),
              _kv(t, '缓存状态', _val(cache['status'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          _InsightCard(
            title: '3. 上下文构成拆分',
            icon: Icons.layers_outlined,
            children: [
              _kv(t, 'System Prompt / 指令', _val(comp['systemTokens'])),
              _kv(t, '对话历史消息', _val(comp['conversationTokens'])),
              _kv(t, '工具定义与返回', _val(comp['toolTokens'])),
              _kv(t, '文件与附件', _val(comp['attachmentTokens'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          _InsightCard(
            title: '4. 工具调用与执行分布',
            icon: Icons.build_outlined,
            children: [
              _kv(t, '累计调用次数', _val(tools['totalCalls'])),
              _kv(t, '成功 / 失败', '${_val(tools['successCalls'])} / ${_val(tools['failedCalls'])}'),
              _kv(t, '高频工具', _val(tools['topToolsSummary'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          _InsightCard(
            title: '5. 压缩与上下文回收',
            icon: Icons.compress_outlined,
            children: [
              _kv(t, '已压缩次数', _val(compact['compactionCount'])),
              _kv(t, '上次压缩回收', _val(compact['lastReclaimedTokens'], suffix: ' tokens')),
              _kv(t, '上次压缩时间', _val(compact['lastCompactedAt'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          _InsightCard(
            title: '6. 会话与模型元信息',
            icon: Icons.info_outline,
            children: [
              _kv(t, '内部 ID', widget.session.internalId),
              _kv(t, '模型', _val(meta['model'] ?? widget.session.model)),
              _kv(t, '思考强度', _val(meta['effort'] ?? widget.session.effort)),
              _kv(t, '工作区', widget.session.workspacePath ?? widget.session.workspaceLabel),
              _kv(t, '连接状态', widget.session.connectionStateLabel),
              if (widget.session.backend == 'acp:agy') ...[
                const Divider(height: 16),
                _kv(t, 'Antigravity 剩余额度', _val(quota?['remainingPercent'], suffix: '%')),
                _kv(t, '额度重置时间', _val(quota?['resetAt'])),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _kv(SixTokens t, String label, String value) {
    final unknown = value == '未知';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: t.textMuted))),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 13,
                fontWeight: unknown ? FontWeight.normal : FontWeight.w500,
                color: unknown ? t.textMuted : t.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InsightCard extends StatelessWidget {
  const _InsightCard({required this.title, required this.icon, required this.children});

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(SixTokens.s12),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: SixTokens.iconSm, color: t.accent),
              const SizedBox(width: SixTokens.s8),
              Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textPrimary)),
            ],
          ),
          const SizedBox(height: SixTokens.s8),
          ...children,
        ],
      ),
    );
  }
}
