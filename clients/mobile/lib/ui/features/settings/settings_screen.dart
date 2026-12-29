import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/conversation_repository.dart';
import '../../../data/repositories/device_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/platform_bridge_service.dart';
import '../../../domain/models/app_models.dart';
import '../../core/widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.devices,
    required this.conversations,
    required this.session,
    required this.platformBridge,
    required this.capabilities,
    required this.onOpenDiagnostics,
  });

  final SettingsRepository settings;
  final DeviceRepository devices;
  final ConversationRepository conversations;
  final SessionRepository session;
  final PlatformBridgeService platformBridge;
  final PlatformCapabilities capabilities;
  final VoidCallback onOpenDiagnostics;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  PermissionSnapshot _perms = const PermissionSnapshot();

  @override
  void initState() {
    super.initState();
    _refreshPermissions();
  }

  Future<void> _refreshPermissions() async {
    final perms = await widget.platformBridge.getPermissionStatus();
    if (mounted) {
      setState(() => _perms = perms);
    }
  }

  Future<void> _toggleAccessibility(bool value) async {
    if (value) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Optional Accessibility Context'),
          content: const Text(
            'When enabled, Freefall reads a read-only snapshot of on-screen labels '
            'only during an active session. Password and sensitive fields are strictly '
            'excluded and never transmitted. You must also enable the service manually '
            'in Android Accessibility Settings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('I Consent'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await widget.settings.update((s) => s.copyWith(accessibilityOptIn: true));
      await widget.platformBridge.openAccessibilitySettings();
    } else {
      await widget.settings.update((s) => s.copyWith(accessibilityOptIn: false));
    }
    await _refreshPermissions();
  }

  Future<void> _clearAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all local data?'),
        content: const Text(
          'This disconnects the session, deletes stored bearer tokens from OS secure '
          'storage, clears saved engines, conversations, and preferences.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear Data'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.session.disconnect(clearDevice: true);
    await widget.devices.clearAll();
    await widget.conversations.clearAll();
    await widget.settings.resetAll();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final cfg = widget.settings.settings;
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Text(
                'Settings',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.palette_outlined),
                      title: const Text('Theme'),
                      trailing: DropdownButton<ThemePreference>(
                        value: cfg.themePreference,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(
                            value: ThemePreference.system,
                            child: Text('System'),
                          ),
                          DropdownMenuItem(
                            value: ThemePreference.light,
                            child: Text('Light'),
                          ),
                          DropdownMenuItem(
                            value: ThemePreference.dark,
                            child: Text('Dark'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            widget.settings.update(
                              (s) => s.copyWith(themePreference: v),
                            );
                          }
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.language_rounded),
                      title: const Text('Preferred language'),
                      trailing: DropdownButton<String>(
                        value: cfg.languageCode,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 'en', child: Text('English')),
                          DropdownMenuItem(value: 'es', child: Text('Español')),
                          DropdownMenuItem(value: 'fr', child: Text('Français')),
                          DropdownMenuItem(value: 'de', child: Text('Deutsch')),
                          DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                          DropdownMenuItem(value: 'ja', child: Text('日本語')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            widget.settings
                                .update((s) => s.copyWith(languageCode: v));
                          }
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.volume_up_outlined),
                      title: const Text('Voice reply playback'),
                      value: cfg.voicePlaybackEnabled,
                      onChanged: (v) => widget.settings
                          .update((s) => s.copyWith(voicePlaybackEnabled: v)),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.sync_rounded),
                      title: const Text('Auto-reconnect on network drop'),
                      value: cfg.autoReconnect,
                      onChanged: (v) => widget.settings
                          .update((s) => s.copyWith(autoReconnect: v)),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.timer_outlined),
                      title: const Text('Idle session timeout'),
                      subtitle: Text('${cfg.idleTimeoutMinutes} minutes'),
                      trailing: SizedBox(
                        width: 140,
                        child: Slider(
                          min: 5,
                          max: 120,
                          divisions: 23,
                          value: cfg.idleTimeoutMinutes.toDouble().clamp(5, 120),
                          onChanged: (v) => widget.settings.update(
                            (s) => s.copyWith(idleTimeoutMinutes: v.round()),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.mic_outlined),
                      title: const Text('Microphone permission'),
                      subtitle: Text(
                        _perms.microphoneGranted ? 'Granted' : 'Not granted',
                      ),
                      trailing: OutlinedButton(
                        onPressed: () async {
                          await widget.platformBridge
                              .requestMicrophonePermission();
                          await _refreshPermissions();
                        },
                        child: const Text('Request'),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.notifications_outlined),
                      title: const Text('Notifications permission'),
                      subtitle: Text(
                        _perms.notificationsGranted
                            ? 'Granted'
                            : 'Used for MediaProjection foreground controls',
                      ),
                      trailing: OutlinedButton(
                        onPressed: () async {
                          await widget.platformBridge
                              .requestNotificationPermission();
                          await _refreshPermissions();
                        },
                        child: const Text('Request'),
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.accessibility_new_rounded),
                      title: const Text('Optional Accessibility Context'),
                      subtitle: Text(widget.capabilities.accessibilityNote),
                      value: cfg.accessibilityOptIn,
                      onChanged: widget.capabilities.accessibilitySupported
                          ? _toggleAccessibility
                          : null,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.lock_outline_rounded),
                      title: const Text('Credential storage'),
                      subtitle: Text(widget.capabilities.secureStorageLabel),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.settings_applications_outlined),
                      title: const Text('Open OS App Settings'),
                      onTap: () => widget.platformBridge.openAppSettings(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.monitor_heart_outlined),
                      title: const Text('Connection Diagnostics'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: widget.onOpenDiagnostics,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.delete_forever_outlined),
                      title: const Text('Clear all local data & tokens'),
                      onTap: _clearAllData,
                    ),
                    const Divider(height: 1),
                    const ListTile(
                      leading: Icon(Icons.info_outline_rounded),
                      title: Text('About Freefall Mobile'),
                      subtitle: Text(
                        'Version 1.0.0 • Protocol v1 • MIT License\n'
                        'Zero remote telemetry. Connects only to your paired Freefall engine.',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
