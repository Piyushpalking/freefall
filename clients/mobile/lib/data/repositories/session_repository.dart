import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/models/app_models.dart';
import '../../domain/security/pairing.dart';
import '../../domain/security/redactor.dart';
import '../protocol/protocol_v1.dart';
import '../services/platform_bridge_service.dart';
import '../services/websocket_transport.dart';
import 'conversation_repository.dart';
import 'device_repository.dart';
import 'settings_repository.dart';

/// Core session controller speaking `protocol/freefall-protocol.v1.json` over
/// a real WebSocket connection with zero mock responses.
class SessionRepository extends ChangeNotifier {
  SessionRepository({
    required DeviceRepository deviceRepository,
    required ConversationRepository conversationRepository,
    required SettingsRepository settingsRepository,
    required PlatformBridgeService platformBridge,
    required this._transportFactory,
    Redactor? redactor,
    this._connectTimeout = const Duration(seconds: 12),
    this._handshakeTimeout = const Duration(seconds: 10),
    this._maxReconnectAttempts = 5,
  })  : _devices = deviceRepository,
        _conversations = conversationRepository,
        _settings = settingsRepository,
        _platform = platformBridge,
        _redactor = redactor ?? Redactor();

  static const int maxDiagnosticEntries = 200;
  static const int maxSafetyLogEntries = 100;
  static const int maxRecentCommands = 50;

  final DeviceRepository _devices;
  final ConversationRepository _conversations;
  final SettingsRepository _settings;
  final PlatformBridgeService _platform;
  final FreefallWebSocketTransport Function() _transportFactory;
  final Redactor _redactor;
  final Duration _connectTimeout;
  final Duration _handshakeTimeout;
  final int _maxReconnectAttempts;

  FreefallWebSocketTransport? _transport;
  StreamSubscription<Object>? _messageSub;
  StreamSubscription<Uint8List>? _audioSub;
  StreamSubscription<CapturedScreenFrame>? _frameSub;
  StreamSubscription<String>? _interruptionSub;
  Completer<void>? _sessionCreatedCompleter;
  Timer? _reconnectTimer;
  Timer? _idleTimer;
  Timer? _confirmTimer;
  Timer? _driveTimer;

  bool _manualDisconnect = false;
  bool _disposed = false;
  DeviceProfile? _activeDevice;
  int _msgSeq = 0;
  int _frameSeq = 0;
  int _audioSeq = 0;
  final Set<String> _inFlightCmdIds = <String>{};
  final Stopwatch _sessionClock = Stopwatch();
  final ListQueue<DiagnosticsEntry> _diagnostics = ListQueue<DiagnosticsEntry>();

  SessionSnapshot _snapshot = const SessionSnapshot();
  SessionSnapshot get snapshot => _snapshot;
  List<DiagnosticsEntry> get diagnostics =>
      List.unmodifiable(_diagnostics.toList(growable: false));
  DeviceProfile? get activeDevice => _activeDevice;

  double _nowSec() {
    if (!_sessionClock.isRunning) {
      _sessionClock.start();
    }
    return _sessionClock.elapsedMicroseconds / 1000000.0;
  }

  String _nextId(String prefix) {
    _msgSeq += 1;
    return '$prefix-$_msgSeq';
  }

  void _log(String level, String category, String message) {
    final safe = _redactor.scrub(message);
    if (_diagnostics.length >= maxDiagnosticEntries) {
      _diagnostics.removeFirst();
    }
    _diagnostics.addLast(
      DiagnosticsEntry(
        timestamp: DateTime.now(),
        level: level,
        category: category,
        message: safe,
      ),
    );
  }

  void _setSnapshot(SessionSnapshot next) {
    if (_disposed) return;
    _snapshot = next;
    notifyListeners();
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    if (!_snapshot.isConnected) return;
    final minutes = _settings.settings.idleTimeoutMinutes;
    _idleTimer = Timer(Duration(minutes: minutes), () {
      _log('INFO', 'session', 'Idle timeout reached ($minutes min); disconnecting.');
      unawaited(disconnect(reason: 'Idle timeout reached ($minutes min).'));
    });
  }

