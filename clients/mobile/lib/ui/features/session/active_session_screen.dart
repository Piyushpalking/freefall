import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/session_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../domain/models/app_models.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class ActiveSessionScreen extends StatelessWidget {
  const ActiveSessionScreen({
    super.key,
    required this.session,
    required this.settings,
  });

  final SessionRepository session;
  final SettingsRepository settings;

  Future<void> _selectMode(BuildContext context, FreefallMode mode) async {
    if (mode == FreefallMode.drive && !settings.settings.driveConsentGranted) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enable Drive mode?'),
          content: const Text(
            'Drive mode lets the paired desktop Freefall host post real input after safety checks. '
            'Sensitive actions still ask for confirmation, and Emergency Stop halts immediately. '
            'Continue only if you explicitly authorize remote control.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Authorize'),
            ),
          ],
        ),
      );
      if (approved != true) return;
      await settings.update(
        (s) => s.copyWith(driveConsentGranted: true, preferredMode: mode),
      );
    } else {
      await settings.update((s) => s.copyWith(preferredMode: mode));
    }

    final device = session.activeDevice;
    if (device != null && session.snapshot.isConnected) {
      await session.connect(device, modeOverride: mode);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([session, settings]),
      builder: (context, _) {
        final snap = session.snapshot;
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: ListView(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Active Session',
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                        Text(
                          snap.isConnected
                              ? '${snap.brainVersion ?? 'Freefall'} • ${snap.statusLabel}'
                              : 'No active session',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  EmergencyStopButton(
                    onPressed: () => session.emergencyStop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (snap.pendingConfirm != null) ...[
                ConfirmActionBanner(
                  title: 'Action confirmation required',
                  summary: snap.pendingConfirm!.summary,
                  expiresAt: snap.pendingConfirm!.expiresAt,
                  onApprove: () => session.replyToConfirm(
                    snap.pendingConfirm!.confirmId,
                    approved: true,
                  ),
                  onDeny: () => session.replyToConfirm(
                    snap.pendingConfirm!.confirmId,
                    approved: false,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (snap.pendingDrive != null) ...[
                ConfirmActionBanner(
                  title: 'Drive control requested',
                  summary: snap.pendingDrive!.summary,
                  subtitle: snap.pendingDrive!.reason,
                  expiresAt: snap.pendingDrive!.expiresAt,
                  onApprove: () => session.replyToDrive(
                    snap.pendingDrive!.requestId,
                    approved: true,
                  ),
                  onDeny: () => session.replyToDrive(
                    snap.pendingDrive!.requestId,
                    approved: false,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Session Mode',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: FreefallMode.values.map((mode) {
                          final selected = snap.mode == mode;
                          return ChoiceChip(
                            label: Text(mode.label),
                            selected: selected,
                            onSelected: (_) => _selectMode(context, mode),
                          );
                        }).toList(growable: false),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        snap.mode.description,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tasks (${snap.tasks.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      if (snap.tasks.isEmpty)
                        const Text('No tasks reported in this session.')
                      else
                        for (final task in snap.tasks)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(task.title),
                            subtitle: Text('State: ${task.state}'),
                          ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Safety Gate Feed (${snap.safetyLog.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      if (snap.safetyLog.isEmpty)
                        const Text('No safety events yet.')
                      else
                        for (final entry in snap.safetyLog.take(15))
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              entry.outcome == 'block'
                                  ? Icons.block_rounded
                                  : entry.outcome == 'confirm'
                                      ? Icons.shield_outlined
                                      : Icons.verified_user_outlined,
                              size: 18,
                              color: entry.outcome == 'block'
                                  ? FreefallTheme.stopRed
                                  : entry.outcome == 'confirm'
                                      ? FreefallTheme.warningAmber
                                      : FreefallTheme.connectedGreen,
                            ),
                            title: Text(
                              entry.reason ?? entry.summary ?? 'Safety check',
                            ),
                            subtitle: Text(
                              'cmd ${entry.cmdId} • ${entry.outcome ?? 'checking'}'
                              '${entry.risk != null ? ' • risk ${entry.risk!.toStringAsFixed(2)}' : ''}',
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Action Previews (${snap.recentCommands.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      if (snap.recentCommands.isEmpty)
                        const Text('No commands received yet.')
                      else
                        for (final cmd in snap.recentCommands.take(12))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(
                              cmd,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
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
