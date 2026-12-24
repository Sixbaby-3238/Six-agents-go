import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../desktop/platform.dart';
import '../../secrets/secure_storage.dart';
import '../client/six_api_client.dart';
import '../models/six_models.dart';

enum SixConnectionStatus { unconfigured, connecting, connected, offline }

@immutable
class SixAppState {
  const SixAppState({
    this.endpointUrl = '',
    this.status = SixConnectionStatus.unconfigured,
    this.error,
    this.seq = 0,
    this.sessions = const [],
    this.groups = const [],
    this.customGroups = const [],
    this.workspaces = const [],
    this.readStates = const {},
    this.totalBadge = 0,
    this.devices = const [],
    this.drivers = const [],
    this.memos = const [],
    this.quota,
    this.selectedConversationId,
    this.selectedIsGroup = false,
  });

  final String endpointUrl;
  final SixConnectionStatus status;
  final String? error;
  final int seq;
  final List<SixSession> sessions;
  final List<SixGroup> groups;
  final List<SixCustomGroup> customGroups;
  final List<SixWorkspaceBucket> workspaces;
  final Map<String, SixReadState> readStates;
  final int totalBadge;
  final List<SixDevice> devices;
  final List<SixDriverHealth> drivers;
  final List<SixMemoSummary> memos;
  final Map<String, Object?>? quota;
  final String? selectedConversationId;
  final bool selectedIsGroup;

  SixReadState readStateOf(String internalId) => readStates[internalId] ?? const SixReadState();

  SixSession? sessionById(String id) {
    for (final s in sessions) {
      if (s.internalId == id) return s;
    }
    return null;
  }

  SixGroup? groupById(String id) {
    for (final g in groups) {
      if (g.internalId == id) return g;
    }
    return null;
  }

  SixAppState copyWith({
    String? endpointUrl,
    SixConnectionStatus? status,
    String? error,
    bool clearError = false,
    int? seq,
    List<SixSession>? sessions,
    List<SixGroup>? groups,
    List<SixCustomGroup>? customGroups,
    List<SixWorkspaceBucket>? workspaces,
    Map<String, SixReadState>? readStates,
    int? totalBadge,
    List<SixDevice>? devices,
    List<SixDriverHealth>? drivers,
    List<SixMemoSummary>? memos,
    Map<String, Object?>? quota,
    String? selectedConversationId,
    bool clearSelection = false,
    bool? selectedIsGroup,
  }) => SixAppState(
    endpointUrl: endpointUrl ?? this.endpointUrl,
    status: status ?? this.status,
    error: clearError ? null : (error ?? this.error),
    seq: seq ?? this.seq,
    sessions: sessions ?? this.sessions,
    groups: groups ?? this.groups,
    customGroups: customGroups ?? this.customGroups,
    workspaces: workspaces ?? this.workspaces,
    readStates: readStates ?? this.readStates,
    totalBadge: totalBadge ?? this.totalBadge,
    devices: devices ?? this.devices,
    drivers: drivers ?? this.drivers,
    memos: memos ?? this.memos,
    quota: quota ?? this.quota,
    selectedConversationId: clearSelection ? null : (selectedConversationId ?? this.selectedConversationId),
    selectedIsGroup: clearSelection ? false : (selectedIsGroup ?? this.selectedIsGroup),
  );
}

class SixController extends Notifier<SixAppState> {
  static const _endpointKey = 'six.daemon.endpoint';
  static const _tokenKey = 'six.daemon.token';
  static const _secure = AppSecureStorage();

  SixApiClient? _client;
  WebSocket? _ws;
  Timer? _reconnectTimer;
  bool _disposed = false;

  SixApiClient? get client => _client;

