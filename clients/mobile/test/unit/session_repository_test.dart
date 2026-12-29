import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:freefall_mobile/data/repositories/conversation_repository.dart';
import 'package:freefall_mobile/data/repositories/device_repository.dart';
import 'package:freefall_mobile/data/repositories/session_repository.dart';
import 'package:freefall_mobile/data/repositories/settings_repository.dart';
import 'package:freefall_mobile/data/services/local_store_service.dart';
import 'package:freefall_mobile/data/services/platform_bridge_service.dart';
import 'package:freefall_mobile/data/services/websocket_transport.dart';
import 'package:freefall_mobile/domain/models/app_models.dart';

class FakeTransport implements FreefallWebSocketTransport {
  final StreamController<Object> _in = StreamController<Object>.broadcast();
  final Completer<void> _closed = Completer<void>();
  final List<String> sentText = [];
  final List<Uint8List> sentBinary = [];
  bool open = false;
  int? _closeCode;
  String? _closeReason;
  TransportException? connectError;
  Map<String, String> lastHeaders = const {};

  @override
  Stream<Object> get messages => _in.stream;
  @override
  Future<void> get closed => _closed.future;
  @override
  int? get closeCode => _closeCode;
  @override
  String? get closeReason => _closeReason;
  @override
  bool get isOpen => open;

  @override
  Future<void> connect(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    lastHeaders = headers;
    if (connectError != null) {
      throw connectError!;
    }
    open = true;
  }

  @override
  void sendText(String payload) {
    sentText.add(payload);
    final decoded = jsonDecode(payload) as Map<String, Object?>;
    if (decoded['type'] == 'session.create') {
      emitJson('session.created', {
        'session': 'sess-1',
        'brain': 'freefall/0.4.0',
        'provider': 'fake:demo',
        'decider': 'fake',
        'stt': 'fake:search',
      });
    }
  }

  @override
  void sendBinary(Uint8List payload) {
    sentBinary.add(payload);
  }

  void emitJson(String type, Map<String, Object?> data) {
    _in.add(
      jsonEncode({
        'type': type,
        'id': 'b-1',
        'session': 'sess-1',
        'ts': 1.0,
        'data': data,
      }),
    );
  }

  @override
  Future<void> close({int code = 1000, String reason = ''}) async {
    open = false;
    _closeCode = code;
    _closeReason = reason;
    if (!_closed.isCompleted) _closed.complete();
  }
}

class FakePlatformBridge implements PlatformBridgeService {
  bool micGranted = false;
  bool shareStarted = false;
  final _audioCtrl = StreamController<Uint8List>.broadcast();
  final _frameCtrl = StreamController<CapturedScreenFrame>.broadcast();
  final _interruptCtrl = StreamController<String>.broadcast();

  @override
  Stream<Uint8List> get audioInStream => _audioCtrl.stream;
  @override
  Stream<String> get audioInterruptionStream => _interruptCtrl.stream;
  @override
  Stream<CapturedScreenFrame> get screenFrameStream => _frameCtrl.stream;
  @override
  Future<void> copyToClipboard(String text) async {}
  @override
  Future<String?> getAppDataDirectory() async => null;
  @override
  Future<PlatformCapabilities> getCapabilities() async =>
      PlatformCapabilities.fallback;
  @override
  Future<PermissionSnapshot> getPermissionStatus() async =>
      PermissionSnapshot(microphoneGranted: micGranted);
  @override
  Future<void> openAccessibilitySettings() async {}
  @override
  Future<void> openAppSettings() async {}
  @override
  Future<void> playVoiceOutChunk(Uint8List pcm16) async {}
  @override
  Future<String?> readClipboard() async => null;
  @override
  Future<bool> requestMicrophonePermission() async => micGranted;
  @override
  Future<bool> requestNotificationPermission() async => true;
  @override
  Future<List<Map<String, Object?>>> snapshotAccessibilityElements() async =>
      const [];
  @override
  Future<bool> startAudioRecording({int sampleRateHz = 24000}) async =>
      micGranted;
  @override
  Future<bool> startScreenShare({
    double fps = 1.0,
    int maxWidth = 1080,
    int jpegQuality = 65,
  }) async =>
      shareStarted;
  @override
  Future<void> stopAudioRecording() async {}
  @override
  Future<void> stopScreenShare() async {}
  @override
  Future<void> stopVoiceOut() async {}
}

