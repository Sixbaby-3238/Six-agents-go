import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../desktop/platform.dart';
import '../../ui/common/qr_code.dart';
import '../models/six_models.dart';
import '../state/six_providers.dart';
import '../theme/six_tokens.dart';

/// Explicit `+ 新建会话` dialog/page.
/// This is the SOLE place in Six-agents-go where engine (`DSH / Codex / Antigravity`),
/// model (default), thinking effort (default), and workspace are configured.
Future<SixSession?> showSixCreateSessionDialog(BuildContext context, WidgetRef ref) {
  return showDialog<SixSession>(
    context: context,
    builder: (_) => const _CreateSessionDialog(),
  );
}

class _CreateSessionDialog extends ConsumerStatefulWidget {
  const _CreateSessionDialog();

  @override
  ConsumerState<_CreateSessionDialog> createState() => _CreateSessionDialogState();
}

class _CreateSessionDialogState extends ConsumerState<_CreateSessionDialog> {
  final _titleCtrl = TextEditingController();
  final _workspaceCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  String _backend = 'dsh';
  String _effort = 'default';
  String? _customGroupId;
  bool _submitting = false;
  String? _error;

  static const _engines = [
    ('dsh', 'DSH'),
    ('codex', 'Codex'),
    ('acp:agy', 'Antigravity'),
  ];

  static const _efforts = [
    ('default', '默认'),
    ('low', '低'),
    ('medium', '中'),
    ('high', '高'),
  ];

  @override
  void dispose() {
    _titleCtrl.dispose();
    _workspaceCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final created = await ref.read(sixProvider.notifier).createSession(
        backend: _backend,
        title: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
        model: _modelCtrl.text.trim().isEmpty ? null : _modelCtrl.text.trim(),
        effort: _effort == 'default' ? null : _effort,
        workspacePath: _workspaceCtrl.text.trim().isEmpty ? null : _workspaceCtrl.text.trim(),
        customGroupId: _customGroupId,
      );
      if (mounted) Navigator.of(context).pop(created);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final groups = ref.watch(sixProvider.select((s) => s.customGroups));
    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('新建会话'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('引擎（仅新建时指定，列表层不暴露）', style: TextStyle(fontSize: 12, color: t.textMuted)),
              const SizedBox(height: SixTokens.s8),
              SegmentedButton<String>(
                segments: [
                  for (final (id, label) in _engines) ButtonSegment(value: id, label: Text(label)),
                ],
                selected: {_backend},
                onSelectionChanged: (set) => setState(() => _backend = set.first),
              ),
              const SizedBox(height: SixTokens.s16),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: '会话名称（可选）', hintText: '例如：星璃 / 霁岚 / 代码审校'),
              ),
              const SizedBox(height: SixTokens.s12),
              TextField(
                controller: _modelCtrl,
                decoration: const InputDecoration(labelText: '模型', hintText: '默认（留空使用引擎默认模型）'),
              ),
              const SizedBox(height: SixTokens.s12),
              DropdownButtonFormField<String>(
                initialValue: _effort,
                decoration: const InputDecoration(labelText: '思考强度'),
                items: [
                  for (final (id, label) in _efforts) DropdownMenuItem(value: id, child: Text(label)),
                ],
                onChanged: (v) => setState(() => _effort = v ?? 'default'),
              ),
              const SizedBox(height: SixTokens.s12),
              TextField(
                controller: _workspaceCtrl,
                decoration: const InputDecoration(
                  labelText: '工作区目录（留空归入“默认工作区”）',
                  hintText: r'例如：D:\dev\Six-agents-go',
                ),
              ),
              if (groups.isNotEmpty) ...[
                const SizedBox(height: SixTokens.s12),
                DropdownButtonFormField<String?>(
                  initialValue: _customGroupId,
                  decoration: const InputDecoration(labelText: '自定义分组（可选）'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('不分组')),
                    for (final g in groups) DropdownMenuItem<String?>(value: g.id, child: Text(g.name)),
                  ],
                  onChanged: (v) => setState(() => _customGroupId = v),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: SixTokens.s12),
                Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('创建会话'),
        ),
      ],
    );
  }
}

/// Explicit `+ 新建群组` dialog: takes ONLY a group name because members hot-plug via `+` / `-`.
Future<SixGroup?> showSixCreateGroupDialog(BuildContext context, WidgetRef ref) {
  return showDialog<SixGroup>(
    context: context,
    builder: (_) => const _CreateGroupDialog(),
  );
}

class _CreateGroupDialog extends ConsumerStatefulWidget {
  const _CreateGroupDialog();

  @override
  ConsumerState<_CreateGroupDialog> createState() => _CreateGroupDialogState();
}

class _CreateGroupDialogState extends ConsumerState<_CreateGroupDialog> {
  final _nameCtrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入群组名称');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final created = await ref.read(sixProvider.notifier).createGroup(name);
      if (mounted) Navigator.of(context).pop(created);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('新建群组'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '群组名称',
                hintText: '创建后可在群设置中随时热插拔成员',
              ),
              onSubmitted: (_) => unawaited(_submit()),
            ),
            if (_error != null) ...[
              const SizedBox(height: SixTokens.s8),
              Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('创建群组'),
        ),
      ],
    );
  }
}

/// Connection & QR Pairing Dialog (supports both Desktop QR display & Mobile QR scan / manual URL).
Future<void> showSixConnectDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _ConnectDialog(),
  );
}

