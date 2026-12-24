import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/six_models.dart';

class SixApiException implements Exception {
  const SixApiException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  @override
  String toString() => 'SixApiException($status, $code): $message';
}

/// Pure Thin-Client HTTP + WebSocket client talking ONLY to Six-agents-go Daemon `/api/v1/*`.
/// Never calls vendor LLM APIs directly; always authenticates via Bearer device/owner token.
class SixApiClient {
  SixApiClient({required String baseUrl, required this.token, http.Client? httpClient})
    : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
      _http = httpClient ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _http;

  Map<String, String> _headers({bool jsonBody = false, bool auth = true}) => {
    if (auth && token.isNotEmpty) 'authorization': 'Bearer $token',
    if (jsonBody) 'content-type': 'application/json; charset=utf-8',
  };

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    Object? body,
    bool auth = true,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final encoded = body == null ? null : jsonEncode(body);
    final http.Response res;
    switch (method) {
      case 'GET':
        res = await _http.get(uri, headers: _headers(auth: auth));
      case 'POST':
        res = await _http.post(uri, headers: _headers(jsonBody: encoded != null, auth: auth), body: encoded);
      case 'PATCH':
        res = await _http.patch(uri, headers: _headers(jsonBody: encoded != null, auth: auth), body: encoded);
      case 'PUT':
        res = await _http.put(uri, headers: _headers(jsonBody: encoded != null, auth: auth), body: encoded);
      case 'DELETE':
        res = await _http.delete(uri, headers: _headers(auth: auth));
      default:
        throw ArgumentError('Unsupported HTTP method $method');
    }

