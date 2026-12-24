import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Opens a wide, spacious 2-column Telemetry Dashboard modal for `上下文详图` (ideal on PC).
Future<void> showSixContextInsightDialog(BuildContext context, SixSession session) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = SixTokens.of(ctx);
      return Dialog(
        backgroundColor: t.canvas,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: t.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980, maxHeight: 740),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
                decoration: BoxDecoration(
                  color: t.sidebar,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  border: Border(bottom: BorderSide(color: t.border)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.donut_large_rounded, color: t.accent, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '上下文详图 · ${session.title}',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary),
                          ),
                          Text(
                            '${session.internalId} · ${session.model ?? '默认模型'} · ${session.workspacePath ?? session.workspaceLabel}',
                            style: TextStyle(fontSize: 12, color: t.textMuted),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SixContextInsightView(session: session, expandedModal: true),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Full `dsh-context`-level 6-dimension visual Context Insight dashboard.
/// - Renders real Ring Gauge, Stacked Composition Bar, Cache Hit Gauge, Timing Phase Bar,
///   Tool Distribution Horizontal Bar Chart, Turn Evolution Timeline Chart, and Context Block Browser.
/// - Strict Honesty Rule: any null field from the backend is rendered as `未知`, NEVER fabricated!
class SixContextInsightView extends ConsumerStatefulWidget {
  const SixContextInsightView({super.key, required this.session, this.expandedModal = false});

  final SixSession session;
  final bool expandedModal;

  @override
  ConsumerState<SixContextInsightView> createState() => _SixContextInsightViewState();
}

class _SixContextInsightViewState extends ConsumerState<SixContextInsightView> {
  Map<String, Object?>? _snapshot;
  bool _loading = true;
  String? _error;

  static const _segmentColors = <String, Color>{
    'system': Color(0xFF7C3AED),
    'tools': Color(0xFF4F46E5),
    'user': Color(0xFF2563EB),
    'inject': Color(0xFF0891B2),
    'skill': Color(0xFF059669),
    'assistant': Color(0xFFD97706),
    'tool_result': Color(0xFFE11D48),
  };

  static const _phaseMeta = [
    ('modelWaitMs', '模型等待', Color(0xFF6366F1)),
    ('reasoningMs', '推理思考', Color(0xFF8B5CF6)),
    ('replyMs', '正文输出', Color(0xFF06B6D4)),
    ('toolArgsMs', '工具参数', Color(0xFFF59E0B)),
    ('toolExecMs', '工具执行', Color(0xFF10B981)),
    ('overheadMs', '系统开销', Color(0xFF94A3B8)),
  ];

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

  Map<String, Object?> _mapOf(Object? raw) => raw is Map<String, Object?> ? raw : const {};

  num? _numOf(Object? v) => v is num && v.isFinite ? v : null;

  String _fmtTokens(num? n) {
    if (n == null) return '未知';
    final v = n.toDouble();
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(2)}M';
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}K';
    return '${n.round()}';
  }

  String _fmtMs(num? ms) {
    if (ms == null) return '未知';
    final v = ms.toDouble();
    if (v >= 60000) return '${(v / 60000).toStringAsFixed(1)} min';
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)} s';
    return '${ms.round()} ms';
  }

  String _fmtPct(num? ratio, {bool alreadyPercent = false}) {
    if (ratio == null) return '未知';
    final pct = alreadyPercent ? ratio.toDouble() : ratio.toDouble() * 100.0;
    return '${pct.toStringAsFixed(1)}%';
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

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final quota = ref.watch(sixProvider.select((s) => s.quota));
    if (_loading) return const Center(child: CircularProgressIndicator());

    final snap = _snapshot ?? const <String, Object?>{};
    // Supports BOTH canonical `dsh-context` schema (`currentContext`, `overview`, `tokenStats`,
    // `timingStats`, `timeline`, `browser`) AND legacy flat keys (`usage`, `cache`, `composition`, `tools`).
    final currentCtx = _mapOf(snap['currentContext']);
    final overview = _mapOf(snap['overview']);
    final tokenStats = _mapOf(snap['tokenStats']);
    final timingStats = _mapOf(snap['timingStats']);
    final browser = _mapOf(snap['browser']);
    final events = _mapOf(overview['events']);
    final ioCounts = _mapOf(overview['ioCounts']);
    final phases = _mapOf(timingStats['phases']);

    final legacyUsage = _mapOf(snap['usage']);
    final legacyCache = _mapOf(snap['cache']);
    final legacyComp = _mapOf(snap['composition']);
    final legacyTools = _mapOf(snap['tools']);

    final usedTokens = _numOf(currentCtx['usedTokens']) ?? _numOf(legacyUsage['usedTokens']);
    final windowLimit = _numOf(currentCtx['windowLimitTokens']) ?? _numOf(legacyUsage['windowLimitTokens']);
    final rawRatio = _numOf(currentCtx['usageRatio']);
    final legacyPct = _numOf(legacyUsage['utilizationPercent']);
    final usagePercent = rawRatio != null
        ? (rawRatio.toDouble() * 100.0)
        : (legacyPct?.toDouble() ??
            (usedTokens != null && windowLimit != null && windowLimit > 0
                ? (usedTokens / windowLimit) * 100.0
                : null));

    final cumulativeTokens = _numOf(tokenStats['cumulativeTokens']);
    final rawCacheRate = _numOf(tokenStats['cacheHitRate']);
    final legacyCachePct = _numOf(legacyCache['hitRatePercent']);
    final cacheHitPercent = rawCacheRate != null ? rawCacheRate.toDouble() * 100.0 : legacyCachePct?.toDouble();

    final segmentsRaw = currentCtx['segments'] as List<Object?>?;
    final segments = [
      if (segmentsRaw != null)
        for (final s in segmentsRaw)
          if (s is Map)
            (
              key: (s['key'] ?? '').toString(),
              label: (s['label'] ?? s['key'] ?? '').toString(),
              tokens: _numOf(s['tokens']) ?? 0,
              ratio: (_numOf(s['ratio']) ?? 0).toDouble(),
            ),
    ];

    final toolDistRaw = overview['toolCallDist'] as List<Object?>?;
    final toolDist = [
      if (toolDistRaw != null)
        for (final item in toolDistRaw)
          if (item is Map && item['name'] != null)
            (name: item['name'].toString(), count: (_numOf(item['count']) ?? 0).toInt()),
    ];

    final timelineRaw = snap['timeline'] as List<Object?>?;
    final timeline = [
      if (timelineRaw != null)
        for (final item in timelineRaw)
          if (item is Map<String, Object?>) item,
    ];

    final browserGroupsRaw = browser['groups'] as List<Object?>?;
    final browserGroups = [
      if (browserGroupsRaw != null)
        for (final item in browserGroupsRaw)
          if (item is Map<String, Object?>) item,
    ];

    final cards = <Widget>[
      _buildWindowAndOverviewCard(
        t: t,
        usedTokens: usedTokens,
        windowLimit: windowLimit,
        usagePercent: usagePercent,
        cumulativeTokens: cumulativeTokens,
        overview: overview,
        events: events,
      ),
      _buildCacheAndHealthCard(
        t: t,
        cacheHitPercent: cacheHitPercent,
        timingStats: timingStats,
        phases: phases,
        events: events,
      ),
      _buildCompositionCard(
        t: t,
        segments: segments,
        usedTokens: usedTokens,
        windowLimit: windowLimit,
        legacyComp: legacyComp,
      ),
      _buildToolsCard(t: t, ioCounts: ioCounts, toolDist: toolDist, legacyTools: legacyTools),
      _buildTimelineCard(t: t, timeline: timeline, windowLimit: windowLimit),
      _buildBrowserAndMetaCard(t: t, browserGroups: browserGroups, quota: quota),
    ];

    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns = widget.expandedModal && constraints.maxWidth >= 760;
          return ListView(
            padding: const EdgeInsets.all(SixTokens.s16),
            children: [
              // Action Header (Refresh + Expand Full Dashboard on Desktop)
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      widget.session.model ?? '默认模型',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.accent),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      usedTokens == null ? '等待首轮采样（缺失项诚实标“未知”）' : '实时上下文遥测',
                      style: TextStyle(fontSize: 11, color: t.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新遥测',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: _load,
                  ),
                  if (isDesktop && !widget.expandedModal)
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(showSixContextInsightDialog(context, widget.session)),
                      icon: const Icon(Icons.open_in_full_rounded, size: 15),
                      label: const Text('放大详图', style: TextStyle(fontSize: 12)),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 8),
                  child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
                ),
              const SizedBox(height: SixTokens.s12),
              if (twoColumns)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          cards[0],
                          const SizedBox(height: SixTokens.s12),
                          cards[2],
                          const SizedBox(height: SixTokens.s12),
                          cards[4],
                        ],
                      ),
                    ),
                    const SizedBox(width: SixTokens.s12),
                    Expanded(
                      child: Column(
                        children: [
                          cards[1],
                          const SizedBox(height: SixTokens.s12),
                          cards[3],
                          const SizedBox(height: SixTokens.s12),
                          cards[5],
                        ],
                      ),
                    ),
                  ],
                )
              else
                for (var i = 0; i < cards.length; i++) ...[
                  cards[i],
                  if (i < cards.length - 1) const SizedBox(height: SixTokens.s12),
                ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildWindowAndOverviewCard({
    required SixTokens t,
    required num? usedTokens,
    required num? windowLimit,
    required double? usagePercent,
    required num? cumulativeTokens,
    required Map<String, Object?> overview,
    required Map<String, Object?> events,
  }) {
    final gaugeColor = usagePercent == null
        ? t.border
        : usagePercent > 85
        ? t.danger
        : usagePercent > 65
        ? t.warning
        : t.accent;

    return _InsightCard(
      title: '1. 用量与上下文窗口',
      icon: Icons.donut_large_rounded,
      children: [
        Row(
          children: [
            SizedBox(
              width: 98,
              height: 98,
              child: CustomPaint(
                painter: _RingGaugePainter(
                  fraction: usagePercent == null ? 0 : (usagePercent / 100).clamp(0.0, 1.0),
                  trackColor: t.surfaceElevated,
                  progressColor: gaugeColor,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        usagePercent == null ? '未知' : '${usagePercent.toStringAsFixed(0)}%',
                        style: TextStyle(
                          fontSize: usagePercent == null ? 15 : 20,
                          fontWeight: FontWeight.w700,
                          color: usagePercent == null ? t.textMuted : t.textPrimary,
                        ),
                      ),
                      Text('窗口占用', style: TextStyle(fontSize: 10, color: t.textMuted)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: SixTokens.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _kv(t, '已用上下文', usedTokens == null ? '未知' : '${_fmtTokens(usedTokens)} tokens'),
                  _kv(t, '窗口上限', windowLimit == null ? '未知' : '${_fmtTokens(windowLimit)} tokens'),
                  _kv(t, '占用比例', usagePercent == null ? '未知' : _fmtPct(usagePercent, alreadyPercent: true)),
                  _kv(t, '累计总消耗', cumulativeTokens == null ? '未知' : '${_fmtTokens(cumulativeTokens)} tokens'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: SixTokens.s12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _kpiChip(t, '对话轮次', _val(overview['turns'])),
            _kpiChip(t, '执行步骤', _val(overview['steps'])),
            _kpiChip(t, '模型回复', _val(overview['modelReplies'])),
            _kpiChip(t, '已载技能', _val(overview['skillsLoaded'])),
            _kpiChip(t, '压缩次数', _val(events['compactions'])),
            _kpiChip(t, '上下文注入', _val(events['injects'])),
          ],
        ),
      ],
    );
  }

  Widget _buildCacheAndHealthCard({
    required SixTokens t,
    required double? cacheHitPercent,
    required Map<String, Object?> timingStats,
    required Map<String, Object?> phases,
    required Map<String, Object?> events,
  }) {
    final hitColor = cacheHitPercent == null
        ? t.textMuted
        : cacheHitPercent >= 75
        ? t.success
        : cacheHitPercent >= 40
        ? t.warning
        : t.danger;
    final hitStatus = cacheHitPercent == null
        ? '未知'
        : cacheHitPercent >= 75
        ? '极佳'
        : cacheHitPercent >= 40
        ? '良好'
        : '偏低';

    final phaseEntries = [
      for (final (key, label, color) in _phaseMeta)
        if (_numOf(phases[key]) != null && _numOf(phases[key])! > 0)
          (label: label, ms: _numOf(phases[key])!.toDouble(), color: color),
    ];
    final totalPhaseMs = phaseEntries.fold<double>(0, (acc, e) => acc + e.ms);

    return _InsightCard(
      title: '2. 缓存与上下文健康度',
      icon: Icons.bolt_rounded,
      children: [
        Row(
          children: [
            Text('Cache Hit 命中率', style: TextStyle(fontSize: 12, color: t.textMuted)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: hitColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                cacheHitPercent == null ? '未知' : '${cacheHitPercent.toStringAsFixed(1)}% · $hitStatus',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: hitColor),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: cacheHitPercent == null ? 0 : (cacheHitPercent / 100).clamp(0.0, 1.0),
            minHeight: 10,
            backgroundColor: t.surfaceElevated,
            color: hitColor,
          ),
        ),
        const SizedBox(height: SixTokens.s12),
        _kv(t, '活跃总耗时', _fmtMs(_numOf(timingStats['activeDurationMs']))),
        _kv(t, '生成吞吐速率', _val(timingStats['tokensPerSecond'], suffix: ' tok/s')),
        _kv(t, '裁剪次数', _val(events['prunes'])),
        if (totalPhaseMs > 0) ...[
          const SizedBox(height: SixTokens.s12),
          Text('耗时阶段拆解', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textSecondary)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  for (final p in phaseEntries)
                    Expanded(
                      flex: math.max(1, ((p.ms / totalPhaseMs) * 1000).round()),
                      child: Container(color: p.color),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              for (final p in phaseEntries)
                _legendDot(t, p.color, '${p.label} ${_fmtMs(p.ms)}'),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCompositionCard({
    required SixTokens t,
    required List<({String key, String label, num tokens, double ratio})> segments,
    required num? usedTokens,
    required num? windowLimit,
    required Map<String, Object?> legacyComp,
  }) {
    final totalSegTokens = segments.fold<double>(0, (acc, s) => acc + s.tokens.toDouble());
    final denom = (windowLimit != null && windowLimit > totalSegTokens && totalSegTokens > 0)
        ? windowLimit.toDouble()
        : totalSegTokens;
    final freeTokens = (windowLimit != null && totalSegTokens > 0 && windowLimit > totalSegTokens)
        ? (windowLimit.toDouble() - totalSegTokens)
        : 0.0;

    return _InsightCard(
      title: '3. 上下文构成拆分',
      icon: Icons.layers_rounded,
      children: [
        if (totalSegTokens > 0) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 18,
              child: Row(
                children: [
                  for (final s in segments)
                    if (s.tokens > 0)
                      Expanded(
                        flex: math.max(1, ((s.tokens / denom) * 1000).round()),
                        child: Tooltip(
                          message: '${s.label}: ${_fmtTokens(s.tokens)} tokens (${(s.ratio * 100).toStringAsFixed(1)}%)',
                          child: Container(color: _segmentColors[s.key] ?? t.accent),
                        ),
                      ),
                  if (freeTokens > 0)
                    Expanded(
                      flex: math.max(1, ((freeTokens / denom) * 1000).round()),
                      child: Tooltip(
                        message: '剩余可用窗口: ${_fmtTokens(freeTokens)} tokens',
                        child: Container(color: t.surfaceElevated),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: SixTokens.s12),
          for (final s in segments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _segmentColors[s.key] ?? t.accent,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.label, style: TextStyle(fontSize: 12, color: t.textSecondary))),
                  Text(
                    '${_fmtTokens(s.tokens)} (${(s.ratio * 100).toStringAsFixed(1)}%)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: t.textPrimary),
                  ),
                ],
              ),
            ),
        ] else ...[
          // Visual placeholder bar showing available window capacity honestly
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              height: 18,
              color: t.surfaceElevated,
              alignment: Alignment.center,
              child: Text(
                windowLimit != null ? '可用窗口 ${_fmtTokens(windowLimit)} tokens · 待首轮构成采样' : '暂无构成拆分采样',
                style: TextStyle(fontSize: 10, color: t.textMuted),
              ),
            ),
          ),
          const SizedBox(height: SixTokens.s8),
          _kv(t, 'System Prompt / 指令', _val(legacyComp['systemTokens'])),
          _kv(t, '对话历史消息', _val(legacyComp['conversationTokens'])),
          _kv(t, '工具定义与返回', _val(legacyComp['toolTokens'])),
          _kv(t, '文件与附件', _val(legacyComp['attachmentTokens'])),
        ],
      ],
    );
  }

  Widget _buildToolsCard({
    required SixTokens t,
    required Map<String, Object?> ioCounts,
    required List<({String name, int count})> toolDist,
    required Map<String, Object?> legacyTools,
  }) {
    final maxCount = toolDist.isEmpty ? 1 : toolDist.map((e) => e.count).reduce(math.max);
    return _InsightCard(
      title: '4. 工具调用与执行分布',
      icon: Icons.build_rounded,
      children: [
        if (ioCounts.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _kpiChip(t, '用户提问', _val(ioCounts['user'])),
              _kpiChip(t, '读文件', _val(ioCounts['read'])),
              _kpiChip(t, '写/改文件', _val(ioCounts['write'])),
              _kpiChip(t, '检索', _val(ioCounts['search'])),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
        ],
        if (toolDist.isNotEmpty)
          for (final item in toolDist.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      item.name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (item.count / maxCount).clamp(0.05, 1.0),
                        minHeight: 10,
                        backgroundColor: t.surfaceElevated,
                        color: t.cyan,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '${item.count}',
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textPrimary),
                    ),
                  ),
                ],
              ),
            )
        else ...[
          _kv(t, '累计调用次数', _val(legacyTools['totalCalls'])),
          _kv(t, '成功 / 失败', '${_val(legacyTools['successCalls'])} / ${_val(legacyTools['failedCalls'])}'),
          _kv(t, '高频工具', _val(legacyTools['topToolsSummary'])),
        ],
      ],
    );
  }

  Widget _buildTimelineCard({
    required SixTokens t,
    required List<Map<String, Object?>> timeline,
    required num? windowLimit,
  }) {
    return _InsightCard(
      title: '5. 多轮上下文演化时间轴',
      icon: Icons.show_chart_rounded,
      children: [
        if (timeline.isEmpty)
          Container(
            height: 84,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: t.surfaceElevated.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '尚无轮次采样数据（发送对话后自动绘制 Token 增长曲线）',
              style: TextStyle(fontSize: 12, color: t.textMuted),
              textAlign: TextAlign.center,
            ),
          )
        else ...[
          SizedBox(
            height: 120,
            child: CustomPaint(
              painter: _TimelineBarChartPainter(
                points: [
                  for (final p in timeline)
                    (
                      tokens: (_numOf(p['actualTokens']) ?? _numOf(p['outputTokens']) ?? 0).toDouble(),
                      cacheRate: _numOf(p['cacheRate'])?.toDouble(),
                    ),
                ],
                windowLimit: windowLimit?.toDouble(),
                barColor: t.accent,
                cacheLineColor: t.success,
                gridColor: t.border,
              ),
            ),
          ),
          const SizedBox(height: SixTokens.s8),
          for (final p in timeline.reversed.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(6)),
                    child: Text('T${p['turn'] ?? '?'}', style: TextStyle(fontSize: 11, color: t.accent)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      (p['userPreview'] ?? p['replyPreview'] ?? '步骤 #${p['step'] ?? ''}').toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _fmtTokens(_numOf(p['actualTokens'])),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textPrimary),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildBrowserAndMetaCard({
    required SixTokens t,
    required List<Map<String, Object?>> browserGroups,
    required Map<String, Object?>? quota,
  }) {
    return _InsightCard(
      title: '6. 上下文区块与会话元信息',
      icon: Icons.folder_special_outlined,
      children: [
        if (browserGroups.isNotEmpty) ...[
          for (final grp in browserGroups)
            if ((_numOf(grp['itemCount']) ?? 0) > 0)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                title: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _segmentColors[(grp['key'] ?? '').toString()] ?? t.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${grp['label'] ?? grp['key']} (${grp['itemCount']} 项)',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textPrimary),
                      ),
                    ),
                    Text(
                      '${_fmtTokens(_numOf(grp['estimatedTokens']))} tok',
                      style: TextStyle(fontSize: 11, color: t.textMuted),
                    ),
                  ],
                ),
                children: [
                  for (final it in (grp['items'] as List<Object?>? ?? const []).take(6))
                    if (it is Map)
                      ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.only(left: 16, right: 4),
                        title: Text(
                          (it['title'] ?? '区块').toString(),
                          style: TextStyle(fontSize: 12, color: t.textSecondary),
                        ),
                        subtitle: Text(
                          (it['content'] ?? '').toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: t.textMuted),
                        ),
                        trailing: Text(
                          _fmtTokens(_numOf(it['tokens'])),
                          style: TextStyle(fontSize: 11, color: t.textMuted),
                        ),
                      ),
                ],
              ),
          const Divider(height: 16),
        ],
        _kv(t, '内部 ID', widget.session.internalId),
        _kv(t, '模型', _val(widget.session.model)),
        _kv(t, '思考强度', _val(widget.session.effort)),
        _kv(t, '工作区', widget.session.workspacePath ?? widget.session.workspaceLabel),
        _kv(t, '连接状态', widget.session.connectionStateLabel),
        if (widget.session.backend == 'acp:agy') ...[
          const Divider(height: 16),
          _kv(t, 'Antigravity 剩余额度', _val(quota?['remainingPercent'], suffix: '%')),
          _kv(t, '额度重置时间', _val(quota?['resetAt'])),
        ],
      ],
    );
  }

  Widget _kpiChip(SixTokens t, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 10, color: t.textMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: value == '未知' ? t.textMuted : t.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(SixTokens t, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 11, color: t.textMuted)),
      ],
    );
  }

  Widget _kv(SixTokens t, String label, String value) {
    final unknown = value == '未知';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 12, color: t.textMuted))),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12,
                fontWeight: unknown ? FontWeight.normal : FontWeight.w600,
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
      padding: const EdgeInsets.all(SixTokens.s16),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: SixTokens.iconSm, color: t.accent),
              const SizedBox(width: SixTokens.s8),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: t.textPrimary)),
              ),
            ],
          ),
          const SizedBox(height: SixTokens.s12),
          ...children,
        ],
      ),
    );
  }
}

