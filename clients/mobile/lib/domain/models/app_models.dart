/// Immutable domain models for the Freefall mobile client.
///
/// Secrets (bearer tokens) never live on [DeviceProfile] or in serialized JSON
/// history; they are stored exclusively in platform secure storage keyed by
/// [DeviceProfile.id].
library;

enum FreefallConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  error,
}

enum FreefallMode {
  dryRun('dry-run', 'Dry Run', 'Plans actions without posting input.'),
  guide('guide', 'Guide', 'Explains steps and never posts input.'),
  background(
    'background',
    'Background',
    'Acts through accessibility when supported.',
  ),
  drive('drive', 'Drive', 'Remote desktop input with explicit consent.');

  const FreefallMode(this.wireValue, this.label, this.description);

  final String wireValue;
  final String label;
  final String description;

  static FreefallMode fromWire(String? value) {
    return FreefallMode.values.firstWhere(
      (mode) => mode.wireValue == value,
      orElse: () => FreefallMode.dryRun,
    );
  }
}

enum DesktopPlatform {
  auto(null, 'Engine default'),
  macos('macos', 'macOS'),
  windows('windows', 'Windows'),
  linux('linux', 'Linux');

  const DesktopPlatform(this.wireValue, this.label);

  /// Only values accepted by `protocol/freefall-protocol.v1.json`.
  /// Returning `null` omits `platform` so the brain assumes its own OS.
  final String? wireValue;
  final String label;

  static DesktopPlatform fromWire(String? value) {
    if (value == null || value.isEmpty) {
      return DesktopPlatform.auto;
    }
    return DesktopPlatform.values.firstWhere(
      (p) => p.wireValue == value,
      orElse: () => DesktopPlatform.auto,
    );
  }
}

enum ThemePreference { system, light, dark }

enum MessageRole { user, assistant, system, error }

enum MessageStatus { complete, streaming, failed, stopped }

class DeviceProfile {
  const DeviceProfile({
    required this.id,
    required this.name,
    required this.url,
    this.platform = DesktopPlatform.auto,
    this.allowInsecureLan = false,
    this.hasToken = false,
    this.lastConnectedAt,
  });

  final String id;
  final String name;
  final String url;
  final DesktopPlatform platform;
  final bool allowInsecureLan;
  final bool hasToken;
  final DateTime? lastConnectedAt;

  DeviceProfile copyWith({
    String? name,
    String? url,
    DesktopPlatform? platform,
    bool? allowInsecureLan,
    bool? hasToken,
    DateTime? lastConnectedAt,
    bool clearLastConnected = false,
  }) {
    return DeviceProfile(
      id: id,
      name: name ?? this.name,
      url: url ?? this.url,
      platform: platform ?? this.platform,
      allowInsecureLan: allowInsecureLan ?? this.allowInsecureLan,
      hasToken: hasToken ?? this.hasToken,
      lastConnectedAt: clearLastConnected
          ? null
          : (lastConnectedAt ?? this.lastConnectedAt),
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'platform': platform.wireValue,
        'allowInsecureLan': allowInsecureLan,
        'lastConnectedAt': lastConnectedAt?.toIso8601String(),
      };

  static DeviceProfile fromJson(Map<String, Object?> json) {
    return DeviceProfile(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Freefall Engine',
      url: json['url'] as String? ?? '',
      platform: DesktopPlatform.fromWire(json['platform'] as String?),
      allowInsecureLan: json['allowInsecureLan'] as bool? ?? false,
      lastConnectedAt: json['lastConnectedAt'] is String
          ? DateTime.tryParse(json['lastConnectedAt'] as String)
          : null,
    );
  }
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.timestamp,
    this.status = MessageStatus.complete,
    this.spoken = false,
    this.errorDetail,
  });

  final String id;
  final MessageRole role;
  final String text;
  final DateTime timestamp;
  final MessageStatus status;
  final bool spoken;
  final String? errorDetail;

  ChatMessage copyWith({
    String? text,
    MessageStatus? status,
    String? errorDetail,
    bool clearErrorDetail = false,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      timestamp: timestamp,
      status: status ?? this.status,
      spoken: spoken,
      errorDetail: clearErrorDetail ? null : (errorDetail ?? this.errorDetail),
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'role': role.name,
        'text': text,
        'timestamp': timestamp.toIso8601String(),
        'status': status.name,
        'spoken': spoken,
        'errorDetail': errorDetail,
      };

  static ChatMessage fromJson(Map<String, Object?> json) {
    return ChatMessage(
      id: json['id'] as String? ?? '',
      role: MessageRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => MessageRole.assistant,
      ),
      text: json['text'] as String? ?? '',
      timestamp: json['timestamp'] is String
          ? (DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now())
          : DateTime.now(),
      status: MessageStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => MessageStatus.complete,
      ),
      spoken: json['spoken'] as bool? ?? false,
      errorDetail: json['errorDetail'] as String?,
    );
  }
}