  Future<bool> connect(DeviceProfile device, {FreefallMode? modeOverride}) async {
    await disconnect(clearDevice: false, silent: true);
    _manualDisconnect = false;
    _activeDevice = device;
    final mode = modeOverride ?? _settings.settings.preferredMode;
    final effectiveMode = (mode == FreefallMode.drive &&
            !_settings.settings.driveConsentGranted)
        ? FreefallMode.dryRun
        : mode;

    await _settings.update((s) => s.copyWith(activeDeviceId: device.id));
    final urlCheck = UrlPolicy.validate(
      device.url,
      allowInsecureLan: device.allowInsecureLan,
    );
    if (!urlCheck.isOk) {
      _setSnapshot(
        _snapshot.copyWith(
          connectionState: FreefallConnectionState.error,
          statusLabel: 'Connection blocked',
          lastError: _redactor.scrub(urlCheck.error!),
          activeDeviceId: device.id,
          activeDeviceName: device.name,
        ),
      );
      _log('ERROR', 'security', urlCheck.error!);
      return false;
    }

    final uri = urlCheck.value!;
    final token = await _devices.readToken(device.id);
    if (token != null && token.isNotEmpty) {
      _redactor.registerSecret(token);
    }

    final loopback = UrlPolicy.isLoopbackHost(uri.host);
    if (!loopback) {
      final tokenError = TokenValidator.validate(token ?? '', required: true);
      if (tokenError != null) {
        _setSnapshot(
          _snapshot.copyWith(
            connectionState: FreefallConnectionState.error,
            statusLabel: 'Missing or invalid token',
            lastError: tokenError,
            activeDeviceId: device.id,
            activeDeviceName: device.name,
          ),
        );
        _log('ERROR', 'auth', tokenError);
        return false;
      }
    }

    return _openSession(
      device: device,
      uri: uri,
      token: token,
      mode: effectiveMode,
      attempt: 0,
    );
  }

  Future<bool> _openSession({
    required DeviceProfile device,
    required Uri uri,
    required String? token,
    required FreefallMode mode,
    required int attempt,
  }) async {
    _sessionClock
      ..reset()
      ..start();
    _frameSeq = 0;
    _audioSeq = 0;
    _inFlightCmdIds.clear();

    _setSnapshot(
      _snapshot.copyWith(
        connectionState: attempt == 0
            ? FreefallConnectionState.connecting
            : FreefallConnectionState.reconnecting,
        statusLabel: attempt == 0 ? 'Connecting…' : 'Reconnecting…',
        clearLastError: attempt == 0,
        reconnectAttempt: attempt,
        activeDeviceId: device.id,
        activeDeviceName: device.name,
        mode: mode,
      ),
    );

    final headers = <String, String>{};
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final transport = _transportFactory();
    _transport = transport;
    final handshakeStartedAt = DateTime.now();

    try {
      _log('INFO', 'ws', 'Connecting to ${uri.scheme}://${uri.host}:${uri.port}${uri.path}');
      await transport.connect(uri, headers: headers, timeout: _connectTimeout);
    } on TransportException catch (e) {
      final safeError = _redactor.scrub(e.message);
      _log('ERROR', 'ws', safeError);
      _setSnapshot(
        _snapshot.copyWith(
          connectionState: FreefallConnectionState.error,
          statusLabel: 'Connection failed',
          lastError: safeError,
        ),
      );
      if (e.httpStatus != 401 && !_manualDisconnect) {
        _scheduleReconnect(device, uri, token, mode, attempt + 1);
      }
      return false;
    }

    _sessionCreatedCompleter = Completer<void>();
    _messageSub = transport.messages.listen(
      _onTransportMessage,
      onError: (Object err) {
        _log('ERROR', 'ws', 'Stream error: $err');
      },
    );

    unawaited(
      transport.closed.then((_) {
        _onTransportClosed(device, uri, token, mode, attempt, transport);
      }),
    );

    final perms = await _platform.getPermissionStatus();
    final capabilities = _buildCapabilities(perms);
    final allowedModes = <FreefallMode>[
      FreefallMode.dryRun,
      FreefallMode.guide,
      if (_settings.settings.accessibilityOptIn && perms.accessibilityEnabled)
        FreefallMode.background,
      if (_settings.settings.driveConsentGranted) FreefallMode.drive,
    ];

    final createJson = ProtocolV1.sessionCreate(
      id: _nextId('init'),
      ts: _nowSec(),
      clientName: 'FreefallMobile/1.0',
      mode: mode,
      modes: allowedModes,
      capabilities: capabilities,
      driveConsent: _settings.settings.driveConsentGranted,
      confirmations: true,
      captureMode: 'screen',
      platform: device.platform,
      displays: const [
        DisplayInfo(id: 1, widthPt: 390, heightPt: 844, scale: 3.0),
      ],
      inputBackend: mode == FreefallMode.dryRun || mode == FreefallMode.guide
          ? 'dry-run'
          : 'remote-companion',
    );

    try {
      transport.sendText(createJson);
      await _sessionCreatedCompleter!.future.timeout(_handshakeTimeout);
    } on TimeoutException {
      _log('ERROR', 'protocol', 'Handshake timed out waiting for session.created.');
      await transport.close(code: 1000, reason: 'handshake timeout');
      _setSnapshot(
        _snapshot.copyWith(
          connectionState: FreefallConnectionState.error,
          statusLabel: 'Handshake timed out',
          lastError: 'Engine did not respond with session.created.',
        ),
      );
      return false;
    } on TransportException catch (e) {
      final safe = _redactor.scrub(e.message);
      _log('ERROR', 'protocol', safe);
      _setSnapshot(
        _snapshot.copyWith(
          connectionState: FreefallConnectionState.error,
          statusLabel: 'Handshake failed',
          lastError: safe,
        ),
      );
      return false;
    }

    final rttMs = DateTime.now().difference(handshakeStartedAt).inMilliseconds;
    _setSnapshot(
      _snapshot.copyWith(
        connectionState: FreefallConnectionState.connected,
        lastRttMs: rttMs,
        negotiatedCapabilities: List.unmodifiable(capabilities),
        reconnectAttempt: 0,
        clearLastError: true,
      ),
    );
    await _devices.markConnected(device.id);
    _attachAudioInterruptions();
    _resetIdleTimer();
    _log('INFO', 'session', 'Connected (${_snapshot.brainVersion ?? 'unknown'}), RTT ${rttMs}ms.');
    return true;
  }