    Map<String, Object?> parsed = const {};
    if (res.bodyBytes.isNotEmpty) {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, Object?>) parsed = decoded;
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      final err = parsed['error'] as Map<String, Object?>?;
      throw SixApiException(
        res.statusCode,
        (err?['code'] ?? 'http_${res.statusCode}').toString(),
        (err?['message'] ?? 'Request failed (${res.statusCode})').toString(),
      );
    }
    return parsed;
  }

  /// Opens authenticated real-time `/api/v1/events` WebSocket stream.
  Future<WebSocket> connectEvents({int afterSeq = 0}) {
    final httpUri = Uri.parse('$baseUrl/api/v1/events?afterSeq=$afterSeq');
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = httpUri.replace(scheme: wsScheme);
    return WebSocket.connect(wsUri.toString(), headers: {'authorization': 'Bearer $token'});
  }

  Future<Map<String, Object?>> bootstrap() => _request('GET', '/api/v1/bootstrap');

  Future<Map<String, Object?>> createPairingCode({String? endpoint}) =>
      _request('POST', '/api/v1/pair/create', body: {if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint});

  Future<Map<String, Object?>> claimPairingCode({
    required String code,
    required String deviceName,
    required String platform,
  }) => _request(
    'POST',
    '/api/v1/pair/claim',
    auth: false,
    body: {'code': code, 'deviceName': deviceName, 'platform': platform},
  );

  Future<SixSession> createSession({
    required String backend,
    String? title,
    String? hostId,
    String? model,
    String? effort,
    String? workspacePath,
    String? customGroupId,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/sessions',
      body: {
        'backend': backend,
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (hostId != null && hostId.isNotEmpty) 'hostId': hostId,
        if (model != null && model.isNotEmpty) 'model': model,
        if (effort != null && effort.isNotEmpty) 'effort': effort,
        if (workspacePath != null && workspacePath.trim().isNotEmpty) 'workspacePath': workspacePath.trim(),
        if (customGroupId != null && customGroupId.isNotEmpty) 'customGroupId': customGroupId,
      },
    );
    return SixSession.fromJson(data);
  }

  Future<SixSession> updateSession(
    String internalId, {
    String? title,
    String? customGroupId,
    bool clearCustomGroup = false,
    bool? archived,
  }) async {
    final data = await _request(
      'PATCH',
      '/api/v1/sessions/${Uri.encodeComponent(internalId)}',
      body: {
        'title': ?title,
        if (clearCustomGroup) 'customGroupId': null else 'customGroupId': ?customGroupId,
        'archived': ?archived,
      },
    );
    return SixSession.fromJson(data);
  }

  Future<void> deleteSession(String internalId) async {
    await _request('DELETE', '/api/v1/sessions/${Uri.encodeComponent(internalId)}');
  }

  Future<SixSession> retrySession(String internalId) async {
    final data = await _request('POST', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/retry');
    return SixSession.fromJson(data);
  }

  Future<({List<SixChatMessage> messages, List<SixQueuedMessage> queue})> getSessionMessages(String internalId) async {
    final data = await _request('GET', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/messages');
    final rawMsgs = data['messages'] as List<Object?>? ?? const [];
    final rawQueue = data['queue'] as List<Object?>? ?? const [];
    return (
      messages: [
        for (final m in rawMsgs)
          if (m is Map<String, Object?>) SixChatMessage.fromJson(m),
      ],
      queue: [
        for (final q in rawQueue)
          if (q is Map<String, Object?>) SixQueuedMessage.fromJson(q),
      ],
    );
  }

  Future<Map<String, Object?>> sendSessionMessage(String internalId, String text) =>
      _request('POST', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/messages', body: {'text': text});

  Future<void> markRead(String internalId, {bool isGroup = false}) async {
    final kind = isGroup ? 'groups' : 'sessions';
    await _request('POST', '/api/v1/$kind/${Uri.encodeComponent(internalId)}/read', body: const {});
  }

  Future<void> injectQueue(String internalId, String msgId, {bool isGroup = false}) async {
    final kind = isGroup ? 'groups' : 'sessions';
    await _request(
      'POST',
      '/api/v1/$kind/${Uri.encodeComponent(internalId)}/queue/${Uri.encodeComponent(msgId)}/inject',
    );
  }

  Future<void> withdrawQueue(String internalId, String msgId, {bool isGroup = false}) async {
    final kind = isGroup ? 'groups' : 'sessions';
    await _request(
      'POST',
      '/api/v1/$kind/${Uri.encodeComponent(internalId)}/queue/${Uri.encodeComponent(msgId)}/withdraw',
    );
  }

  Future<Map<String, Object?>?> getContextInsight(String internalId) async {
    final uri = Uri.parse('$baseUrl/api/v1/sessions/${Uri.encodeComponent(internalId)}/context-insight');
    final res = await _http.get(uri, headers: _headers());
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    return decoded is Map<String, Object?> ? decoded : null;
  }

  Future<List<Map<String, Object?>>> listCommands(String internalId) async {
    final data = await _request('GET', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/commands');
    final raw = data['commands'] as List<Object?>? ?? const [];
    return [
      for (final c in raw)
        if (c is Map<String, Object?>) c,
    ];
  }

  Future<List<Map<String, Object?>>> getProgress(String internalId) async {
    final data = await _request('GET', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/progress');
    final raw = data['progress'] as List<Object?>? ?? const [];
    return [
      for (final item in raw)
        if (item is Map<String, Object?>) item,
    ];
  }

  Future<List<Map<String, Object?>>> getChanges(String internalId) async {
    final data = await _request('GET', '/api/v1/sessions/${Uri.encodeComponent(internalId)}/changes');
    final raw = data['changes'] as List<Object?>? ?? const [];
    return [
      for (final item in raw)
        if (item is Map<String, Object?>) item,
    ];
  }

  // ── Groups (Hot-plug) ───────────────────────────────────────────────────────

  Future<SixGroup> createGroup(String name) async {
    final data = await _request('POST', '/api/v1/groups', body: {'name': name.trim()});
    return SixGroup.fromJson(data);
  }

  Future<SixGroup> updateGroup(String groupId, {String? name, String? hostMemberInternalId}) async {
    final data = await _request(
      'PATCH',
      '/api/v1/groups/${Uri.encodeComponent(groupId)}',
      body: {
        if (name != null) 'name': name.trim(),
        'hostMemberInternalId': ?hostMemberInternalId,
      },
    );
    return SixGroup.fromJson(data);
  }

  Future<void> dissolveGroup(String groupId) async {
    await _request('DELETE', '/api/v1/groups/${Uri.encodeComponent(groupId)}');
  }

  Future<SixGroup> addGroupMember(String groupId, String memberInternalId, {String? nickname}) async {
    final data = await _request(
      'POST',
      '/api/v1/groups/${Uri.encodeComponent(groupId)}/members',
      body: {'internalId': memberInternalId, 'nickname': ?nickname},
    );
    return SixGroup.fromJson(data);
  }

  Future<SixGroup> removeGroupMember(String groupId, String memberInternalId) async {
    final data = await _request(
      'DELETE',
      '/api/v1/groups/${Uri.encodeComponent(groupId)}/members/${Uri.encodeComponent(memberInternalId)}',
    );
    return SixGroup.fromJson(data);
  }

  Future<SixGroup> setGroupMemberNickname(String groupId, String memberInternalId, String nickname) async {
    final data = await _request(
      'PATCH',
      '/api/v1/groups/${Uri.encodeComponent(groupId)}/members/${Uri.encodeComponent(memberInternalId)}',
      body: {'nickname': nickname},
    );
    return SixGroup.fromJson(data);
  }

  Future<({List<SixChatMessage> messages, List<SixQueuedMessage> queue})> getGroupMessages(String groupId) async {
    final data = await _request('GET', '/api/v1/groups/${Uri.encodeComponent(groupId)}/messages');
    final rawMsgs = data['messages'] as List<Object?>? ?? const [];
    final rawQueue = data['queue'] as List<Object?>? ?? const [];
    return (
      messages: [
        for (final m in rawMsgs)
          if (m is Map<String, Object?>) SixChatMessage.fromJson(m),
      ],
      queue: [
        for (final q in rawQueue)
          if (q is Map<String, Object?>) SixQueuedMessage.fromJson(q),
      ],
    );
  }

  Future<void> sendGroupMessage(String groupId, String text) async {
    await _request('POST', '/api/v1/groups/${Uri.encodeComponent(groupId)}/messages', body: {'text': text});
  }

  Future<void> clearGroupHistory(String groupId) async {
    await _request('POST', '/api/v1/groups/${Uri.encodeComponent(groupId)}/clear-history');
  }

  Future<List<SixChatMessage>> searchGroupMessages(String groupId, String query) async {
    final data = await _request(
      'GET',
      '/api/v1/groups/${Uri.encodeComponent(groupId)}/search?q=${Uri.encodeQueryComponent(query)}',
    );
    final raw = data['hits'] as List<Object?>? ?? const [];
    return [
      for (final h in raw)
        if (h is Map<String, Object?>) SixChatMessage.fromJson(h),
    ];
  }

  // ── Custom Groups, Devices, Drivers, Plugins/MCP, Memos ────────────────────

  Future<SixCustomGroup> createCustomGroup(String name) async {
    final data = await _request('POST', '/api/v1/custom-groups', body: {'name': name.trim()});
    return SixCustomGroup.fromJson(data);
  }

  Future<void> deleteCustomGroup(String id) async {
    await _request('DELETE', '/api/v1/custom-groups/${Uri.encodeComponent(id)}');
  }

  Future<void> renameDevice(String deviceId, String displayName) async {
    await _request(
      'PATCH',
      '/api/v1/devices/${Uri.encodeComponent(deviceId)}',
      body: {'displayName': displayName.trim()},
    );
  }

  Future<void> revokeDevice(String deviceId) async {
    await _request('POST', '/api/v1/devices/${Uri.encodeComponent(deviceId)}/revoke');
  }

  Future<List<SixDriverHealth>> listDrivers() async {
    final data = await _request('GET', '/api/v1/drivers');
    final raw = data['drivers'] as List<Object?>? ?? const [];
    return [
      for (final d in raw)
        if (d is Map<String, Object?>) SixDriverHealth.fromJson(d),
    ];
  }

  Future<void> restartDriver(String driverId) async {
    await _request('POST', '/api/v1/drivers/${Uri.encodeComponent(driverId)}/restart');
  }

  Future<List<SixPluginItem>> listPlugins() async {
    final data = await _request('GET', '/api/v1/plugins');
    final raw = data['plugins'] as List<Object?>? ?? const [];
    return [
      for (final p in raw)
        if (p is Map<String, Object?>) SixPluginItem.fromJson(p),
    ];
  }

  Future<SixPluginItem> togglePlugin(String pluginId, bool enabled) async {
    final data = await _request(
      'PATCH',
      '/api/v1/plugins/${Uri.encodeComponent(pluginId)}',
      body: {'enabled': enabled},
    );
    return SixPluginItem.fromJson(data);
  }

  Future<List<SixMcpServer>> listMcpServers() async {
    final data = await _request('GET', '/api/v1/mcp');
    final raw = data['mcpServers'] as List<Object?>? ?? const [];
    return [
      for (final s in raw)
        if (s is Map<String, Object?>) SixMcpServer.fromJson(s),
    ];
  }

  Future<List<SixMcpServer>> putMcpServers(List<SixMcpServer> servers) async {
    final data = await _request(
      'PUT',
      '/api/v1/mcp',
      body: {'mcpServers': [for (final s in servers) s.toJson()]},
    );
    final raw = data['mcpServers'] as List<Object?>? ?? const [];
    return [
      for (final s in raw)
        if (s is Map<String, Object?>) SixMcpServer.fromJson(s),
    ];
  }

  Future<List<SixMemoSummary>> listMemos({String query = '', String? category}) async {
    final params = <String, String>{
      if (query.isNotEmpty) 'q': query,
      if (category != null && category.isNotEmpty && category != '全部笔记') 'category': category,
    };
    final qs = params.isEmpty ? '' : '?${Uri(queryParameters: params).query}';
    final data = await _request('GET', '/api/v1/memos$qs');
    final raw = data['memos'] as List<Object?>? ?? const [];
    return [
      for (final m in raw)
        if (m is Map<String, Object?>) SixMemoSummary.fromJson(m),
    ];
  }

  Future<SixMemoDetail> readMemo(String memoId) async {
    final data = await _request('GET', '/api/v1/memos/${Uri.encodeComponent(memoId)}');
    return SixMemoDetail.fromJson(data);
  }

  Future<SixMemoDetail> createMemo({
    required String title,
    String category = '未分类',
    String content = '',
    List<SixMemoBlock>? blocks,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/memos',
      body: {
        'title': title,
        'category': category,
        if (blocks != null) 'blocks': [for (final b in blocks) b.toJson()] else 'content': content,
      },
    );
    return SixMemoDetail.fromJson(data);
  }

  Future<SixMemoDetail> updateMemo(
    String memoId, {
    String? title,
    String? category,
    List<SixMemoBlock>? blocks,
    int? expectedRevision,
  }) async {
    final data = await _request(
      'PATCH',
      '/api/v1/memos/${Uri.encodeComponent(memoId)}',
      body: {
        'title': ?title,
        'category': ?category,
        if (blocks != null) 'blocks': [for (final b in blocks) b.toJson()],
        'expectedRevision': ?expectedRevision,
      },
    );
    return SixMemoDetail.fromJson(data);
  }

  Future<void> deleteMemo(String memoId) async {
    await _request('DELETE', '/api/v1/memos/${Uri.encodeComponent(memoId)}');
  }

  Future<Map<String, Object?>> getModelCatalog() => _request('GET', '/api/v1/catalog/models');

  Future<Map<String, Object?>> listHostDirectories({String path = ''}) {
    final qs = path.trim().isEmpty ? '' : '?${Uri(queryParameters: {'path': path.trim()}).query}';
    return _request('GET', '/api/v1/fs/dirs$qs');
  }

  void dispose() => _http.close();
}
