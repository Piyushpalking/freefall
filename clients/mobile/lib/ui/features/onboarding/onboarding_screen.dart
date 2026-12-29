import 'package:material_ui/material_ui.dart';

import '../../core/widgets.dart';

class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({
    super.key,
    required this.onAccept,
    required this.onOpenPairing,
  });

  final VoidCallback onAccept;
  final VoidCallback onOpenPairing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ResponsiveContentBox(
                maxWidth: 640,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 60,
                          height: 60,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            Icons.bolt_rounded,
                            size: 34,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Freefall Mobile',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Talk, share context, and safely approve actions on your paired Freefall engine.',
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                      ),
                      const SizedBox(height: 20),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Before you connect',
                                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                              const SizedBox(height: 12),
                              const _DisclosureRow(
                                icon: Icons.lock_outline_rounded,
                                text:
                                    'Tokens are stored only in OS secure storage (Android Keystore / iOS Keychain) and redacted from logs.',
                              ),
                              const SizedBox(height: 10),
                              const _DisclosureRow(
                                icon: Icons.shield_outlined,
                                text:
                                    'Dry Run is the default mode. Sensitive actions require explicit approval, and timeout always denies.',
                              ),
                              const SizedBox(height: 10),
                              const _DisclosureRow(
                                icon: Icons.visibility_outlined,
                                text:
                                    'Audio and screen frames are sent only when you press record or start sharing, to the engine you pair with.',
                              ),
                              const SizedBox(height: 10),
                              const _DisclosureRow(
                                icon: Icons.phone_iphone_rounded,
                                text:
                                    'Desktop input executes only on an authorized paired host. Mobile OS privacy protections are never bypassed.',
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: onAccept,
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('I Understand & Continue'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () {
                          onAccept();
                          onOpenPairing();
                        },
                        child: const Text('Accept & Pair an Engine Now'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DisclosureRow extends StatelessWidget {
  const _DisclosureRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: scheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4),
          ),
        ),
      ],
    );
  }
}