  List<String> _buildCapabilities(PermissionSnapshot perms) {
    return [
      'say.stream',
      'voice.out',
      'live',
      'drive.ask',
      if (_settings.settings.accessibilityOptIn && perms.accessibilityEnabled) ...[
        'ax.query',
        'ax.elements',
      ],
    ];
  }

  void _attachAudioInterruptions() {
    _interruptionSub?.cancel();
    _interruptionSub = _platform.audioInterruptionStream.listen((event) {
      _log('INFO', 'audio', 'Audio interruption: $event');
      if (event == 'began' || event == 'lost') {
        unawaited(cancelVoiceInput());
        unawaited(_platform.stopVoiceOut());
        _setSnapshot(
          _snapshot.copyWith(isRecordingAudio: false, isPlayingAudio: false),
        );
      }
    });
  }

  void _onTransportClosed(
    DeviceProfile device,
    Uri uri,
    String? token,
    FreefallMode mode,
    int attempt,
    FreefallWebSocketTransport closedTransport,
  ) {
    if (_transport != closedTransport) return;
    _transport = null;
    _messageSub?.cancel();
    _messageSub = null;
    _idleTimer?.cancel();
    _cancelPromptTimers();
    unawaited(stopScreenShare());
    unawaited(cancelVoiceInput());

    if (_sessionCreatedCompleter != null &&
        !_sessionCreatedCompleter!.isCompleted) {
      _sessionCreatedCompleter!.completeError(
        TransportException(
          closedTransport.closeReason?.isNotEmpty == true
              ? closedTransport.closeReason!
              : 'Socket closed before session.created (code ${closedTransport.closeCode}).',
        ),
      );
    }

    final code = closedTransport.closeCode;
    final reason = _redactor.scrub(closedTransport.closeReason ?? '');
    _log('WARN', 'ws', 'Disconnected (code=$code${reason.isEmpty ? '' : ', $reason'}).');

    final wasStreaming = _snapshot.isStreaming;
    if (wasStreaming) {
      unawaited(_conversations.markStreamingStopped(note: 'Connection interrupted'));
    }

    _setSnapshot(
      _snapshot.copyWith(
        connectionState: _manualDisconnect
            ? FreefallConnectionState.disconnected
            : FreefallConnectionState.error,
        clearSession: true,
        isStreaming: false,
        isRecordingAudio: false,
        isPlayingAudio: false,
        isSharingScreen: false,
        clearPendingConfirm: true,
        clearPendingDrive: true,
        statusLabel: _manualDisconnect ? 'Disconnected' : 'Connection lost',
        lastError: _manualDisconnect
            ? null
            : (reason.isNotEmpty
                ? reason
                : 'Disconnected from engine (code ${code ?? 'unknown'}).'),
      ),
    );

    final policyError = code == 1008;
    if (!_manualDisconnect && !policyError) {
      _scheduleReconnect(device, uri, token, mode, attempt + 1);
    }
  }

