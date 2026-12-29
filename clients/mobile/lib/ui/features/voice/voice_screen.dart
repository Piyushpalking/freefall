import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/session_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class VoiceScreen extends StatelessWidget {
  const VoiceScreen({
    super.key,
    required this.session,
    required this.settings,
  });

  final SessionRepository session;
  final SettingsRepository settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session, settings]),
      builder: (context, _) {
        final snap = session.snapshot;
        final scheme = Theme.of(context).colorScheme;
        final recording = snap.isRecordingAudio;

        return ResponsiveContentBox(
          maxWidth: 560,
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                width: recording ? 164 : 136,
                height: recording ? 164 : 136,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: recording
                      ? FreefallTheme.stopRed.withValues(alpha: 0.16)
                      : scheme.primaryContainer,
                  border: Border.all(
                    color: recording ? FreefallTheme.stopRed : scheme.primary,
                    width: recording ? 3 : 1.5,
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (recording) {
                        session.finishVoiceInput();
                      } else {
                        session.startVoiceInput();
                      }
                    },
                    child: Icon(
                      recording ? Icons.stop_rounded : Icons.mic_rounded,
                      size: 56,
                      color: recording
                          ? FreefallTheme.stopRed
                          : scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                recording ? 'Listening… Tap to send' : 'Push to Talk',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                recording
                    ? 'Streaming PCM16 24 kHz mono audio (${snap.audioChunksSent} chunks sent).'
                    : snap.isConnected
                        ? 'STT on engine: ${snap.stt ?? 'configured on host'}'
                            '${snap.voiceLocal ? ' (local)' : ''}'
                        : 'Connect to a Freefall engine in Pairing to stream voice.',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              if (snap.isPlayingAudio)
                Chip(
                  avatar: const Icon(Icons.volume_up_rounded, size: 18),
                  label: const Text('Playing voice response…'),
                ),
              if (snap.speechFallbackAvailable) ...[
                const SizedBox(height: 12),
                Card(
                  color: FreefallTheme.warningAmber.withValues(alpha: 0.1),
                  child: const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'The engine signaled speech_fallback (server STT unavailable). '
                      'Type your request in Chat or configure STT on the host.',
                    ),
                  ),
                ),
              ],
              if (snap.lastError != null) ...[
                const SizedBox(height: 12),
                Text(
                  snap.lastError!,
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: FreefallTheme.stopRed),
                ),
              ],
              const SizedBox(height: 24),
              if (recording)
                OutlinedButton.icon(
                  onPressed: () => session.cancelVoiceInput(),
                  icon: const Icon(Icons.close_rounded),
                  label: const Text('Cancel Recording'),
                ),
              const Spacer(),
              Card(
                child: SwitchListTile(
                  title: const Text('Play spoken replies (voice_out)'),
                  subtitle: const Text(
                    'Streams PCM16 24 kHz audio replies when the brain provides them.',
                  ),
                  value: settings.settings.voicePlaybackEnabled,
                  onChanged: (val) => settings.update(
                    (s) => s.copyWith(voicePlaybackEnabled: val),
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
