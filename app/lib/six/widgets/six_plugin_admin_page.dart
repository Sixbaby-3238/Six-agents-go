import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Lightweight Backend Plugin & MCP Admin Page (replaces 34k lines of legacy heavy plugin UI).
/// Supports: toggling backend DSH plugins, viewing/editing redacted MCP servers, and restarting single drivers.
class SixPluginAdminPage extends ConsumerStatefulWidget {
  const SixPluginAdminPage({super.key});

  @override
  ConsumerState<SixPluginAdminPage> createState() => _SixPluginAdminPageState();
}

class _SixPluginAdminPageState extends ConsumerState<SixPluginAdminPage> {
  List<SixPluginItem> _plugins = const [];
  List<SixMcpServer> _mcps = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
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
      final results = await Future.wait([client.listPlugins(), client.listMcpServers()]);
      if (mounted) {
        setState(() {
          _plugins = results[0] as List<SixPluginItem>;
          _mcps = results[1] as List<SixMcpServer>;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _togglePlugin(SixPluginItem item, bool next) async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;
    try {
      await client.togglePlugin(item.id, next);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('切换失败：$e')));
    }
  }

  Future<void> _restartDriver(String driverId) async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) return;
    try {
      await client.restartDriver(driverId);
      await ref.read(sixProvider.notifier).refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已触发重启驱动：$driverId')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('重启失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final drivers = ref.watch(sixProvider.select((s) => s.drivers));
    return Scaffold(
      appBar: AppBar(
        title: const Text('驱动、插件与 MCP 管理'),
        actions: [
          IconButton(tooltip: '刷新', icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(SixTokens.s16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: SixTokens.s12),
                    child: Text(_error!, style: TextStyle(color: t.danger)),
                  ),
                Text('后端驱动状态', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textMuted)),
                const SizedBox(height: SixTokens.s8),
                if (drivers.isEmpty)
                  Card(
                    child: ListTile(
                      leading: Icon(Icons.memory, color: t.textMuted),
                      title: const Text('暂无受管驱动'),
                      subtitle: const Text('后端守护进程以无头模式运行时可按需拉起 DSH / Codex / Antigravity'),
                    ),
                  )
                else
                  for (final d in drivers)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.circle,
                          size: 12,
                          color: d.state == 'running'
                              ? t.success
                              : (d.state == 'auth_failed' ? t.danger : t.warning),
                        ),
                        title: Text(d.label),
                        subtitle: Text('状态：${d.state}${d.pid != null ? ' · PID ${d.pid}' : ''}'),
                        trailing: OutlinedButton(
                          onPressed: () => unawaited(_restartDriver(d.id)),
                          child: const Text('单独重启'),
                        ),
                      ),
                    ),
                const SizedBox(height: SixTokens.s20),
                Text('后端插件开关（不含重型前端插槽）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textMuted)),
                const SizedBox(height: SixTokens.s8),
                if (_plugins.isEmpty)
                  const Card(child: ListTile(title: Text('暂无已登记的后端插件')))
                else
                  for (final p in _plugins)
                    Card(
                      child: SwitchListTile(
                        value: p.enabled,
                        onChanged: (v) => unawaited(_togglePlugin(p, v)),
                        title: Text(p.name),
                        subtitle: Text(
                          p.restartRequired ? '${p.description}（需重启驱动生效）' : p.description,
                        ),
                      ),
                    ),
                const SizedBox(height: SixTokens.s20),
                Text('MCP 服务（敏感凭据已脱敏）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textMuted)),
                const SizedBox(height: SixTokens.s8),
                if (_mcps.isEmpty)
                  const Card(child: ListTile(title: Text('暂无自定义 MCP 服务（内置 six-memo 共享备忘录自动注入）')))
                else
                  for (final m in _mcps)
                    Card(
                      child: ListTile(
                        leading: Icon(Icons.extension_outlined, color: m.enabled ? t.accent : t.textMuted),
                        title: Text(m.name),
                        subtitle: Text('${m.transport} · ${m.command ?? m.url ?? ''}'),
                        trailing: Text(m.enabled ? '已启用' : '已停用', style: TextStyle(color: t.textMuted, fontSize: 12)),
                      ),
                    ),
              ],
            ),
    );
  }
}
