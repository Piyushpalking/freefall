import 'package:material_ui/material_ui.dart';

import 'data/repositories/conversation_repository.dart';
import 'data/repositories/device_repository.dart';
import 'data/repositories/session_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/services/local_store_service.dart';
import 'data/services/platform_bridge_service.dart';
import 'data/services/websocket_transport.dart';
import 'domain/models/app_models.dart';
import 'ui/core/app_shell.dart';
import 'ui/core/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final platformBridge = MethodChannelPlatformBridge();
  final secureStorage = MethodChannelSecureStorage();
  final localStore = FileLocalStoreService(
    resolveDir: platformBridge.getAppDataDirectory,
  );

  final devices = DeviceRepository(
    localStore: localStore,
    secureStorage: secureStorage,
  );
  final conversations = ConversationRepository(localStore: localStore);
  final settings = SettingsRepository(localStore: localStore);
  final session = SessionRepository(
    deviceRepository: devices,
    conversationRepository: conversations,
    settingsRepository: settings,
    platformBridge: platformBridge,
    transportFactory: DartIoWebSocketTransport.new,
  );

  await Future.wait([
    devices.load(),
    conversations.load(),
    settings.load(),
  ]);
  final capabilities = await platformBridge.getCapabilities();

  runApp(
    FreefallMobileApp(
      devices: devices,
      conversations: conversations,
      settings: settings,
      session: session,
      platformBridge: platformBridge,
      capabilities: capabilities,
    ),
  );
}

class FreefallMobileApp extends StatelessWidget {
  const FreefallMobileApp({
    super.key,
    required this.devices,
    required this.conversations,
    required this.settings,
    required this.session,
    required this.platformBridge,
    required this.capabilities,
  });

  final DeviceRepository devices;
  final ConversationRepository conversations;
  final SettingsRepository settings;
  final SessionRepository session;
  final PlatformBridgeService platformBridge;
  final PlatformCapabilities capabilities;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final mode = switch (settings.settings.themePreference) {
          ThemePreference.light => ThemeMode.light,
          ThemePreference.dark => ThemeMode.dark,
          ThemePreference.system => ThemeMode.system,
        };
        return MaterialApp(
          title: 'Freefall',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: FreefallTheme.light(),
          darkTheme: FreefallTheme.dark(),
          home: FreefallAppShell(
            devices: devices,
            conversations: conversations,
            settings: settings,
            session: session,
            platformBridge: platformBridge,
            capabilities: capabilities,
          ),
        );
      },
    );
  }
}
