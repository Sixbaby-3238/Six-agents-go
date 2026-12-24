import 'dart:async';

import 'package:file_picker/file_picker.dart';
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
/// model (auto-detected dropdown, default), thinking effort (default), and workspace
/// (dropdown + folder picker popup) are configured.
Future<SixSession?> showSixCreateSessionDialog(BuildContext context, WidgetRef ref) {
  return showDialog<SixSession>(
    context: context,
    builder: (_) => const _CreateSessionDialog(),
  );
}

class _ModelOption {
  const _ModelOption({required this.id, required this.label, this.detected = false, this.efforts});

  final String id;
  final String label;
  final bool detected;
  final List<(String, String)>? efforts;
}

class _WorkspaceOption {
  const _WorkspaceOption({required this.name, required this.path});

  final String name;
  final String path;
}

class _CreateSessionDialog extends ConsumerStatefulWidget {
  const _CreateSessionDialog();

  @override
  ConsumerState<_CreateSessionDialog> createState() => _CreateSessionDialogState();
}

class _CreateSessionDialogState extends ConsumerState<_CreateSessionDialog> {
  final _titleCtrl = TextEditingController();
  String _backend = 'dsh';
  String _selectedModel = '';
  String _effort = 'default';
  String _selectedWorkspace = '';
  String? _customGroupId;

  bool _loadingCatalog = true;
  bool _submitting = false;
  String? _error;

  Map<String, List<_ModelOption>> _modelsByEngine = const {};
  Map<String, List<(String, String)>> _effortsByEngine = const {};
  Map<String, bool> _engineDetected = const {};
  List<_WorkspaceOption> _workspaceOptions = const [];

  static const _engines = [
    ('dsh', 'DSH'),
    ('codex', 'Codex'),
    ('acp:agy', 'Antigravity'),
  ];

  static const _defaultEfforts = [
    ('default', '默认'),
    ('low', '低'),
    ('medium', '中'),
    ('high', '高'),
  ];

