import 'dart:convert';
import 'dart:io';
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

String _repoRoot() {
  final cwd = Directory.current.path;
  if (cwd.endsWith('/clients/mobile')) {
    return Directory.current.parent.parent.path;
  }
  return cwd;
}

class _TestBridge implements PlatformBridgeService {
  @override
  Stream<String> get audioInterruptionStream => const Stream.empty();
  @override
  Stream<Uint8List> get audioInStream => const Stream.empty();
  @override
  Stream<CapturedScreenFrame> get screenFrameStream => const Stream.empty();
  @override
  Future<void> copyToClipboard(String text) async {}
  @override
  Future<String?> getAppDataDirectory() async => null;
  @override
  Future<PlatformCapabilities> getCapabilities() async =>
      PlatformCapabilities.fallback;
  @override
  Future<PermissionSnapshot> getPermissionStatus() async =>
      const PermissionSnapshot();
  @override
  Future<void> openAccessibilitySettings() async {}
  @override
  Future<void> openAppSettings() async {}
  @override
  Future<void> playVoiceOutChunk(Uint8List pcm16) async {}
  @override
  Future<String?> readClipboard() async => null;
  @override
  Future<bool> requestMicrophonePermission() async => false;
  @override
  Future<bool> requestNotificationPermission() async => false;
  @override
  Future<List<Map<String, Object?>>> snapshotAccessibilityElements() async =>
      const [];
  @override
  Future<bool> startAudioRecording({int sampleRateHz = 24000}) async => false;
  @override
  Future<bool> startScreenShare({
    double fps = 1.0,
    int maxWidth = 1080,
    int jpegQuality = 65,
  }) async =>
      false;
  @override
  Future<void> stopAudioRecording() async {}
  @override
  Future<void> stopScreenShare() async {}
  @override
  Future<void> stopVoiceOut() async {}
}

void main() {
  final root = _repoRoot();
  final pythonBin = '$root/.venv/bin/python';
  final fakeBrainScript = '$root/clients/scripts/fake_brain.py';

  test('connects over real WebSocket to Freefall Python brain (fake_brain.py)', () async {
    if (!File(pythonBin).existsSync() || !File(fakeBrainScript).existsSync()) {
      markTestSkipped('Repo Python .venv or fake_brain.py not found.');
      return;
    }

    final tmpDir = await Directory.systemTemp.createTemp('freefall_mobile_int_');
    final proc = await Process.start(
      pythonBin,
      [fakeBrainScript, '--data-dir', tmpDir.path],
    );
    try {
      final line = await proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((l) => l.startsWith('PORT '))
          .timeout(const Duration(seconds: 10));
      final port = int.parse(line.split(' ')[1].trim());

      final store = InMemoryLocalStoreService();
      final secure = InMemorySecureStorage();
      final devices = DeviceRepository(localStore: store, secureStorage: secure);
      final convos = ConversationRepository(localStore: store);
      final settings = SettingsRepository(localStore: store);
      final bridge = _TestBridge();
      await Future.wait([devices.load(), convos.load(), settings.load()]);
      await settings.acceptDisclosure();

      final session = SessionRepository(
        deviceRepository: devices,
        conversationRepository: convos,
        settingsRepository: settings,
        platformBridge: bridge,
        transportFactory: DartIoWebSocketTransport.new,
      );

      final device = (await devices.saveDevice(
        name: 'Real Brain Loopback',
        rawUrl: 'ws://127.0.0.1:$port/v1/session',
        token: '',
      ))
          .value!;

      final connected = await session.connect(device);
      expect(connected, isTrue, reason: session.snapshot.lastError);
      expect(session.snapshot.brainVersion, startsWith('freefall/'));
      expect(session.snapshot.provider, 'fake:demo');

      expect(await session.sendTextMessage('show me a dry run'), isTrue);
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (session.snapshot.tasks.isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        session.snapshot.tasks,
        isNotEmpty,
        reason: 'lastError=${session.snapshot.lastError} status=${session.snapshot.statusLabel}',
      );

      await session.emergencyStop();
      expect(session.snapshot.statusLabel, 'Stopped');

      await session.disconnect();
      session.dispose();
    } finally {
      proc.stdin.close();
      proc.kill();
      await proc.exitCode;
      if (tmpDir.existsSync()) {
        await tmpDir.delete(recursive: true);
      }
    }
  });

  test('enforces real Authorization: Bearer auth against freefall.server.serve', () async {
    if (!File(pythonBin).existsSync()) {
      markTestSkipped('Repo Python .venv not found.');
      return;
    }

    const token = 't0k3n-Qx9Lm4Tz7Wq2Zr8Vb5Nc1Kd6Ae3Hf';
    const script = '''
import asyncio, socket, sys
from pathlib import Path
import freefall.server as server
from freefall.config import Config
from tempfile import TemporaryDirectory

async def main():
    with TemporaryDirectory() as tmp:
        p = Path(tmp) / "control.sock"
        server.socket_path = lambda port: p
        server.take_owner_token = lambda: None
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
        s.close()
        ready = asyncio.Event()
        task = asyncio.create_task(
            server.serve("0.0.0.0", port, Config(provider="fake", decider="fake", stt="fake:search"), on_listening=ready.set, allow_remote=True)
        )
        await ready.wait()
        print(f"PORT {port}", flush=True)
        await asyncio.get_running_loop().run_in_executor(None, sys.stdin.read)
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass

asyncio.run(main())
''';
    final proc = await Process.start(
      pythonBin,
      ['-c', script],
      environment: {'FREEFALL_MCP_TOKEN': token},
    );
    try {
      final line = await proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((l) => l.startsWith('PORT '))
          .timeout(const Duration(seconds: 10));
      final port = int.parse(line.split(' ')[1].trim());
      final uri = Uri.parse('ws://127.0.0.1:$port/v1/session');

      final badTransport = DartIoWebSocketTransport();
      await expectLater(
        () => badTransport.connect(
          uri,
          headers: const {
            'Authorization': 'Bearer wrong-token-value-1234567890123456',
          },
          timeout: const Duration(seconds: 5),
        ),
        throwsA(
          isA<TransportException>().having((e) => e.httpStatus, 'httpStatus', 401),
        ),
      );
      await badTransport.dispose();

      final store = InMemoryLocalStoreService();
      final secure = InMemorySecureStorage();
      final devices = DeviceRepository(localStore: store, secureStorage: secure);
      final convos = ConversationRepository(localStore: store);
      final settings = SettingsRepository(localStore: store);
      await Future.wait([devices.load(), convos.load(), settings.load()]);
      final session = SessionRepository(
        deviceRepository: devices,
        conversationRepository: convos,
        settingsRepository: settings,
        platformBridge: _TestBridge(),
        transportFactory: DartIoWebSocketTransport.new,
      );
      final device = (await devices.saveDevice(
        name: 'Remote Auth Test',
        rawUrl: 'ws://127.0.0.1:$port/v1/session',
        token: token,
      ))
          .value!;
      expect(await session.connect(device), isTrue, reason: session.snapshot.lastError);
      expect(session.snapshot.brainVersion, startsWith('freefall/'));
      expect(session.buildRedactedDiagnosticReport(), isNot(contains(token)));
      await session.disconnect();
      session.dispose();
    } finally {
      proc.stdin.close();
      proc.kill();
      await proc.exitCode;
    }
  });
}