class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.messages = const [],
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ChatMessage> messages;

  Conversation copyWith({
    String? title,
    DateTime? updatedAt,
    List<ChatMessage>? messages,
  }) {
    return Conversation(
      id: id,
      title: title ?? this.title,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      messages: messages ?? this.messages,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages.map((m) => m.toJson()).toList(growable: false),
      };

  static Conversation fromJson(Map<String, Object?> json) {
    final rawMessages = json['messages'];
    final messages = rawMessages is List
        ? rawMessages
            .whereType<Map>()
            .map((m) => ChatMessage.fromJson(Map<String, Object?>.from(m)))
            .toList(growable: false)
        : const <ChatMessage>[];
    final created = json['createdAt'] is String
        ? (DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now())
        : DateTime.now();
    final updated = json['updatedAt'] is String
        ? (DateTime.tryParse(json['updatedAt'] as String) ?? created)
        : created;
    return Conversation(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'New conversation',
      createdAt: created,
      updatedAt: updated,
      messages: messages,
    );
  }
}

class SessionTask {
  const SessionTask({
    required this.taskId,
    required this.title,
    required this.state,
    this.origin,
  });

  final String taskId;
  final String title;
  final String state;
  final String? origin;
}

class ConfirmPrompt {
  const ConfirmPrompt({
    required this.confirmId,
    required this.summary,
    required this.expiresAt,
    this.cmdId,
  });

  final String confirmId;
  final String? cmdId;
  final String summary;
  final DateTime expiresAt;
}

class DrivePrompt {
  const DrivePrompt({
    required this.requestId,
    required this.taskId,
    required this.reason,
    required this.summary,
    required this.expiresAt,
  });

  final String requestId;
  final String taskId;
  final String reason;
  final String summary;
  final DateTime expiresAt;
}

class SafetyLogEntry {
  const SafetyLogEntry({
    required this.cmdId,
    required this.timestamp,
    this.outcome,
    this.risk,
    this.reason,
    this.summary,
    this.withdrawn = false,
  });

  final String cmdId;
  final DateTime timestamp;
  final String? outcome;
  final double? risk;
  final String? reason;
  final String? summary;
  final bool withdrawn;
}

class DiagnosticsEntry {
  const DiagnosticsEntry({
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
  });

  final DateTime timestamp;
  final String level;
  final String category;
  final String message;

  String formatLine() {
    final ts = timestamp.toIso8601String();
    return '[$ts] [$level] [$category] $message';
  }
}

class SessionSnapshot {
  const SessionSnapshot({
    this.connectionState = FreefallConnectionState.disconnected,
    this.sessionId,
    this.brainVersion,
    this.provider,
    this.decider,
    this.stt,
    this.missingKeyEnv,
    this.voiceLocal = false,
    this.screenLocal = false,
    this.routinesSupported = false,
    this.driveAskSupported = false,
    this.targetSwitchSupported = false,
    this.mode = FreefallMode.dryRun,
    this.statusLabel = 'Disconnected',
    this.statusDetail,
    this.lastError,
    this.speechFallbackAvailable = false,
    this.isStreaming = false,
    this.isRecordingAudio = false,
    this.isPlayingAudio = false,
    this.isSharingScreen = false,
    this.framesSent = 0,
    this.audioChunksSent = 0,
    this.reconnectAttempt = 0,
    this.lastRttMs,
    this.liveOn = false,
    this.liveError,
    this.activeDeviceId,
    this.activeDeviceName,
    this.negotiatedCapabilities = const [],
    this.tasks = const [],
    this.pendingConfirm,
    this.pendingDrive,
    this.safetyLog = const [],
    this.recentCommands = const [],
  });

