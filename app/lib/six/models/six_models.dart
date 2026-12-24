import 'package:flutter/foundation.dart';

/// Backend-authoritative session object (`S-xxxx`).
/// Notice: surface lists NEVER expose or group by `backend` driver!
@immutable
class SixSession {
  const SixSession({
    required this.internalId,
    required this.title,
    required this.hostId,
    required this.backend,
    required this.nativeHandle,
    this.model,
    this.effort,
    this.workspacePath,
    this.workspaceLabel = '默认工作区',
    this.customGroupId,
    this.connectionState = 'online',
    this.failureCode,
    this.failureReason,
    this.archived = false,
    this.lastPreview = '',
    this.updatedAt = 0,
  });

  final String internalId;
  final String title;
  final String hostId;
  final String backend;
  final String nativeHandle;
  final String? model;
  final String? effort;
  final String? workspacePath;
  final String workspaceLabel;
  final String? customGroupId;
  final String connectionState; // online | busy_elsewhere | offline | missing
  final String? failureCode;
  final String? failureReason;
  final bool archived;
  final String lastPreview;
  final int updatedAt;

  bool get isHealthy => connectionState == 'online';

  String get connectionStateLabel => switch (connectionState) {
    'online' => '在线',
    'busy_elsewhere' => '其他端占用',
    'missing' => '原会话不存在',
    _ => '离线',
  };

