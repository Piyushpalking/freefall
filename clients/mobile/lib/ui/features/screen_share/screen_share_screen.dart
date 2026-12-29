import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/session_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../domain/models/app_models.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class ScreenShareScreen extends StatelessWidget {
  const ScreenShareScreen({
    super.key,
    required this.session,
    required this.settings,
    required this.capabilities,
  });

  final SessionRepository session;
  final SettingsRepository settings;
  final PlatformCapabilities capabilities;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session, settings]),
      builder: (context, _) {
        final snap = session.snapshot;
        final cfg = settings.settings;
        final sharing = snap.isSharingScreen;

        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Text(
                'Screen Sharing',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                capabilities.screenShareNote,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 16),
              Card(
                color: sharing
                    ? FreefallTheme.stopRed.withValues(alpha: 0.08)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            sharing
                                ? Icons.screen_share_rounded
                                : Icons.stop_screen_share_outlined,
                            size: 28,
                            color: sharing ? FreefallTheme.stopRed : null,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sharing
                                      ? 'Screen sharing active'
                                      : 'Not sharing',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '${snap.framesSent} JPEG frames sent this session',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (capabilities.screenShareSupported)
                        sharing
                            ? FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: FreefallTheme.stopRed,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () => session.stopScreenShare(),
                                icon: const Icon(Icons.stop_rounded),
                                label: const Text('Stop Screen Sharing'),
                              )
                            : FilledButton.icon(
                                onPressed: () => session.startScreenShare(),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: const Text(
                                  'Start Screen Sharing (MediaProjection)',
                                ),
                              )
                      else
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: FreefallTheme.warningAmber
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'iOS ReplayKit Broadcast Upload Extension is scaffolded in '
                            'ios/BroadcastExtension/SampleHandler.swift. Wire the target '
                            'and App Group in Xcode on macOS to enable live broadcasting.',
                          ),
                        ),
                      if (snap.lastError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          snap.lastError!,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: FreefallTheme.stopRed),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bandwidth & Battery Controls',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 12),
                      Text('Frame rate: ${cfg.screenShareFps.toStringAsFixed(2)} fps'),
                      Slider(
                        min: 0.25,
                        max: 3.0,
                        divisions: 11,
                        value: cfg.screenShareFps,
                        onChanged: (v) => settings.update(
                          (s) => s.copyWith(screenShareFps: v),
                        ),
                      ),
                      Text('JPEG quality: ${cfg.screenShareJpegQuality}%'),
                      Slider(
                        min: 30,
                        max: 90,
                        divisions: 12,
                        value: cfg.screenShareJpegQuality.toDouble(),
                        onChanged: (v) => settings.update(
                          (s) => s.copyWith(screenShareJpegQuality: v.round()),
                        ),
                      ),
                      Text('Max width: ${cfg.screenShareMaxWidth} px'),
                      Slider(
                        min: 480,
                        max: 1920,
                        divisions: 12,
                        value: cfg.screenShareMaxWidth.toDouble(),
                        onChanged: (v) => settings.update(
                          (s) => s.copyWith(screenShareMaxWidth: v.round()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.privacy_tip_outlined, size: 18),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Avoid opening password managers or banking apps while sharing. '
                          'Android always displays a system indicator and Stop button while MediaProjection runs.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