  final FreefallConnectionState connectionState;
  final String? sessionId;
  final String? brainVersion;
  final String? provider;
  final String? decider;
  final String? stt;
  final String? missingKeyEnv;
  final bool voiceLocal;
  final bool screenLocal;
  final bool routinesSupported;
  final bool driveAskSupported;
  final bool targetSwitchSupported;
  final FreefallMode mode;
  final String statusLabel;
  final String? statusDetail;
  final String? lastError;
  final bool speechFallbackAvailable;
  final bool isStreaming;
  final bool isRecordingAudio;
  final bool isPlayingAudio;
  final bool isSharingScreen;
  final int framesSent;
  final int audioChunksSent;
  final int reconnectAttempt;
  final int? lastRttMs;
  final bool liveOn;
  final String? liveError;
  final String? activeDeviceId;
  final String? activeDeviceName;
  final List<String> negotiatedCapabilities;
  final List<SessionTask> tasks;
  final ConfirmPrompt? pendingConfirm;
  final DrivePrompt? pendingDrive;
  final List<SafetyLogEntry> safetyLog;
  final List<String> recentCommands;

  bool get isConnected =>
      connectionState == FreefallConnectionState.connected && sessionId != null;

  SessionSnapshot copyWith({
    FreefallConnectionState? connectionState,
    String? sessionId,
    bool clearSession = false,
    String? brainVersion,
    String? provider,
    String? decider,
    String? stt,
    String? missingKeyEnv,
    bool clearMissingKeyEnv = false,
    bool? voiceLocal,
    bool? screenLocal,
    bool? routinesSupported,
    bool? driveAskSupported,
    bool? targetSwitchSupported,
    FreefallMode? mode,
    String? statusLabel,
    String? statusDetail,
    bool clearStatusDetail = false,
    String? lastError,
    bool clearLastError = false,
    bool? speechFallbackAvailable,
    bool? isStreaming,
    bool? isRecordingAudio,
    bool? isPlayingAudio,
    bool? isSharingScreen,
    int? framesSent,
    int? audioChunksSent,
    int? reconnectAttempt,
    int? lastRttMs,
    bool? liveOn,
    String? liveError,
    bool clearLiveError = false,
    String? activeDeviceId,
    String? activeDeviceName,
    List<String>? negotiatedCapabilities,
    List<SessionTask>? tasks,
    ConfirmPrompt? pendingConfirm,
    bool clearPendingConfirm = false,
    DrivePrompt? pendingDrive,
    bool clearPendingDrive = false,
    List<SafetyLogEntry>? safetyLog,
    List<String>? recentCommands,
  }) {
    return SessionSnapshot(
      connectionState: connectionState ?? this.connectionState,
      sessionId: clearSession ? null : (sessionId ?? this.sessionId),
      brainVersion: clearSession ? null : (brainVersion ?? this.brainVersion),
      provider: clearSession ? null : (provider ?? this.provider),
      decider: clearSession ? null : (decider ?? this.decider),
      stt: clearSession ? null : (stt ?? this.stt),
      missingKeyEnv: clearSession || clearMissingKeyEnv
          ? null
          : (missingKeyEnv ?? this.missingKeyEnv),
      voiceLocal: clearSession ? false : (voiceLocal ?? this.voiceLocal),
      screenLocal: clearSession ? false : (screenLocal ?? this.screenLocal),
      routinesSupported: clearSession
          ? false
          : (routinesSupported ?? this.routinesSupported),
      driveAskSupported: clearSession
          ? false
          : (driveAskSupported ?? this.driveAskSupported),
      targetSwitchSupported: clearSession
          ? false
          : (targetSwitchSupported ?? this.targetSwitchSupported),
      mode: mode ?? this.mode,
      statusLabel: statusLabel ?? this.statusLabel,
      statusDetail: clearStatusDetail
          ? null
          : (statusDetail ?? this.statusDetail),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      speechFallbackAvailable:
          speechFallbackAvailable ?? this.speechFallbackAvailable,
      isStreaming: isStreaming ?? this.isStreaming,
      isRecordingAudio: isRecordingAudio ?? this.isRecordingAudio,
      isPlayingAudio: isPlayingAudio ?? this.isPlayingAudio,
      isSharingScreen: isSharingScreen ?? this.isSharingScreen,
      framesSent: framesSent ?? this.framesSent,
      audioChunksSent: audioChunksSent ?? this.audioChunksSent,
      reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
      lastRttMs: lastRttMs ?? this.lastRttMs,
      liveOn: liveOn ?? this.liveOn,
      liveError: clearLiveError ? null : (liveError ?? this.liveError),
      activeDeviceId: activeDeviceId ?? this.activeDeviceId,
      activeDeviceName: activeDeviceName ?? this.activeDeviceName,
      negotiatedCapabilities:
          negotiatedCapabilities ?? this.negotiatedCapabilities,
      tasks: tasks ?? this.tasks,
      pendingConfirm: clearPendingConfirm
          ? null
          : (pendingConfirm ?? this.pendingConfirm),
      pendingDrive: clearPendingDrive
          ? null
          : (pendingDrive ?? this.pendingDrive),
      safetyLog: safetyLog ?? this.safetyLog,
      recentCommands: recentCommands ?? this.recentCommands,
    );
  }
}