  @override
  SixAppState build() {
    ref.onDispose(() {
      _disposed = true;
      _reconnectTimer?.cancel();
      unawaited(_ws?.close());
      _client?.dispose();
    });
    unawaited(_init());
    return const SixAppState();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    var endpoint = prefs.getString(_endpointKey) ?? '';
    var token = await _secure.read(key: _tokenKey) ?? '';

    // Desktop convenience: auto-discover local Six-agents-go Daemon if not explicitly configured.
    if (isDesktop && (endpoint.isEmpty || token.isEmpty)) {
      final discovered = await _discoverLocalDaemon();
      if (discovered != null) {
        endpoint = discovered.$1;
        token = discovered.$2;
      }
    }

    if (_disposed) return;
    if (endpoint.isEmpty || token.isEmpty) {
      state = state.copyWith(status: SixConnectionStatus.unconfigured);
      return;
    }
    await connect(endpointUrl: endpoint, token: token, persist: false);
  }

  Future<(String, String)?> _discoverLocalDaemon() async {
    try {
      final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
      if (home.isEmpty) return null;
      final root = Directory('$home${Platform.pathSeparator}.six-agents-go');
      final daemonFile = File('${root.path}${Platform.pathSeparator}daemon.json');
      final tokenFile = File('${root.path}${Platform.pathSeparator}security${Platform.pathSeparator}owner-token.json');
      if (!daemonFile.existsSync() || !tokenFile.existsSync()) return null;
      final dJson = jsonDecode(await daemonFile.readAsString()) as Map<String, Object?>;
      final tJson = jsonDecode(await tokenFile.readAsString()) as Map<String, Object?>;
      final url = dJson['url']?.toString() ?? '';
      final tok = tJson['token']?.toString() ?? '';
      if (url.isNotEmpty && tok.isNotEmpty) return (url, tok);
    } catch (_) {}
    return null;
  }

