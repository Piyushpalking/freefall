import 'package:material_ui/material_ui.dart';

import '../../data/repositories/conversation_repository.dart';
import '../../data/repositories/device_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/services/platform_bridge_service.dart';
import '../../domain/models/app_models.dart';
import '../features/chat/chat_screen.dart';
import '../features/diagnostics/diagnostics_screen.dart';
import '../features/history/history_screen.dart';
import '../features/models/models_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/pairing/pairing_screen.dart';
import '../features/screen_share/screen_share_screen.dart';
import '../features/session/active_session_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/voice/voice_screen.dart';
import 'widgets.dart';

enum AppTab {
  chat('Chat', Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
  voice('Voice', Icons.mic_none_rounded, Icons.mic_rounded),
  session('Session', Icons.shield_outlined, Icons.shield_rounded),
  pairing('Pair', Icons.link_rounded, Icons.link_rounded),
  settings('Settings', Icons.settings_outlined, Icons.settings_rounded);

  const AppTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class FreefallAppShell extends StatefulWidget {
  const FreefallAppShell({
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
  State<FreefallAppShell> createState() => _FreefallAppShellState();
}

class _FreefallAppShellState extends State<FreefallAppShell> {
  static const double largeScreenMinWidth = 600.0;

  AppTab _tab = AppTab.chat;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onPause: () {
        // Stop mic capture when backgrounded; MediaProjection runs as a foreground service.
        if (widget.session.snapshot.isRecordingAudio) {
          widget.session.cancelVoiceInput();
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _pushPage(BuildContext context, String title, Widget body) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(child: body),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return switch (_tab) {
      AppTab.chat => ChatScreen(
          conversations: widget.conversations,
          session: widget.session,
          platformBridge: widget.platformBridge,
          onOpenPairing: () => setState(() => _tab = AppTab.pairing),
          onOpenVoice: () => setState(() => _tab = AppTab.voice),
        ),
      AppTab.voice => VoiceScreen(
          session: widget.session,
          settings: widget.settings,
        ),
      AppTab.session => ActiveSessionScreen(
          session: widget.session,
          settings: widget.settings,
        ),
      AppTab.pairing => PairingScreen(
          devices: widget.devices,
          session: widget.session,
          platformBridge: widget.platformBridge,
        ),
      AppTab.settings => SettingsScreen(
          settings: widget.settings,
          devices: widget.devices,
          conversations: widget.conversations,
          session: widget.session,
          platformBridge: widget.platformBridge,
          capabilities: widget.capabilities,
          onOpenDiagnostics: () => _pushPage(
            context,
            'Diagnostics',
            DiagnosticsScreen(
              session: widget.session,
              platformBridge: widget.platformBridge,
            ),
          ),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.settings, widget.session]),
      builder: (context, _) {
        if (!widget.settings.settings.disclosureAccepted) {
          return OnboardingScreen(
            onAccept: () => widget.settings.acceptDisclosure(),
            onOpenPairing: () => setState(() => _tab = AppTab.pairing),
          );
        }

        final snap = widget.session.snapshot;
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth > largeScreenMinWidth;
            final body = _buildBody(context);

            final appBar = AppBar(
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: Text(
                      'Freefall',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConnectionStatusPill(
                    state: snap.connectionState,
                    onTap: () => setState(() => _tab = AppTab.pairing),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Screen Sharing',
                  icon: Icon(
                    snap.isSharingScreen
                        ? Icons.screen_share_rounded
                        : Icons.screen_share_outlined,
                  ),
                  onPressed: () => _pushPage(
                    context,
                    'Screen Sharing',
                    ScreenShareScreen(
                      session: widget.session,
                      settings: widget.settings,
                      capabilities: widget.capabilities,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Conversation History',
                  icon: const Icon(Icons.history_rounded),
                  onPressed: () => _pushPage(
                    context,
                    'History',
                    HistoryScreen(
                      conversations: widget.conversations,
                      onSelectConversation: () {
                        Navigator.of(context).pop();
                        setState(() => _tab = AppTab.chat);
                      },
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (value) {
                    switch (value) {
                      case 'models':
                        _pushPage(
                          context,
                          'Models & Engine',
                          ModelsScreen(session: widget.session),
                        );
                      case 'diagnostics':
                        _pushPage(
                          context,
                          'Diagnostics',
                          DiagnosticsScreen(
                            session: widget.session,
                            platformBridge: widget.platformBridge,
                          ),
                        );
                      case 'new_chat':
                        widget.conversations.createConversation();
                        setState(() => _tab = AppTab.chat);
                      case 'stop':
                        widget.session.emergencyStop();
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'new_chat',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.add_comment_outlined),
                        title: Text('New conversation'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'models',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.memory_rounded),
                        title: Text('Models & Engine'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'diagnostics',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.monitor_heart_outlined),
                        title: Text('Diagnostics'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'stop',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.stop_circle_outlined),
                        title: Text('Emergency Stop'),
                      ),
                    ),
                  ],
                ),
              ],
            );

            if (isWide) {
              return Scaffold(
                appBar: appBar,
                body: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _tab.index,
                      labelType: NavigationRailLabelType.all,
                      onDestinationSelected: (idx) =>
                          setState(() => _tab = AppTab.values[idx]),
                      destinations: AppTab.values
                          .map(
                            (t) => NavigationRailDestination(
                              icon: Icon(t.icon),
                              selectedIcon: Icon(t.selectedIcon),
                              label: Text(t.label),
                            ),
                          )
                          .toList(growable: false),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: body),
                  ],
                ),
              );
            }

            return Scaffold(
              appBar: appBar,
              body: body,
              bottomNavigationBar: NavigationBar(
                selectedIndex: _tab.index,
                onDestinationSelected: (idx) =>
                    setState(() => _tab = AppTab.values[idx]),
                destinations: AppTab.values
                    .map(
                      (t) => NavigationDestination(
                        icon: Icon(t.icon),
                        selectedIcon: Icon(t.selectedIcon),
                        label: t.label,
                      ),
                    )
                    .toList(growable: false),
              ),
            );
          },
        );
      },
    );
  }
}