class PlatformCapabilities {
  const PlatformCapabilities({
    required this.platformName,
    required this.screenShareSupported,
    required this.screenShareNote,
    required this.accessibilitySupported,
    required this.accessibilityNote,
    required this.inputInjectionSupported,
    required this.inputInjectionNote,
    required this.voicePlaybackSupported,
    required this.secureStorageLabel,
  });

  final String platformName;
  final bool screenShareSupported;
  final String screenShareNote;
  final bool accessibilitySupported;
  final String accessibilityNote;
  final bool inputInjectionSupported;
  final String inputInjectionNote;
  final bool voicePlaybackSupported;
  final String secureStorageLabel;

  static const PlatformCapabilities fallback = PlatformCapabilities(
    platformName: 'Unknown',
    screenShareSupported: false,
    screenShareNote: 'Platform bridge unavailable.',
    accessibilitySupported: false,
    accessibilityNote: 'Platform bridge unavailable.',
    inputInjectionSupported: false,
    inputInjectionNote:
        'Remote input is only executed on a paired desktop Freefall host.',
    voicePlaybackSupported: false,
    secureStorageLabel: 'Unavailable',
  );
}

class AppSettings {
  const AppSettings({
    this.disclosureAccepted = false,
    this.disclosureAcceptedAt,
    this.themePreference = ThemePreference.system,
    this.preferredMode = FreefallMode.dryRun,
    this.driveConsentGranted = false,
    this.voicePlaybackEnabled = true,
    this.languageCode = 'en',
    this.screenShareFps = 1.0,
    this.screenShareMaxWidth = 1080,
    this.screenShareJpegQuality = 65,
    this.idleTimeoutMinutes = 30,
    this.accessibilityOptIn = false,
    this.autoReconnect = true,
    this.activeDeviceId,
  });

  final bool disclosureAccepted;
  final DateTime? disclosureAcceptedAt;
  final ThemePreference themePreference;
  final FreefallMode preferredMode;
  final bool driveConsentGranted;
  final bool voicePlaybackEnabled;
  final String languageCode;
  final double screenShareFps;
  final int screenShareMaxWidth;
  final int screenShareJpegQuality;
  final int idleTimeoutMinutes;
  final bool accessibilityOptIn;
  final bool autoReconnect;
  final String? activeDeviceId;