  static const _fallbackModels = <String, List<_ModelOption>>{
    'dsh': [
      _ModelOption(id: 'deepseek-flash', label: 'DeepSeek Flash (默认)'),
      _ModelOption(id: 'deepseek-v4.1-flash', label: 'DeepSeek V4.1 Flash'),
      _ModelOption(id: 'deepseek-v4-pro', label: 'DeepSeek V4 Pro'),
      _ModelOption(id: 'glm-5.3', label: 'GLM-5.3'),
      _ModelOption(id: 'kimi-k3', label: 'Kimi K3'),
    ],
    'codex': [
      _ModelOption(id: 'gpt-6.3-astra', label: 'GPT-6.3-Astra'),
      _ModelOption(id: 'gpt-6.2-astra', label: 'GPT-6.2-Astra'),
      _ModelOption(id: 'gpt-6.2-sol', label: 'GPT-6.2-Sol'),
      _ModelOption(id: 'gpt-6.1-terra', label: 'GPT-6.1 Terra'),
    ],
    'acp:agy': [
      _ModelOption(id: 'Gemini Neon (High)', label: 'Gemini Neon (High)'),
      _ModelOption(id: 'Gemini Neon (Medium)', label: 'Gemini Neon (Medium)'),
      _ModelOption(id: 'Gemini Carbon (High)', label: 'Gemini Carbon (High)'),
      _ModelOption(id: 'Gemini Hydrogen (High)', label: 'Gemini Hydrogen (High)'),
    ],
  };

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  List<(String, String)> _parseEfforts(Object? raw) {
    if (raw is! List || raw.isEmpty) return _defaultEfforts;
    final out = <(String, String)>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is Map) {
        final id = item['id']?.toString().trim() ?? '';
        final label = item['label']?.toString().trim() ?? id;
        if (id.isNotEmpty && seen.add(id)) out.add((id, label));
      }
    }
    return out.isEmpty ? _defaultEfforts : out;
  }

  Future<void> _loadCatalog() async {
    setState(() => _loadingCatalog = true);
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) {
      if (mounted) setState(() => _loadingCatalog = false);
      return;
    }
    try {
      final raw = await client.getModelCatalog();
      final enginesMap = raw['engines'] as Map<String, Object?>? ?? const {};
      final modelsByEngine = <String, List<_ModelOption>>{};
      final effortsByEngine = <String, List<(String, String)>>{};
      final engineDetected = <String, bool>{};

      for (final entry in enginesMap.entries) {
        final val = entry.value;
        if (val is! Map) continue;
        engineDetected[entry.key] = val['detected'] == true;
        effortsByEngine[entry.key] = _parseEfforts(val['efforts']);
        final rawModels = val['models'] as List<Object?>? ?? const [];
        final parsed = <_ModelOption>[];
        for (final m in rawModels) {
          if (m is! Map) continue;
          final id = m['id']?.toString().trim() ?? '';
          if (id.isEmpty) continue;
          final label = m['label']?.toString().trim() ?? id;
          final detected = m['detected'] == true;
          final mEfforts = m['efforts'] is List ? _parseEfforts(m['efforts']) : null;
          parsed.add(_ModelOption(id: id, label: label, detected: detected, efforts: mEfforts));
        }
        modelsByEngine[entry.key] = parsed;
      }

      final rawWs = raw['workspaceSuggestions'] as List<Object?>? ?? const [];
      final wsList = <_WorkspaceOption>[];
      final seenWs = <String>{};
      for (final item in rawWs) {
        if (item is! Map) continue;
        final path = item['path']?.toString().trim() ?? '';
        if (path.isEmpty || !seenWs.add(path.toLowerCase())) continue;
        final name = item['name']?.toString().trim() ?? path;
        wsList.add(_WorkspaceOption(name: name, path: path));
      }

      if (!mounted) return;
      setState(() {
        _modelsByEngine = modelsByEngine;
        _effortsByEngine = effortsByEngine;
        _engineDetected = engineDetected;
        _workspaceOptions = wsList;
        _loadingCatalog = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  List<_ModelOption> get _currentModels {
    final detected = _modelsByEngine[_backend];
    if (detected != null && detected.isNotEmpty) return detected;
    return _fallbackModels[_backend] ?? const [];
  }

  List<(String, String)> get _currentEfforts {
    if (_selectedModel.isNotEmpty) {
      for (final m in _currentModels) {
        if (m.id == _selectedModel && m.efforts != null && m.efforts!.isNotEmpty) {
          return m.efforts!;
        }
      }
    }
    return _effortsByEngine[_backend] ?? _defaultEfforts;
  }

  List<_WorkspaceOption> _mergedWorkspaces(List<SixWorkspaceBucket> known) {
    final out = <_WorkspaceOption>[];
    final seen = <String>{};
    void add(String name, String path) {
      final p = path.trim();
      if (p.isEmpty || !seen.add(p.toLowerCase())) return;
      out.add(_WorkspaceOption(name: name.trim().isEmpty ? p : name.trim(), path: p));
    }

    if (_selectedWorkspace.isNotEmpty) {
      add(_basename(_selectedWorkspace), _selectedWorkspace);
    }
    for (final w in known) {
      if (w.path != null && w.path!.trim().isNotEmpty) {
        add(w.label, w.path!);
      }
    }
    for (final w in _workspaceOptions) {
      add(w.name, w.path);
    }
    return out;
  }

  String _basename(String path) {
    final cleaned = path.replaceAll(RegExp(r'[\\/]+$'), '');
    final idx = cleaned.lastIndexOf(RegExp(r'[\\/]'));
    return idx >= 0 && idx < cleaned.length - 1 ? cleaned.substring(idx + 1) : cleaned;
  }

  bool _isLocalLoopbackEndpoint(String endpointUrl) {
    final uri = Uri.tryParse(endpointUrl);
    final host = uri?.host.toLowerCase() ?? '';
    return host.isEmpty || host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  Future<void> _pickWorkspaceFolder() async {
    final endpoint = ref.read(sixProvider).endpointUrl;
    String? picked;
    if (isDesktop && _isLocalLoopbackEndpoint(endpoint)) {
      try {
        picked = await FilePicker.getDirectoryPath(
          dialogTitle: '选择工作区文件夹',
          initialDirectory: _selectedWorkspace.isEmpty ? null : _selectedWorkspace,
        );
      } catch (_) {
        picked = await _showHostFolderPickerDialog();
      }
    } else {
      picked = await _showHostFolderPickerDialog();
    }
    if (!mounted || picked == null || picked.trim().isEmpty) return;
    setState(() {
      _selectedWorkspace = picked!.trim();
    });
  }

  Future<String?> _showHostFolderPickerDialog() {
    return showDialog<String>(
      context: context,
      builder: (_) => _HostFolderPickerDialog(initialPath: _selectedWorkspace),
    );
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
        model: _selectedModel.isEmpty ? null : _selectedModel,
        effort: _effort == 'default' ? null : _effort,
        workspacePath: _selectedWorkspace.isEmpty ? null : _selectedWorkspace,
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

  Widget _fieldLabel(SixTokens t, String label, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted)),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    final groups = ref.watch(sixProvider.select((s) => s.customGroups));
    final knownWorkspaces = ref.watch(sixProvider.select((s) => s.workspaces));
    final models = _currentModels;
    final efforts = _currentEfforts;
    final workspaces = _mergedWorkspaces(knownWorkspaces);

    final validModel = _selectedModel.isEmpty || models.any((m) => m.id == _selectedModel) ? _selectedModel : '';
    final validEffort = efforts.any((e) => e.$1 == _effort) ? _effort : 'default';
    final validWorkspace =
        _selectedWorkspace.isEmpty || workspaces.any((w) => w.path == _selectedWorkspace) ? _selectedWorkspace : '';

    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('新建会话'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _fieldLabel(
                t,
                '引擎（仅新建时指定，列表层不暴露）',
                trailing: _engineDetected[_backend] == true
                    ? Text('已检测到本机配置', style: TextStyle(fontSize: 11, color: t.success))
                    : null,
              ),
              SegmentedButton<String>(
                segments: [
                  for (final (id, label) in _engines) ButtonSegment(value: id, label: Text(label)),
                ],
                selected: {_backend},
                onSelectionChanged: (set) {
                  setState(() {
                    _backend = set.first;
                    _selectedModel = '';
                    _effort = 'default';
                  });
                },
              ),
              const SizedBox(height: SixTokens.s16),
              _fieldLabel(t, '会话名称（可选）'),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(hintText: '留空自动生成，例如：星璃 / 霁岚 / 代码审校'),
              ),
              const SizedBox(height: SixTokens.s16),
              _fieldLabel(
                t,
                '模型',
                trailing: _loadingCatalog
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : InkWell(
                        onTap: _loadCatalog,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.refresh_rounded, size: 14, color: t.accent),
                              const SizedBox(width: 3),
                              Text('自动检测', style: TextStyle(fontSize: 11, color: t.accent)),
                            ],
                          ),
                        ),
                      ),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey('model-$_backend-${models.length}-$validModel'),
                initialValue: validModel,
                isExpanded: true,
                items: [
                  const DropdownMenuItem<String>(value: '', child: Text('默认（使用引擎默认模型）')),
                  for (final m in models)
                    DropdownMenuItem<String>(
                      value: m.id,
                      child: Row(
                        children: [
                          Expanded(child: Text(m.label, overflow: TextOverflow.ellipsis)),
                          if (m.detected)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: t.accentSoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text('已检测', style: TextStyle(fontSize: 10, color: t.accent)),
                            ),
                        ],
                      ),
                    ),
                ],
                onChanged: (v) {
                  setState(() {
                    _selectedModel = v ?? '';
                    final nextEfforts = _currentEfforts;
                    if (!nextEfforts.any((e) => e.$1 == _effort)) {
                      _effort = 'default';
                    }
                  });
                },
              ),
              const SizedBox(height: SixTokens.s16),
              _fieldLabel(t, '思考强度'),
              DropdownButtonFormField<String>(
                key: ValueKey('effort-$_backend-$validModel-$validEffort'),
                initialValue: validEffort,
                isExpanded: true,
                items: [
                  for (final (id, label) in efforts) DropdownMenuItem(value: id, child: Text(label)),
                ],
                onChanged: (v) => setState(() => _effort = v ?? 'default'),
              ),
              const SizedBox(height: SixTokens.s16),
              _fieldLabel(t, '工作区目录（留空归入“默认工作区”）'),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('ws-${workspaces.length}-$validWorkspace'),
                      initialValue: validWorkspace,
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String>(value: '', child: Text('默认工作区（不指定目录）')),
                        for (final w in workspaces)
                          DropdownMenuItem<String>(
                            value: w.path,
                            child: Text(
                              w.name == w.path ? w.path : '${w.name}  (${w.path})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _selectedWorkspace = v ?? ''),
                    ),
                  ),
                  const SizedBox(width: SixTokens.s8),
                  FilledButton.tonalIcon(
                    onPressed: _pickWorkspaceFolder,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('选择'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    ),
                  ),
                ],
              ),
              if (groups.isNotEmpty) ...[
                const SizedBox(height: SixTokens.s16),
                _fieldLabel(t, '自定义分组（可选）'),
                DropdownButtonFormField<String?>(
                  initialValue: _customGroupId,
                  isExpanded: true,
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

/// Host directory browser popup (used on Mobile remote thin clients and remote PC connections).
class _HostFolderPickerDialog extends ConsumerStatefulWidget {
  const _HostFolderPickerDialog({this.initialPath = ''});

  final String initialPath;

  @override
  ConsumerState<_HostFolderPickerDialog> createState() => _HostFolderPickerDialogState();
}

class _HostFolderPickerDialogState extends ConsumerState<_HostFolderPickerDialog> {
  String _currentPath = '';
  String? _parentPath;
  List<_WorkspaceOption> _dirs = const [];
  List<_WorkspaceOption> _quickRoots = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_browse(widget.initialPath));
  }

  Future<void> _browse(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final client = ref.read(sixProvider.notifier).client;
    if (client == null) {
      setState(() {
        _loading = false;
        _error = '尚未连接后端守护进程';
      });
      return;
    }
    try {
      final res = await client.listHostDirectories(path: path);
      final rawDirs = res['dirs'] as List<Object?>? ?? const [];
      final rawQuick = res['quickRoots'] as List<Object?>? ?? const [];
      if (!mounted) return;
      setState(() {
        _currentPath = res['path']?.toString() ?? '';
        _parentPath = res['parent']?.toString();
        _dirs = [
          for (final d in rawDirs)
            if (d is Map && d['path'] != null)
              _WorkspaceOption(name: d['name']?.toString() ?? d['path'].toString(), path: d['path'].toString()),
        ];
        _quickRoots = [
          for (final q in rawQuick)
            if (q is Map && q['path'] != null)
              _WorkspaceOption(name: q['name']?.toString() ?? q['path'].toString(), path: q['path'].toString()),
        ];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SixTokens.of(context);
    return AlertDialog(
      backgroundColor: t.surface,
      title: const Text('选择主机工作区文件夹'),
      content: SizedBox(
        width: 440,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_quickRoots.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final q in _quickRoots.take(6))
                      Padding(
                        padding: const EdgeInsets.only(right: 6, bottom: 8),
                        child: ActionChip(
                          label: Text(q.name, style: const TextStyle(fontSize: 12)),
                          onPressed: () => unawaited(_browse(q.path)),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                IconButton(
                  tooltip: '返回上级目录',
                  onPressed: _parentPath == null ? null : () => unawaited(_browse(_parentPath!)),
                  icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                ),
                Expanded(
                  child: Text(
                    _currentPath.isEmpty ? '电脑磁盘列表' : _currentPath,
                    style: TextStyle(fontSize: 12, color: t.textMuted, fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 12)))
                  : _dirs.isEmpty
                  ? Center(child: Text('当前目录没有子文件夹', style: TextStyle(color: t.textMuted, fontSize: 12)))
                  : ListView.builder(
                      itemCount: _dirs.length,
                      itemBuilder: (context, idx) {
                        final dir = _dirs[idx];
                        return ListTile(
                          dense: true,
                          leading: Icon(Icons.folder_rounded, color: t.accent, size: 20),
                          title: Text(dir.name, overflow: TextOverflow.ellipsis),
                          onTap: () => unawaited(_browse(dir.path)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: _currentPath.isEmpty ? null : () => Navigator.of(context).pop(_currentPath),
          child: const Text('选定当前目录'),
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