class _RingGaugePainter extends CustomPainter {
  _RingGaugePainter({required this.fraction, required this.trackColor, required this.progressColor});

  final double fraction;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 12) / 2;
    const stroke = 10.0;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    if (fraction > 0) {
      final arcPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * fraction.clamp(0.0, 1.0),
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingGaugePainter old) =>
      old.fraction != fraction || old.trackColor != trackColor || old.progressColor != progressColor;
}

class _TimelineBarChartPainter extends CustomPainter {
  _TimelineBarChartPainter({
    required this.points,
    required this.windowLimit,
    required this.barColor,
    required this.cacheLineColor,
    required this.gridColor,
  });

  final List<({double tokens, double? cacheRate})> points;
  final double? windowLimit;
  final Color barColor;
  final Color cacheLineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * (i / 4);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final maxVal = math.max(
      windowLimit ?? 0,
      points.map((p) => p.tokens).fold<double>(1, math.max),
    );
    final slotW = size.width / points.length;
    final barW = math.min(24.0, math.max(6.0, slotW * 0.56));

    final barPaint = Paint()..color = barColor.withValues(alpha: 0.85);
    final linePaint = Paint()
      ..color = cacheLineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final path = Path();
    var hasPath = false;

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final cx = slotW * i + slotW / 2;
      final h = ((p.tokens / maxVal).clamp(0.04, 1.0)) * (size.height - 12);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - barW / 2, size.height - h, barW, h),
        const Radius.circular(4),
      );
      canvas.drawRRect(rect, barPaint);

      if (p.cacheRate != null) {
        final cy = size.height - (p.cacheRate!.clamp(0.0, 1.0) * (size.height - 16)) - 8;
        if (!hasPath) {
          path.moveTo(cx, cy);
          hasPath = true;
        } else {
          path.lineTo(cx, cy);
        }
        canvas.drawCircle(Offset(cx, cy), 3.2, Paint()..color = cacheLineColor);
      }
    }
    if (hasPath) canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _TimelineBarChartPainter old) => old.points != points;
}