  AppSettings copyWith({
    bool? disclosureAccepted,
    DateTime? disclosureAcceptedAt,
    ThemePreference? themePreference,
    FreefallMode? preferredMode,
    bool? driveConsentGranted,
    bool? voicePlaybackEnabled,
    String? languageCode,
    double? screenShareFps,
    int? screenShareMaxWidth,
    int? screenShareJpegQuality,
    int? idleTimeoutMinutes,
    bool? accessibilityOptIn,
    bool? autoReconnect,
    String? activeDeviceId,
    bool clearActiveDeviceId = false,
  }) {
    return AppSettings(
      disclosureAccepted: disclosureAccepted ?? this.disclosureAccepted,
      disclosureAcceptedAt: disclosureAcceptedAt ?? this.disclosureAcceptedAt,
      themePreference: themePreference ?? this.themePreference,
      preferredMode: preferredMode ?? this.preferredMode,
      driveConsentGranted: driveConsentGranted ?? this.driveConsentGranted,
      voicePlaybackEnabled: voicePlaybackEnabled ?? this.voicePlaybackEnabled,
      languageCode: languageCode ?? this.languageCode,
      screenShareFps: (screenShareFps ?? this.screenShareFps).clamp(0.25, 3.0),
      screenShareMaxWidth:
          (screenShareMaxWidth ?? this.screenShareMaxWidth).clamp(480, 1920),
      screenShareJpegQuality:
          (screenShareJpegQuality ?? this.screenShareJpegQuality).clamp(30, 90),
      idleTimeoutMinutes:
          (idleTimeoutMinutes ?? this.idleTimeoutMinutes).clamp(5, 240),
      accessibilityOptIn: accessibilityOptIn ?? this.accessibilityOptIn,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      activeDeviceId: clearActiveDeviceId
          ? null
          : (activeDeviceId ?? this.activeDeviceId),
    );
  }

  Map<String, Object?> toJson() => {
        'disclosureAccepted': disclosureAccepted,
        'disclosureAcceptedAt': disclosureAcceptedAt?.toIso8601String(),
        'themePreference': themePreference.name,
        'preferredMode': preferredMode.wireValue,
        'driveConsentGranted': driveConsentGranted,
        'voicePlaybackEnabled': voicePlaybackEnabled,
        'languageCode': languageCode,
        'screenShareFps': screenShareFps,
        'screenShareMaxWidth': screenShareMaxWidth,
        'screenShareJpegQuality': screenShareJpegQuality,
        'idleTimeoutMinutes': idleTimeoutMinutes,
        'accessibilityOptIn': accessibilityOptIn,
        'autoReconnect': autoReconnect,
        'activeDeviceId': activeDeviceId,
      };

  static AppSettings fromJson(Map<String, Object?> json) {
    return AppSettings(
      disclosureAccepted: json['disclosureAccepted'] as bool? ?? false,
      disclosureAcceptedAt: json['disclosureAcceptedAt'] is String
          ? DateTime.tryParse(json['disclosureAcceptedAt'] as String)
          : null,
      themePreference: ThemePreference.values.firstWhere(
        (t) => t.name == json['themePreference'],
        orElse: () => ThemePreference.system,
      ),
      preferredMode: FreefallMode.fromWire(json['preferredMode'] as String?),
      driveConsentGranted: json['driveConsentGranted'] as bool? ?? false,
      voicePlaybackEnabled: json['voicePlaybackEnabled'] as bool? ?? true,
      languageCode: json['languageCode'] as String? ?? 'en',
      screenShareFps: ((json['screenShareFps'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.25, 3.0),
      screenShareMaxWidth:
          ((json['screenShareMaxWidth'] as num?)?.toInt() ?? 1080)
              .clamp(480, 1920),
      screenShareJpegQuality:
          ((json['screenShareJpegQuality'] as num?)?.toInt() ?? 65)
              .clamp(30, 90),
      idleTimeoutMinutes:
          ((json['idleTimeoutMinutes'] as num?)?.toInt() ?? 30).clamp(5, 240),
      accessibilityOptIn: json['accessibilityOptIn'] as bool? ?? false,
      autoReconnect: json['autoReconnect'] as bool? ?? true,
      activeDeviceId: json['activeDeviceId'] as String?,
    );
  }
}
