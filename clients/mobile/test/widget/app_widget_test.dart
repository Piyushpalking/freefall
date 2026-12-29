import 'dart:async';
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
import 'package:freefall_mobile/main.dart';
import 'package:freefall_mobile/ui/core/markdown_view.dart';
import 'package:freefall_mobile/ui/core/widgets.dart';
import 'package:material_ui/material_ui.dart';

class _WidgetBridge implements PlatformBridgeService {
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

Future<Widget> _buildTestApp({bool accepted = false}) async {
  final store = InMemoryLocalStoreService();
  final secure = InMemorySecureStorage();
  final devices = DeviceRepository(localStore: store, secureStorage: secure);
  final convos = ConversationRepository(localStore: store);
  final settings = SettingsRepository(localStore: store);
  final bridge = _WidgetBridge();
  await Future.wait([devices.load(), convos.load(), settings.load()]);
  if (accepted) {
    await settings.acceptDisclosure();
  }
  final session = SessionRepository(
    deviceRepository: devices,
    conversationRepository: convos,
    settingsRepository: settings,
    platformBridge: bridge,
    transportFactory: DartIoWebSocketTransport.new,
  );
  return FreefallMobileApp(
    devices: devices,
    conversations: convos,
    settings: settings,
    session: session,
    platformBridge: bridge,
    capabilities: const PlatformCapabilities(
      platformName: 'Android Test',
      screenShareSupported: true,
      screenShareNote: 'MediaProjection available',
      accessibilitySupported: true,
      accessibilityNote: 'Optional opt-in',
      inputInjectionSupported: false,
      inputInjectionNote: 'Paired host only',
      voicePlaybackSupported: true,
      secureStorageLabel: 'Android Keystore',
    ),
  );
}

void main() {
  testWidgets('onboarding disclosure gate transitions to chat shell', (tester) async {
    final app = await _buildTestApp(accepted: false);
    await tester.pumpWidget(app);
    expect(find.text('Before you connect'), findsOneWidget);

    await tester.tap(find.text('I Understand & Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to start chatting'), findsOneWidget);
  });

  testWidgets('uses NavigationBar on phone and NavigationRail on tablet', (tester) async {
    final app = await _buildTestApp(accepted: true);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    tester.view.physicalSize = const Size(1024, 768);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('pairing screen validates non-loopback ws:// error', (tester) async {
    final app = await _buildTestApp(accepted: true);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();

    final listScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('pairing_name_field')),
      300,
      scrollable: listScrollable,
    );
    await tester.enterText(
      find.byKey(const Key('pairing_name_field')),
      'LAN Engine',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('pairing_url_field')),
      300,
      scrollable: listScrollable,
    );
    await tester.enterText(
      find.byKey(const Key('pairing_url_field')),
      'ws://192.168.1.50:8765/v1/session',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('pairing_save_button')),
      300,
      scrollable: listScrollable,
    );
    await tester.tap(find.byKey(const Key('pairing_save_button')));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.textContaining('Non-loopback ws:// is blocked'),
      -300,
      scrollable: listScrollable,
    );
    expect(find.textContaining('Non-loopback ws:// is blocked'), findsOneWidget);
  });

  testWidgets('MarkdownMessageView renders code block with copy button', (tester) async {
    String? copied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownMessageView(
            text: '# Title\n- item one\n```python\nprint("hi")\n```',
            onCopyCode: (code) => copied = code,
          ),
        ),
      ),
    );
    expect(find.text('python'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy code'));
    expect(copied, 'print("hi")');
  });

  testWidgets('ConfirmActionBanner invokes deny and approve callbacks', (tester) async {
    bool? decision;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConfirmActionBanner(
            title: 'Confirm',
            summary: 'Send message?',
            expiresAt: DateTime.now().add(const Duration(seconds: 30)),
            onApprove: () => decision = true,
            onDeny: () => decision = false,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Deny'));
    expect(decision, isFalse);
    await tester.tap(find.text('Approve'));
    expect(decision, isTrue);
  });
}
