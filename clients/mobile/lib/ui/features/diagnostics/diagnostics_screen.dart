import 'package:material_ui/material_ui.dart';

import '../../../data/protocol/protocol_v1.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../data/services/platform_bridge_service.dart';
import '../../core/widgets.dart';

class DiagnosticsScreen extends StatelessWidget {
  const DiagnosticsScreen({
    super.key,
    required this.session,
    required this.platformBridge,
  });

  final SessionRepository session;
  final PlatformBridgeService platformBridge;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final snap = session.snapshot;
        final events = session.diagnostics.reversed.toList(growable: false);
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Connection Diagnostics',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      final report = session.buildRedactedDiagnosticReport();
                      platformBridge.copyToClipboard(report);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Redacted diagnostics copied.'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy Report'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      title: const Text('Connection state'),
                      trailing: Text(snap.connectionState.name),
                    ),
                    const Divider(height: 1),
                    const ListTile(
                      title: Text('Wire protocol'),
                      trailing: Text('v${ProtocolV1.version} (/v1/session)'),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      title: const Text('Handshake RTT'),
                      trailing: Text(
                        snap.lastRttMs != null ? '${snap.lastRttMs} ms' : 'n/a',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      title: const Text('Media counters'),
                      trailing: Text(
                        '${snap.framesSent} frames / ${snap.audioChunksSent} audio',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      title: const Text('Negotiated capabilities'),
                      subtitle: Text(
                        snap.negotiatedCapabilities.isEmpty
                            ? 'None yet'
                            : snap.negotiatedCapabilities.join(', '),
                      ),
                    ),
                    if (snap.lastError != null) ...[
                      const Divider(height: 1),
                      ListTile(
                        title: const Text('Last redacted error'),
                        subtitle: Text(snap.lastError!),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Event Log (${events.length}, tokens redacted)',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 8),
              if (events.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No events recorded yet.'),
                  ),
                )
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(
                      events.map((e) => e.formatLine()).join('\n'),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.45,
                      ),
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