  void _scheduleReconnect(
    DeviceProfile device,
    Uri uri,
    String? token,
    FreefallMode mode,
    int nextAttempt,
  ) {
    if (!_settings.settings.autoReconnect ||
        _manualDisconnect ||
        _disposed ||
        nextAttempt > _maxReconnectAttempts) {
      if (nextAttempt > _maxReconnectAttempts) {
        _log('ERROR', 'ws', 'Max reconnect attempts reached.');
      }
      return;
    }
    final delaySeconds = min(30, 1 << (nextAttempt - 1));
    _log('INFO', 'ws', 'Scheduling reconnect #$nextAttempt in ${delaySeconds}s.');
    _setSnapshot(
      _snapshot.copyWith(
        connectionState: FreefallConnectionState.reconnecting,
        reconnectAttempt: nextAttempt,
        statusLabel: 'Reconnecting in ${delaySeconds}s…',
      ),
    );
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (_manualDisconnect || _disposed) return;
      unawaited(
        _openSession(
          device: device,
          uri: uri,
          token: token,
          mode: mode,
          attempt: nextAttempt,
        ),
      );
    });
  }

  Future<void> disconnect({
    String? reason,
    bool clearDevice = false,
    bool silent = false,
  }) async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    _cancelPromptTimers();
    await stopScreenShare();
    await cancelVoiceInput();
    await _platform.stopVoiceOut();
    await _interruptionSub?.cancel();
    _interruptionSub = null;

    final transport = _transport;
    _transport = null;
    await _messageSub?.cancel();
    _messageSub = null;
    if (transport != null) {
      await transport.close(code: 1000, reason: reason ?? 'user disconnect');
    }
    if (clearDevice) {
      _activeDevice = null;
      _redactor.clearSecrets();
    }
    if (!silent) {
      _setSnapshot(
        _snapshot.copyWith(
          connectionState: FreefallConnectionState.disconnected,
          clearSession: true,
          isStreaming: false,
          isRecordingAudio: false,
          isPlayingAudio: false,
          isSharingScreen: false,
          clearPendingConfirm: true,
          clearPendingDrive: true,
          statusLabel: 'Disconnected',
          lastError: reason,
          clearLastError: reason == null,
        ),
      );
    }
  }

  void _onTransportMessage(Object message) {
    _resetIdleTimer();
    if (message is Uint8List) {
      _onBinaryMessage(message);
      return;
    }
    if (message is String) {
      _onTextMessage(message);
    }
  }

  void _onBinaryMessage(Uint8List raw) {
    final MediaFrame frame;
    try {
      frame = MediaFrame.decode(raw);
    } on ProtocolV1Exception catch (e) {
      _log('ERROR', 'media', e.message);
      return;
    }
    if (frame.kind == MediaKind.voiceOut &&
        _settings.settings.voicePlaybackEnabled) {
      _setSnapshot(_snapshot.copyWith(isPlayingAudio: true));
      unawaited(_platform.playVoiceOutChunk(frame.payload));
    }
  }

  void _onTextMessage(String raw) {
    final BrainEnvelope env;
    try {
      env = ProtocolV1.decodeEnvelope(raw);
    } on ProtocolV1Exception catch (e) {
      _log('ERROR', 'protocol', e.message);
      return;
    }

    final d = env.data;
    switch (env.type) {
      case 'session.created':
        _handleSessionCreated(d);
      case 'computer.label.updated':
        _setSnapshot(
          _snapshot.copyWith(
            statusLabel: _redactor.scrub(d['label'] as String? ?? 'Ready'),
            statusDetail: d['detail'] is String
                ? _redactor.scrub(d['detail'] as String)
                : null,
            clearStatusDetail: d['detail'] == null,
          ),
        );
      case 'say.partial':
        final text = _redactor.scrub(d['text'] as String? ?? '');
        final withdrawn = d['withdrawn'] as bool? ?? false;
        _conversations.applySayPartial(text, withdrawn: withdrawn);
        _setSnapshot(_snapshot.copyWith(isStreaming: !withdrawn));
      case 'say':
        final text = _redactor.scrub(d['text'] as String? ?? '');
        unawaited(_conversations.applySayFinal(text));
        _setSnapshot(_snapshot.copyWith(isStreaming: false));
      case 'computer.commands':
        _handleCommands(d);
      case 'computer.safety.started':
        _handleSafetyStarted(d);
      case 'computer.safety.finished':
        _handleSafetyFinished(d);
      case 'confirm.request':
        _handleConfirmRequest(d);
      case 'drive.request':
        _handleDriveRequest(d);
      case 'drive.answered':
        _driveTimer?.cancel();
        _setSnapshot(_snapshot.copyWith(clearPendingDrive: true));
      case 'task.updated':
        _handleTaskUpdated(d);
      case 'error':
        _handleError(d);
      case 'live.state':
        _setSnapshot(
          _snapshot.copyWith(
            liveOn: d['on'] as bool? ?? false,
            liveError: d['error'] is String
                ? _redactor.scrub(d['error'] as String)
                : null,
            clearLiveError: d['error'] == null,
          ),
        );
      case 'live.transcript':
        final role = d['role'] as String? ?? 'agent';
        final text = _redactor.scrub(d['text'] as String? ?? '');
        final finalFlag = d['final'] as bool? ?? true;
        if (role == 'agent' && text.isNotEmpty) {
          if (finalFlag) {
            unawaited(_conversations.applySayFinal(text));
          } else {
            _conversations.applySayPartial(text);
          }
        } else if (role == 'user' && finalFlag && text.isNotEmpty) {
          unawaited(_conversations.appendUserMessage(text, spoken: true));
        }
      case 'live.activity':
        final active = d['active'] as bool? ?? false;
        final who = d['who'] as String? ?? '';
        if (who == 'agent' && !active) {
          _setSnapshot(_snapshot.copyWith(isPlayingAudio: false));
        }
      case 'ax.query':
        unawaited(_handleAxQuery(d));
      default:
        _log('DEBUG', 'protocol', 'Ignored event type: ${env.type}');
    }
  }

  void _handleSessionCreated(Map<String, Object?> d) {
    final sessionId = d['session'] as String? ?? '';
    _setSnapshot(
      _snapshot.copyWith(
        sessionId: sessionId,
        brainVersion: d['brain'] as String?,
        provider: d['provider'] as String?,
        decider: d['decider'] as String?,
        stt: d['stt'] as String?,
        missingKeyEnv: d['missing_key_env'] as String?,
        clearMissingKeyEnv: d['missing_key_env'] == null,
        voiceLocal: d['voice_local'] as bool? ?? false,
        screenLocal: d['screen_local'] as bool? ?? false,
        routinesSupported: d['routines'] as bool? ?? false,
        driveAskSupported: d['drive_ask'] as bool? ?? false,
        targetSwitchSupported: d['target_switch'] as bool? ?? false,
        statusLabel: 'Connected',
      ),
    );
    if (_sessionCreatedCompleter != null &&
        !_sessionCreatedCompleter!.isCompleted) {
      _sessionCreatedCompleter!.complete();
    }
  }

  void _handleCommands(Map<String, Object?> d) {
    final cmds = d['cmds'];
    if (cmds is! List) return;
    final summaries = <String>[];
    final results = <Map<String, Object?>>[];
    for (final item in cmds.whereType<Map>()) {
      final cmdId = item['cmd_id']?.toString() ?? '';
      final raw = item['raw']?.toString() ?? item['verb']?.toString() ?? 'action';
      if (cmdId.isNotEmpty) {
        _inFlightCmdIds.add(cmdId);
      }
      summaries.add(_redactor.scrub(raw));
      if (_snapshot.mode == FreefallMode.dryRun ||
          _snapshot.mode == FreefallMode.guide) {
        results.add({
          'cmd_id': cmdId,
          'ok': true,
          'at': _nowSec(),
        });
        _inFlightCmdIds.remove(cmdId);
      }
    }
    if (summaries.isNotEmpty) {
      final next = [...summaries, ..._snapshot.recentCommands]
          .take(maxRecentCommands)
          .toList(growable: false);
      _setSnapshot(_snapshot.copyWith(recentCommands: List.unmodifiable(next)));
    }
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    if (results.isNotEmpty && transport != null && sessionId != null) {
      transport.sendText(
        ProtocolV1.commandResults(
          id: _nextId('res'),
          session: sessionId,
          ts: _nowSec(),
          results: results,
        ),
      );
    }
  }

  void _handleSafetyStarted(Map<String, Object?> d) {
    final cmdId = d['cmd_id']?.toString() ?? '';
    final entry = SafetyLogEntry(
      cmdId: cmdId,
      timestamp: DateTime.now(),
      summary: 'Checking action',
    );
    _pushSafetyEntry(entry);
  }

  void _handleSafetyFinished(Map<String, Object?> d) {
    final entry = SafetyLogEntry(
      cmdId: d['cmd_id']?.toString() ?? '',
      timestamp: DateTime.now(),
      outcome: d['outcome'] as String?,
      risk: d['risk'] is num ? (d['risk'] as num).toDouble() : null,
      reason: d['reason'] is String
          ? _redactor.scrub(d['reason'] as String)
          : null,
      withdrawn: d['withdrawn'] as bool? ?? false,
    );
    _pushSafetyEntry(entry);
  }

  void _pushSafetyEntry(SafetyLogEntry entry) {
    final next = [entry, ..._snapshot.safetyLog]
        .take(maxSafetyLogEntries)
        .toList(growable: false);
    _setSnapshot(_snapshot.copyWith(safetyLog: List.unmodifiable(next)));
  }

  void _handleConfirmRequest(Map<String, Object?> d) {
    final confirmId = d['confirm_id'] as String? ?? '';
    final summary = _redactor.scrub(d['summary'] as String? ?? 'Confirm action');
    final countdown = ((d['countdown_s'] as num?)?.toDouble() ?? 60.0).clamp(1.0, 300.0);
    final cmdId = d['cmd_id']?.toString();
    final expiresAt = DateTime.now().add(Duration(milliseconds: (countdown * 1000).round()));

    _confirmTimer?.cancel();
    _confirmTimer = Timer(Duration(milliseconds: (countdown * 1000).round()), () {
      // Safety guarantee: timeout ALWAYS denies.
      if (_snapshot.pendingConfirm?.confirmId == confirmId) {
        _log('WARN', 'safety', 'Confirmation $confirmId expired; auto-denying.');
        unawaited(replyToConfirm(confirmId, approved: false));
      }
    });

    _setSnapshot(
      _snapshot.copyWith(
        pendingConfirm: ConfirmPrompt(
          confirmId: confirmId,
          cmdId: cmdId,
          summary: summary,
          expiresAt: expiresAt,
        ),
      ),
    );
  }

  void _handleDriveRequest(Map<String, Object?> d) {
    final requestId = d['request_id'] as String? ?? '';
    final taskId = d['task_id']?.toString() ?? '';
    final reason = _redactor.scrub(d['reason'] as String? ?? '');
    final summary = _redactor.scrub(d['summary'] as String? ?? 'Allow Drive control?');
    final countdown = ((d['countdown_s'] as num?)?.toDouble() ?? 60.0).clamp(1.0, 300.0);
    final expiresAt = DateTime.now().add(Duration(milliseconds: (countdown * 1000).round()));

    _driveTimer?.cancel();
    _driveTimer = Timer(Duration(milliseconds: (countdown * 1000).round()), () {
      if (_snapshot.pendingDrive?.requestId == requestId) {
        _log('WARN', 'safety', 'Drive request $requestId expired; auto-denying.');
        unawaited(replyToDrive(requestId, approved: false));
      }
    });

    _setSnapshot(
      _snapshot.copyWith(
        pendingDrive: DrivePrompt(
          requestId: requestId,
          taskId: taskId,
          reason: reason,
          summary: summary,
          expiresAt: expiresAt,
        ),
      ),
    );
  }

  void _handleTaskUpdated(Map<String, Object?> d) {
    final taskId = d['task_id']?.toString() ?? '';
    if (taskId.isEmpty) return;
    final task = SessionTask(
      taskId: taskId,
      title: _redactor.scrub(d['title'] as String? ?? 'Task'),
      state: d['state'] as String? ?? 'active',
      origin: d['origin'] as String?,
    );
    final list = List<SessionTask>.from(_snapshot.tasks);
    final idx = list.indexWhere((t) => t.taskId == taskId);
    if (idx >= 0) {
      list[idx] = task;
    } else {
      list.insert(0, task);
    }
    _setSnapshot(
      _snapshot.copyWith(
        tasks: List.unmodifiable(list.take(40).toList(growable: false)),
        isStreaming: task.state == 'active' ? _snapshot.isStreaming : false,
      ),
    );
  }

  void _handleError(Map<String, Object?> d) {
    final code = d['code'] as String? ?? 'error';
    final msg = _redactor.scrub(d['message'] as String? ?? 'Unknown engine error');
    final speechFallback = d['speech_fallback'] as bool? ?? false;
    _log('ERROR', 'brain', '[$code] $msg');
    unawaited(_conversations.appendSystemMessage(msg, isError: true, errorDetail: code));
    _setSnapshot(
      _snapshot.copyWith(
        lastError: msg,
        isStreaming: false,
        speechFallbackAvailable: speechFallback || _snapshot.speechFallbackAvailable,
      ),
    );
  }

  Future<void> _handleAxQuery(Map<String, Object?> d) async {
    final queryId = d['query_id'] as String? ?? '';
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    if (transport == null || sessionId == null || queryId.isEmpty) return;
    final elements = _settings.settings.accessibilityOptIn
        ? await _platform.snapshotAccessibilityElements()
        : const <Map<String, Object?>>[];
    transport.sendText(
      ProtocolV1.axResult(
        id: _nextId('ax'),
        session: sessionId,
        ts: _nowSec(),
        queryId: queryId,
        elements: elements,
      ),
    );
  }

  Future<bool> sendTextMessage(String text, {bool spoken = false}) async {
    final clean = text.trim();
    if (clean.isEmpty) return false;
    _resetIdleTimer();
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    if (transport == null || !transport.isOpen || sessionId == null) {
      await _conversations.appendUserMessage(clean, spoken: spoken);
      await _conversations.appendSystemMessage(
        'Not connected to a Freefall engine. Open Pairing to connect.',
        isError: true,
        errorDetail: 'not_connected',
      );
      return false;
    }
    await _conversations.appendUserMessage(clean, spoken: spoken);
    _setSnapshot(_snapshot.copyWith(isStreaming: true, clearLastError: true));
    try {
      transport.sendText(
        ProtocolV1.inputTextAppend(
          id: _nextId('txt'),
          session: sessionId,
          ts: _nowSec(),
          text: clean,
          spoken: spoken,
        ),
      );
      return true;
    } on TransportException catch (e) {
      final safe = _redactor.scrub(e.message);
      await _conversations.appendSystemMessage(safe, isError: true);
      _setSnapshot(_snapshot.copyWith(isStreaming: false, lastError: safe));
      return false;
    }
  }

  Future<void> replyToConfirm(String confirmId, {required bool approved}) async {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    _setSnapshot(_snapshot.copyWith(clearPendingConfirm: true));
    if (transport != null && transport.isOpen && sessionId != null) {
      transport.sendText(
        ProtocolV1.confirmReply(
          id: _nextId('cfm'),
          session: sessionId,
          ts: _nowSec(),
          confirmId: confirmId,
          approved: approved,
        ),
      );
      _log('INFO', 'safety', 'Confirm $confirmId -> ${approved ? 'approved' : 'denied'}.');
    }
  }

  Future<void> replyToDrive(String requestId, {required bool approved}) async {
    _driveTimer?.cancel();
    _driveTimer = null;
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    _setSnapshot(_snapshot.copyWith(clearPendingDrive: true));
    if (transport != null && transport.isOpen && sessionId != null) {
      transport.sendText(
        ProtocolV1.driveReply(
          id: _nextId('drv'),
          session: sessionId,
          ts: _nowSec(),
          requestId: requestId,
          approved: approved,
        ),
      );
      _log('INFO', 'safety', 'Drive ask $requestId -> ${approved ? 'approved' : 'denied'}.');
    }
  }

  Future<void> emergencyStop() async {
    _log('WARN', 'safety', 'Emergency Stop triggered.');
    _cancelPromptTimers();
    await stopScreenShare();
    await cancelVoiceInput();
    await _platform.stopVoiceOut();

    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    if (transport != null && transport.isOpen && sessionId != null) {
      try {
        transport.sendText(
          ProtocolV1.inputNack(
            id: _nextId('stop'),
            session: sessionId,
            ts: _nowSec(),
            scope: 'escape',
            cmdIds: _inFlightCmdIds.toList(growable: false),
          ),
        );
      } on TransportException catch (e) {
        _log('ERROR', 'safety', 'Failed to send emergency stop: ${e.message}');
      }
    }
    _inFlightCmdIds.clear();
    await _conversations.markStreamingStopped(note: 'Stopped by user');
    _setSnapshot(
      _snapshot.copyWith(
        isStreaming: false,
        isRecordingAudio: false,
        isPlayingAudio: false,
        isSharingScreen: false,
        clearPendingConfirm: true,
        clearPendingDrive: true,
        statusLabel: 'Stopped',
      ),
    );
  }

  Future<bool> startVoiceInput() async {
    if (!_settings.settings.disclosureAccepted) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError: 'Accept the data disclosure before using voice input.',
        ),
      );
      return false;
    }
    final granted = await _platform.requestMicrophonePermission();
    if (!granted) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError: 'Microphone permission denied. Enable it in Settings.',
        ),
      );
      return false;
    }
    final started = await _platform.startAudioRecording(
      sampleRateHz: MediaFrame.audioSampleRateHz,
    );
    if (!started) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError: 'Could not start microphone capture on this device.',
        ),
      );
      return false;
    }
    await _audioSub?.cancel();
    _audioSub = _platform.audioInStream.listen((pcmChunk) {
      final transport = _transport;
      if (transport == null || !transport.isOpen || pcmChunk.isEmpty) return;
      final alignedLength = pcmChunk.length - (pcmChunk.length % 2);
      if (alignedLength == 0) return;
      final payload = alignedLength == pcmChunk.length
          ? pcmChunk
          : Uint8List.sublistView(pcmChunk, 0, alignedLength);
      _audioSeq = (_audioSeq + 1) & MediaFrame.maxSeq;
      final frame = MediaFrame(
        kind: MediaKind.audioIn,
        ts: _nowSec(),
        seq: _audioSeq,
        payload: payload,
      );
      try {
        transport.sendBinary(frame.encode());
        _setSnapshot(
          _snapshot.copyWith(audioChunksSent: _snapshot.audioChunksSent + 1),
        );
      } on TransportException {
        unawaited(cancelVoiceInput());
      }
    });
    _setSnapshot(
      _snapshot.copyWith(isRecordingAudio: true, clearLastError: true),
    );
    return true;
  }

  Future<void> finishVoiceInput() async {
    await _audioSub?.cancel();
    _audioSub = null;
    await _platform.stopAudioRecording();
    _setSnapshot(_snapshot.copyWith(isRecordingAudio: false));
    final transport = _transport;
    final sessionId = _snapshot.sessionId;
    if (transport != null && transport.isOpen && sessionId != null) {
      transport.sendText(
        ProtocolV1.inputAudioEnd(
          id: _nextId('aend'),
          session: sessionId,
          ts: _nowSec(),
        ),
      );
    }
  }

  Future<void> cancelVoiceInput() async {
    await _audioSub?.cancel();
    _audioSub = null;
    await _platform.stopAudioRecording();
    if (_snapshot.isRecordingAudio) {
      _setSnapshot(_snapshot.copyWith(isRecordingAudio: false));
    }
  }

  Future<bool> startScreenShare() async {
    if (!_settings.settings.disclosureAccepted) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError: 'Accept the data disclosure before sharing your screen.',
        ),
      );
      return false;
    }
    if (!_snapshot.isConnected) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError: 'Connect to a Freefall engine before sharing your screen.',
        ),
      );
      return false;
    }
    final cfg = _settings.settings;
    final started = await _platform.startScreenShare(
      fps: cfg.screenShareFps,
      maxWidth: cfg.screenShareMaxWidth,
      jpegQuality: cfg.screenShareJpegQuality,
    );
    if (!started) {
      _setSnapshot(
        _snapshot.copyWith(
          lastError:
              'Screen sharing was denied or is not supported on this platform.',
        ),
      );
      return false;
    }
    await _frameSub?.cancel();
    _frameSub = _platform.screenFrameStream.listen((captured) {
      final transport = _transport;
      final sessionId = _snapshot.sessionId;
      if (transport == null || !transport.isOpen || sessionId == null) return;
      _frameSeq = (_frameSeq + 1) & MediaFrame.maxSeq;
      final now = _nowSec();
      final frame = MediaFrame(
        kind: MediaKind.screenFrame,
        ts: now,
        seq: _frameSeq,
        payload: captured.jpeg,
      );
      try {
        transport.sendBinary(frame.encode());
        transport.sendText(
          ProtocolV1.frameMeta(
            id: _nextId('fm'),
            session: sessionId,
            ts: now,
            seq: _frameSeq,
            width: captured.width,
            height: captured.height,
            displayId: 1,
            scale: 1.0,
            capturedTs: now,
          ),
        );
        _setSnapshot(
          _snapshot.copyWith(framesSent: _snapshot.framesSent + 1),
        );
      } on TransportException {
        unawaited(stopScreenShare());
      }
    });
    _log('INFO', 'capture', 'Screen sharing started (${cfg.screenShareFps} fps).');
    _setSnapshot(
      _snapshot.copyWith(isSharingScreen: true, clearLastError: true),
    );
    return true;
  }

  Future<void> stopScreenShare() async {
    await _frameSub?.cancel();
    _frameSub = null;
    await _platform.stopScreenShare();
    if (_snapshot.isSharingScreen) {
      _log('INFO', 'capture', 'Screen sharing stopped.');
      _setSnapshot(_snapshot.copyWith(isSharingScreen: false));
    }
  }

  String buildRedactedDiagnosticReport() {
    final s = _snapshot;
    final lines = <String>[
      'Freefall Mobile Diagnostics (redacted)',
      'Protocol: v${ProtocolV1.version}',
      'Connection: ${s.connectionState.name}',
      'Brain: ${s.brainVersion ?? 'disconnected'}',
      'Provider: ${s.provider ?? 'n/a'}',
      'Decider: ${s.decider ?? 'n/a'}',
      'STT: ${s.stt ?? 'n/a'}',
      'Mode: ${s.mode.wireValue}',
      'RTT: ${s.lastRttMs != null ? '${s.lastRttMs} ms' : 'n/a'}',
      'Frames sent: ${s.framesSent}',
      'Audio chunks sent: ${s.audioChunksSent}',
      'Capabilities: ${s.negotiatedCapabilities.join(', ')}',
      'Last error: ${s.lastError ?? 'none'}',
      '--- Recent Events (${_diagnostics.length}) ---',
      ..._diagnostics.map((e) => e.formatLine()),
    ];
    return _redactor.scrub(lines.join('\n'));
  }

  void _cancelPromptTimers() {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    _driveTimer?.cancel();
    _driveTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _idleTimer?.cancel();
    _cancelPromptTimers();
    _messageSub?.cancel();
    _audioSub?.cancel();
    _frameSub?.cancel();
    _interruptionSub?.cancel();
    super.dispose();
  }
}