void main() {
  const token = 't0k3n-Qx9Lm4Tz7Wq2Zr8Vb5Nc1Kd6Ae3Hf';

  late InMemoryLocalStoreService store;
  late InMemorySecureStorage secure;
  late DeviceRepository devices;
  late ConversationRepository convos;
  late SettingsRepository settings;
  late FakePlatformBridge bridge;
  late List<FakeTransport> created;
  late SessionRepository session;

  setUp(() async {
    store = InMemoryLocalStoreService();
    secure = InMemorySecureStorage();
    devices = DeviceRepository(localStore: store, secureStorage: secure);
    convos = ConversationRepository(localStore: store);
    settings = SettingsRepository(localStore: store);
    bridge = FakePlatformBridge();
    created = [];
    await Future.wait([devices.load(), convos.load(), settings.load()]);
    session = SessionRepository(
      deviceRepository: devices,
      conversationRepository: convos,
      settingsRepository: settings,
      platformBridge: bridge,
      transportFactory: () {
        final t = FakeTransport();
        created.add(t);
        return t;
      },
    );
  });

  test('tokens are stored only in secure storage, never in local JSON store', () async {
    final saved = await devices.saveDevice(
      name: 'Office Mac',
      rawUrl: 'wss://office.example.com',
      token: token,
      platform: DesktopPlatform.macos,
    );
    expect(saved.isOk, isTrue);
    final storedJson = jsonEncode(await store.readJson('devices'));
    expect(storedJson, isNot(contains(token)));
    expect(await devices.readToken(saved.value!.id), token);
  });

  test('handles streaming say.partial, withdrawn, and final say', () async {
    final saved = await devices.saveDevice(
      name: 'Local',
      rawUrl: 'ws://127.0.0.1:8765/v1/session',
      token: '',
    );
    expect(await session.connect(saved.value!), isTrue);
    final t = created.single;

    t.emitJson('say.partial', {'text': 'Hello wor'});
    await Future<void>.delayed(Duration.zero);
    expect(convos.activeConversation!.messages.last.text, 'Hello wor');
    expect(
      convos.activeConversation!.messages.last.status,
      MessageStatus.streaming,
    );

    t.emitJson('say.partial', {'text': '', 'withdrawn': true});
    await Future<void>.delayed(Duration.zero);
    expect(convos.activeConversation!.messages, isEmpty);

    t.emitJson('say.partial', {'text': 'Final draft'});
    t.emitJson('say', {'text': 'Final answer!'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(convos.activeConversation!.messages.single.text, 'Final answer!');
    expect(
      convos.activeConversation!.messages.single.status,
      MessageStatus.complete,
    );
  });

  test('confirm.request auto-denies when countdown expires', () async {
    final saved = await devices.saveDevice(
      name: 'Local',
      rawUrl: 'ws://127.0.0.1:8765/v1/session',
      token: '',
    );
    expect(await session.connect(saved.value!), isTrue);
    final t = created.single;

    t.emitJson('confirm.request', {
      'confirm_id': 'c-1',
      'summary': 'Delete file?',
      'countdown_s': 1.0,
    });
    await Future<void>.delayed(const Duration(milliseconds: 1150));

    final reply = t.sentText
        .map((s) => jsonDecode(s) as Map<String, Object?>)
        .lastWhere((e) => e['type'] == 'confirm.reply');
    final data = reply['data'] as Map<String, Object?>;
    expect(data['confirm_id'], 'c-1');
    expect(data['approved'], isFalse);
  });

  test('emergencyStop emits computer.input.nack with scope escape', () async {
    final saved = await devices.saveDevice(
      name: 'Local',
      rawUrl: 'ws://127.0.0.1:8765/v1/session',
      token: '',
    );
    await session.connect(saved.value!);
    final t = created.single;
    await session.emergencyStop();

    final nack = t.sentText
        .map((s) => jsonDecode(s) as Map<String, Object?>)
        .lastWhere((e) => e['type'] == 'computer.input.nack');
    final data = nack['data'] as Map<String, Object?>;
    expect(data['scope'], 'escape');
    expect(data['released'], isEmpty);
  });

  test('disclosure gate blocks voice input and screen share before acceptance', () async {
    bridge.micGranted = true;
    bridge.shareStarted = true;
    expect(await session.startVoiceInput(), isFalse);
    expect(await session.startScreenShare(), isFalse);
  });

  test('HTTP 401 does not trigger reconnect loop', () async {
    final saved = await devices.saveDevice(
      name: 'Remote',
      rawUrl: 'wss://office.example.com/v1/session',
      token: token,
    );
    session = SessionRepository(
      deviceRepository: devices,
      conversationRepository: convos,
      settingsRepository: settings,
      platformBridge: bridge,
      transportFactory: () {
        final t = FakeTransport()
          ..connectError = const TransportException('Unauthorized', httpStatus: 401);
        created.add(t);
        return t;
      },
    );
    expect(await session.connect(saved.value!), isFalse);
    expect(session.snapshot.connectionState, FreefallConnectionState.error);
    expect(session.snapshot.reconnectAttempt, 0);
  });
}