  factory SixSession.fromJson(Map<String, Object?> json) => SixSession(
    internalId: (json['internalId'] ?? '').toString(),
    title: (json['title'] ?? '未命名会话').toString(),
    hostId: (json['hostId'] ?? 'local').toString(),
    backend: (json['backend'] ?? 'dsh').toString(),
    nativeHandle: (json['nativeHandle'] ?? '').toString(),
    model: json['model']?.toString(),
    effort: json['effort']?.toString(),
    workspacePath: json['workspacePath']?.toString(),
    workspaceLabel: (json['workspaceLabel'] ?? '默认工作区').toString(),
    customGroupId: json['customGroupId']?.toString(),
    connectionState: (json['connectionState'] ?? 'online').toString(),
    failureCode: json['failureCode']?.toString(),
    failureReason: json['failureReason']?.toString(),
    archived: json['archived'] == true,
    lastPreview: (json['lastPreview'] ?? '').toString(),
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class SixGroupMember {
  const SixGroupMember({required this.internalId, this.nickname, this.joinedAt = 0});

  final String internalId;
  final String? nickname;
  final int joinedAt;

  factory SixGroupMember.fromJson(Map<String, Object?> json) => SixGroupMember(
    internalId: (json['internalId'] ?? '').toString(),
    nickname: json['nickname']?.toString(),
    joinedAt: (json['joinedAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class SixGroup {
  const SixGroup({
    required this.internalId,
    required this.name,
    this.hostMemberInternalId,
    this.members = const [],
    this.lastPreview = '',
    this.updatedAt = 0,
  });

  final String internalId;
  final String name;
  final String? hostMemberInternalId;
  final List<SixGroupMember> members;
  final String lastPreview;
  final int updatedAt;

  factory SixGroup.fromJson(Map<String, Object?> json) {
    final rawMembers = json['members'] as List<Object?>? ?? const [];
    return SixGroup(
      internalId: (json['internalId'] ?? '').toString(),
      name: (json['name'] ?? '未命名群组').toString(),
      hostMemberInternalId: json['hostMemberInternalId']?.toString(),
      members: [
        for (final item in rawMembers)
          if (item is Map<String, Object?>) SixGroupMember.fromJson(item),
      ],
      lastPreview: (json['lastPreview'] ?? '').toString(),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class SixCustomGroup {
  const SixCustomGroup({required this.id, required this.name});

  final String id;
  final String name;

  factory SixCustomGroup.fromJson(Map<String, Object?> json) =>
      SixCustomGroup(id: (json['id'] ?? '').toString(), name: (json['name'] ?? '').toString());
}

@immutable
class SixWorkspaceBucket {
  const SixWorkspaceBucket({required this.label, this.path, this.sessionIds = const []});

  final String label;
  final String? path;
  final List<String> sessionIds;

  factory SixWorkspaceBucket.fromJson(Map<String, Object?> json) {
    final rawIds = json['sessionIds'] as List<Object?>? ?? const [];
    return SixWorkspaceBucket(
      label: (json['label'] ?? '默认工作区').toString(),
      path: json['path']?.toString(),
      sessionIds: [for (final s in rawIds) s.toString()],
    );
  }
}

@immutable
class SixReadState {
  const SixReadState({
    this.unreadCount = 0,
    this.pendingApprovalCount = 0,
    this.badgeCount = 0,
    this.lastReadSeq = 0,
  });

  final int unreadCount;
  final int pendingApprovalCount;
  final int badgeCount;
  final int lastReadSeq;

  factory SixReadState.fromJson(Map<String, Object?> json) => SixReadState(
    unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
    pendingApprovalCount: (json['pendingApprovalCount'] as num?)?.toInt() ?? 0,
    badgeCount: (json['badgeCount'] as num?)?.toInt() ?? 0,
    lastReadSeq: (json['lastReadSeq'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class SixQueuedMessage {
  const SixQueuedMessage({
    required this.msgId,
    required this.text,
    this.state = 'queued',
    this.priority = false,
    this.createdAt = 0,
  });

  final String msgId;
  final String text;
  final String state;
  final bool priority;
  final int createdAt;

  factory SixQueuedMessage.fromJson(Map<String, Object?> json) => SixQueuedMessage(
    msgId: (json['msgId'] ?? '').toString(),
    text: (json['text'] ?? '').toString(),
    state: (json['state'] ?? 'queued').toString(),
    priority: json['priority'] == true,
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class SixChatMessage {
  const SixChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    this.timestamp = 0,
    this.isUser = false,
  });

  final String id;
  final String sender;
  final String text;
  final int timestamp;
  final bool isUser;

  factory SixChatMessage.fromJson(Map<String, Object?> json) {
    final sender = (json['sender'] ?? json['role'] ?? 'assistant').toString();
    return SixChatMessage(
      id: (json['id'] ?? '${json['timestamp'] ?? 0}').toString(),
      sender: sender,
      text: (json['text'] ?? json['content'] ?? '').toString(),
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      isUser: sender == 'user' || sender == 'you',
    );
  }
}

@immutable
class SixDevice {
  const SixDevice({
    required this.deviceId,
    required this.name,
    required this.displayName,
    required this.platform,
    this.online = true,
    this.revokedAt,
  });

  final String deviceId;
  final String name;
  final String displayName;
  final String platform;
  final bool online;
  final int? revokedAt;

  factory SixDevice.fromJson(Map<String, Object?> json) => SixDevice(
    deviceId: (json['deviceId'] ?? '').toString(),
    name: (json['name'] ?? '设备').toString(),
    displayName: (json['displayName'] ?? json['name'] ?? '设备').toString(),
    platform: (json['platform'] ?? 'unknown').toString(),
    online: json['online'] != false && json['revokedAt'] == null,
    revokedAt: (json['revokedAt'] as num?)?.toInt(),
  );
}

@immutable
class SixDriverHealth {
  const SixDriverHealth({
    required this.id,
    required this.label,
    required this.state,
    this.pid,
    this.restartCount = 0,
    this.error,
  });

  final String id;
  final String label;
  final String state; // running | starting | degraded | auth_failed | offline
  final int? pid;
  final int restartCount;
  final String? error;

  factory SixDriverHealth.fromJson(Map<String, Object?> json) => SixDriverHealth(
    id: (json['id'] ?? '').toString(),
    label: (json['label'] ?? json['id'] ?? '').toString(),
    state: (json['state'] ?? 'offline').toString(),
    pid: (json['pid'] as num?)?.toInt(),
    restartCount: (json['restartCount'] as num?)?.toInt() ?? 0,
    error: json['error']?.toString(),
  );
}

@immutable
class SixMemoBlock {
  const SixMemoBlock({
    required this.id,
    required this.type,
    this.text = '',
    this.checked = false,
    this.assetName,
    this.caption,
    this.transcript,
    this.bold = false,
    this.italic = false,
    this.fontSize,
    this.colorHex,
  });

  final String id;
  final String type; // text | todo | image | drawing | file | audio
  final String text;
  final bool checked;
  final String? assetName;
  final String? caption;
  final String? transcript;
  final bool bold;
  final bool italic;
  final double? fontSize;
  final String? colorHex;

  SixMemoBlock copyWith({
    String? text,
    bool? checked,
    bool? bold,
    bool? italic,
    double? fontSize,
    String? colorHex,
  }) => SixMemoBlock(
    id: id,
    type: type,
    text: text ?? this.text,
    checked: checked ?? this.checked,
    assetName: assetName,
    caption: caption,
    transcript: transcript,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    fontSize: fontSize ?? this.fontSize,
    colorHex: colorHex ?? this.colorHex,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'text': text,
    if (type == 'todo') 'checked': checked,
    if (assetName != null) 'assetName': assetName,
    if (caption != null) 'caption': caption,
    if (transcript != null) 'transcript': transcript,
    'format': {
      'bold': bold,
      'italic': italic,
      if (fontSize != null) 'size': fontSize,
      if (colorHex != null) 'color': colorHex,
    },
  };

  factory SixMemoBlock.fromJson(Map<String, Object?> json) {
    final fmt = json['format'] as Map<String, Object?>? ?? const {};
    return SixMemoBlock(
      id: (json['id'] ?? '').toString(),
      type: (json['type'] ?? 'text').toString(),
      text: (json['text'] ?? '').toString(),
      checked: json['checked'] == true,
      assetName: json['assetName']?.toString(),
      caption: json['caption']?.toString(),
      transcript: json['transcript']?.toString(),
      bold: fmt['bold'] == true,
      italic: fmt['italic'] == true,
      fontSize: (fmt['size'] as num?)?.toDouble(),
      colorHex: fmt['color']?.toString(),
    );
  }
}

@immutable
class SixMemoSummary {
  const SixMemoSummary({
    required this.id,
    required this.title,
    required this.category,
    this.snippet = '',
    this.revision = 1,
    this.todoTotal = 0,
    this.todoDone = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String title;
  final String category;
  final String snippet;
  final int revision;
  final int todoTotal;
  final int todoDone;
  final int updatedAt;

  factory SixMemoSummary.fromJson(Map<String, Object?> json) => SixMemoSummary(
    id: (json['id'] ?? '').toString(),
    title: (json['title'] ?? '未命名笔记').toString(),
    category: (json['category'] ?? '未分类').toString(),
    snippet: (json['snippet'] ?? '').toString(),
    revision: (json['revision'] as num?)?.toInt() ?? 1,
    todoTotal: (json['todoTotal'] as num?)?.toInt() ?? 0,
    todoDone: (json['todoDone'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class SixMemoDetail {
  const SixMemoDetail({
    required this.id,
    required this.title,
    required this.category,
    required this.revision,
    required this.blocks,
    this.markdown = '',
    this.updatedAt = 0,
  });

  final String id;
  final String title;
  final String category;
  final int revision;
  final List<SixMemoBlock> blocks;
  final String markdown;
  final int updatedAt;

  factory SixMemoDetail.fromJson(Map<String, Object?> json) {
    final rawBlocks = json['blocks'] as List<Object?>? ?? const [];
    return SixMemoDetail(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '未命名笔记').toString(),
      category: (json['category'] ?? '未分类').toString(),
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      blocks: [
        for (final b in rawBlocks)
          if (b is Map<String, Object?>) SixMemoBlock.fromJson(b),
      ],
      markdown: (json['markdown'] ?? '').toString(),
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class SixPluginItem {
  const SixPluginItem({
    required this.id,
    required this.name,
    this.version,
    this.enabled = true,
    this.description = '',
    this.restartRequired = false,
  });

  final String id;
  final String name;
  final String? version;
  final bool enabled;
  final String description;
  final bool restartRequired;

  factory SixPluginItem.fromJson(Map<String, Object?> json) => SixPluginItem(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? json['id'] ?? '').toString(),
    version: json['version']?.toString(),
    enabled: json['enabled'] != false,
    description: (json['description'] ?? '').toString(),
    restartRequired: json['restartRequired'] == true,
  );
}

@immutable
class SixMcpServer {
  const SixMcpServer({
    required this.id,
    required this.name,
    this.transport = 'stdio',
    this.command,
    this.args = const [],
    this.url,
    this.enabled = true,
    this.env = const {},
  });

  final String id;
  final String name;
  final String transport;
  final String? command;
  final List<String> args;
  final String? url;
  final bool enabled;
  final Map<String, String> env;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'transport': transport,
    if (command != null) 'command': command,
    'args': args,
    if (url != null) 'url': url,
    'enabled': enabled,
    'env': env,
  };

  factory SixMcpServer.fromJson(Map<String, Object?> json) {
    final rawEnv = json['env'] as Map<String, Object?>? ?? const {};
    final rawArgs = json['args'] as List<Object?>? ?? const [];
    return SixMcpServer(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? json['id'] ?? '').toString(),
      transport: (json['transport'] ?? 'stdio').toString(),
      command: json['command']?.toString(),
      args: [for (final a in rawArgs) a.toString()],
      url: json['url']?.toString(),
      enabled: json['enabled'] != false,
      env: {for (final e in rawEnv.entries) e.key: e.value?.toString() ?? ''},
    );
  }
}