class _ConnectDialog extends ConsumerStatefulWidget {
  const _ConnectDialog();

  @override
  ConsumerState<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends ConsumerState<_ConnectDialog> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ref.read(sixProvider).endpointUrl;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _connectToken() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sixProvider.notifier).connect(endpointUrl: _urlCtrl.text, token: _tokenCtrl.text);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _claimCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sixProvider.notifier).claimQrPairing(
        endpointUrl: _urlCtrl.text,
        pairingCode: _codeCtrl.text,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('连接后端守护进程'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '输入 Tailscale LAN 或 Funnel 地址（例如 https://<node>.ts.net:8443 或 http://127.0.0.1:<port>）',
                style: TextStyle(fontSize: 12, color: t.textMuted),
              ),
              const SizedBox(height: SixTokens.s12),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(labelText: 'Daemon 地址'),
              ),
              const SizedBox(height: SixTokens.s12),
              TextField(
                controller: _codeCtrl,
                decoration: const InputDecoration(labelText: '一次性配对码（推荐）', hintText: '扫码或手动粘贴'),
              ),
              const SizedBox(height: SixTokens.s8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _claimCode,
                icon: const Icon(Icons.qr_code_2, size: SixTokens.iconSm),
                label: const Text('用配对码认领设备令牌'),
              ),
              const Divider(height: 24),
              TextField(
                controller: _tokenCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: '或直接输入 Bearer Token'),
              ),
              if (_error != null) ...[
                const SizedBox(height: SixTokens.s8),
                Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!isDesktop)
          TextButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    final nav = Navigator.of(context);
                    final ok = await nav.push<bool>(
                      MaterialPageRoute(builder: (_) => const SixQrScannerPage()),
                    );
                    if (ok == true && context.mounted) nav.pop();
                  },
            icon: const Icon(Icons.qr_code_scanner, size: SixTokens.iconSm),
            label: const Text('扫一扫'),
          ),
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('关闭')),
        FilledButton(onPressed: _busy ? null : _connectToken, child: const Text('令牌连接')),
      ],
    );
  }
}

/// Desktop QR code pairing sheet displaying a single-use pairing QR for Android 12 phone.
Future<void> showSixDesktopQrPairingDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _DesktopQrPairingDialog(),
  );
}

class _DesktopQrPairingDialog extends ConsumerStatefulWidget {
  const _DesktopQrPairingDialog();

  @override
  ConsumerState<_DesktopQrPairingDialog> createState() => _DesktopQrPairingDialogState();
}

class _DesktopQrPairingDialogState extends ConsumerState<_DesktopQrPairingDialog> {
  final _funnelCtrl = TextEditingController();
  String? _qrPayload;
  String? _code;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _funnelCtrl.text = ref.read(sixProvider).endpointUrl;
    unawaited(_generate());
  }

  @override
  void dispose() {
    _funnelCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) {
      setState(() => _error = '请先连接本地 Six-agents-go Daemon');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final endpoint = _funnelCtrl.text.trim();
      final res = await client.createPairingCode(endpoint: endpoint);
      final code = res['code']?.toString() ?? '';
      final uri = Uri(
        scheme: 'sixagents',
        host: 'pair',
        queryParameters: {'endpoint': endpoint, 'code': code},
      );
      if (mounted) {
        setState(() {
          _code = code;
          _qrPayload = uri.toString();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('扫码配对手机端'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _funnelCtrl,
              decoration: const InputDecoration(
                labelText: '手机可达的 Tailscale Funnel 地址',
                hintText: 'https://<node>.ts.net:8443',
              ),
            ),
            const SizedBox(height: SixTokens.s12),
            if (_loading)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (_qrPayload != null) ...[
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: QrCodeView(data: _qrPayload!, size: 200),
                ),
              ),
              const SizedBox(height: SixTokens.s8),
              SelectableText(
                '一次性配对码：$_code',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: t.textMuted),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: SixTokens.s8),
              Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _loading ? null : _generate, child: const Text('刷新二维码')),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('完成')),
      ],
    );
  }
}

/// Mobile QR Scanner page (`扫一扫`) claiming single-use `sixagents://pair?endpoint=...&code=...`.
class SixQrScannerPage extends ConsumerStatefulWidget {
  const SixQrScannerPage({super.key});

  @override
  ConsumerState<SixQrScannerPage> createState() => _SixQrScannerPageState();
}

class _SixQrScannerPageState extends ConsumerState<SixQrScannerPage> {
  bool _handled = false;
  String? _status;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null || !raw.startsWith('sixagents://pair')) continue;
      final uri = Uri.tryParse(raw);
      final endpoint = uri?.queryParameters['endpoint'] ?? '';
      final code = uri?.queryParameters['code'] ?? '';
      if (endpoint.isEmpty || code.isEmpty) continue;
      setState(() {
        _handled = true;
        _status = '正在认领设备配对码…';
      });
      try {
        await ref.read(sixProvider.notifier).claimQrPairing(endpointUrl: endpoint, pairingCode: code);
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (mounted) {
          setState(() {
            _handled = false;
            _status = '配对失败：$e';
          });
        }
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫一扫配对电脑端')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(onDetect: (c) => unawaited(_onDetect(c))),
          if (_status != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_status!, style: const TextStyle(color: Colors.white)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