  Future<void> connect({required String endpointUrl, required String token, bool persist = true}) async {
    final cleanUrl = endpointUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanToken = token.trim();
    if (cleanUrl.isEmpty || cleanToken.isEmpty) return;

    _reconnectTimer?.cancel();
    await _ws?.close();
    _ws = null;
    _client?.dispose();
    _client = SixApiClient(baseUrl: cleanUrl, token: cleanToken);

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_endpointKey, cleanUrl);
      await _secure.write(key: _tokenKey, value: cleanToken);
    }

    state = state.copyWith(endpointUrl: cleanUrl, status: SixConnectionStatus.connecting, clearError: true);
    await refresh();
    _openEventSocket();
  }

  Future<void> claimQrPairing({
    required String endpointUrl,
    required String pairingCode,
    String deviceName = 'Android-12',
  }) async {
    final cleanUrl = endpointUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final temp = SixApiClient(baseUrl: cleanUrl, token: '');
    try {
      final claimed = await temp.claimPairingCode(
        code: pairingCode.trim(),
        deviceName: deviceName,
        platform: Platform.operatingSystem,
      );
      final token = claimed['token']?.toString() ?? '';
      if (token.isEmpty) throw const SixApiException(500, 'invalid_response', 'Daemon returned empty device token');
      await connect(endpointUrl: cleanUrl, token: token, persist: true);
    } finally {
      temp.dispose();
    }
  }

  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    await _ws?.close();
    _ws = null;
    _client?.dispose();
    _client = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_endpointKey);
    await _secure.delete(key: _tokenKey);
    state = const SixAppState(status: SixConnectionStatus.unconfigured);
  }

  Future<void> refresh() async {
    final client = _client;
    if (client == null) return;
    try {
      final boot = await client.bootstrap();
      final memos = await client.listMemos().catchError((_) => state.memos);
      if (_disposed) return;

      final rawSessions = boot['sessions'] as List<Object?>? ?? const [];
      final rawGroups = boot['groups'] as List<Object?>? ?? const [];
      final rawCustomGroups = boot['customGroups'] as List<Object?>? ?? const [];
      final rawWorkspaces = boot['workspaces'] as List<Object?>? ?? const [];
      final rawDevices = boot['devices'] as List<Object?>? ?? const [];
      final rawDrivers = boot['drivers'] as List<Object?>? ?? const [];
      final rawReadStates = boot['readStates'] as Map<String, Object?>? ?? const {};

      state = state.copyWith(
        status: SixConnectionStatus.connected,
        clearError: true,
        seq: (boot['seq'] as num?)?.toInt() ?? state.seq,
        sessions: [
          for (final s in rawSessions)
            if (s is Map<String, Object?>) SixSession.fromJson(s),
        ],
        groups: [
          for (final g in rawGroups)
            if (g is Map<String, Object?>) SixGroup.fromJson(g),
        ],
        customGroups: [
          for (final cg in rawCustomGroups)
            if (cg is Map<String, Object?>) SixCustomGroup.fromJson(cg),
        ],
        workspaces: [
          for (final w in rawWorkspaces)
            if (w is Map<String, Object?>) SixWorkspaceBucket.fromJson(w),
        ],
        devices: [
          for (final d in rawDevices)
            if (d is Map<String, Object?>) SixDevice.fromJson(d),
        ],
        drivers: [
          for (final dr in rawDrivers)
            if (dr is Map<String, Object?>) SixDriverHealth.fromJson(dr),
        ],
        readStates: {
          for (final e in rawReadStates.entries)
            if (e.value is Map<String, Object?>) e.key: SixReadState.fromJson(e.value! as Map<String, Object?>),
        },
        totalBadge: (boot['totalBadge'] as num?)?.toInt() ?? 0,
        quota: boot['quota'] as Map<String, Object?>?,
        memos: memos,
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(status: SixConnectionStatus.offline, error: e.toString());
    }
  }

  void _openEventSocket() {
    final client = _client;
    if (client == null || _disposed) return;
    unawaited(() async {
      try {
        final ws = await client.connectEvents(afterSeq: state.seq);
        if (_disposed) {
          await ws.close();
          return;
        }
        _ws = ws;
        ws.listen(
          (raw) {
            if (_disposed) return;
            try {
              final msg = jsonDecode(raw.toString()) as Map<String, Object?>;
              final nextSeq = (msg['seq'] as num?)?.toInt();
              if (nextSeq != null && nextSeq > state.seq) {
                state = state.copyWith(seq: nextSeq);
              }
              final type = msg['type']?.toString() ?? '';
              if (type != 'connected' && type != 'pong') {
                unawaited(refresh());
              }
            } catch (_) {}
          },
          onDone: _scheduleReconnect,
          onError: (_) => _scheduleReconnect(),
          cancelOnError: true,
        );
      } catch (_) {
        _scheduleReconnect();
      }
    }());
  }

  void _scheduleReconnect() {
    if (_disposed || _client == null) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (_disposed || _client == null) return;
      _openEventSocket();
    });
  }

  void selectConversation(String? internalId, {bool isGroup = false}) {
    if (internalId == null) {
      state = state.copyWith(clearSelection: true);
      return;
    }
    state = state.copyWith(selectedConversationId: internalId, selectedIsGroup: isGroup);
    if (_client != null) {
      unawaited(_client!.markRead(internalId, isGroup: isGroup).then((_) => refresh()).catchError((_) {}));
    }
  }

  Future<SixSession> createSession({
    required String backend,
    String? title,
    String? model,
    String? effort,
    String? workspacePath,
    String? customGroupId,
  }) async {
    final c = _requireClient();
    final created = await c.createSession(
      backend: backend,
      title: title,
      model: model,
      effort: effort,
      workspacePath: workspacePath,
      customGroupId: customGroupId,
    );
    await refresh();
    selectConversation(created.internalId, isGroup: false);
    return created;
  }

  Future<SixGroup> createGroup(String name) async {
    final c = _requireClient();
    final created = await c.createGroup(name);
    await refresh();
    selectConversation(created.internalId, isGroup: true);
    return created;
  }

  SixApiClient _requireClient() {
    final c = _client;
    if (c == null) throw const SixApiException(0, 'not_connected', '请先连接 Six-agents-go 后端守护进程');
    return c;
  }
}

final sixProvider = NotifierProvider<SixController, SixAppState>(SixController.new);
