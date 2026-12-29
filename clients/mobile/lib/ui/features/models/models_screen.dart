import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/session_repository.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class ModelsScreen extends StatelessWidget {
  const ModelsScreen({super.key, required this.session});

  final SessionRepository session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final snap = session.snapshot;
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Text(
                'Models & Engine Configuration',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                'Reported live by the connected Freefall Python brain via session.created.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 16),
              if (snap.missingKeyEnv != null)
                Card(
                  color: FreefallTheme.warningAmber.withValues(alpha: 0.12),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    leading: const Icon(
                      Icons.key_off_rounded,
                      color: FreefallTheme.warningAmber,
                    ),
                    title: const Text('Missing API key on host engine'),
                    subtitle: Text(
                      'Set environment variable ${snap.missingKeyEnv} on the host running Freefall.',
                    ),
                  ),
                ),
              Card(
                child: Column(
                  children: [
                    _InfoTile(
                      label: 'Engine Version',
                      value: snap.brainVersion ?? 'Not connected',
                    ),
                    const Divider(height: 1),
                    _InfoTile(
                      label: 'Active Provider / Model',
                      value: snap.provider ?? 'Not connected',
                    ),
                    const Divider(height: 1),
                    _InfoTile(
                      label: 'Decision Model',
                      value: snap.decider ?? 'Not connected',
                    ),
                    const Divider(height: 1),
                    _InfoTile(
                      label: 'Speech-to-Text (STT)',
                      value: snap.stt ?? 'Not connected',
                    ),
                    const Divider(height: 1),
                    _InfoTile(
                      label: 'Voice stays local?',
                      value: snap.isConnected
                          ? (snap.voiceLocal ? 'Yes' : 'No (cloud STT configured)')
                          : 'Unknown',
                    ),
                    const Divider(height: 1),
                    _InfoTile(
                      label: 'Screen stays local?',
                      value: snap.isConnected
                          ? (snap.screenLocal
                              ? 'Yes'
                              : 'No (cloud model configured)')
                          : 'Unknown',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Why API keys are not edited on mobile',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'By design in Freefall SECURITY.md, provider API keys stay in '
                        'environment variables or the login Keychain on the engine host. '
                        'Protocol v1 intentionally does not allow remote clients to read or '
                        'overwrite host provider keys. Supported host providers include OpenAI, '
                        'Anthropic, Google Gemini, OpenRouter, DeepSeek, Ollama, LM Studio, and vLLM.',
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

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
        ),
      ),
    );
  }
}
