import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/models/app_models.dart';
import 'theme.dart';

class ConnectionStatusPill extends StatelessWidget {
  const ConnectionStatusPill({
    super.key,
    required this.state,
    this.label,
    this.onTap,
  });

  final FreefallConnectionState state;
  final String? label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (Color color, String fallback) = switch (state) {
      FreefallConnectionState.connected => (
          FreefallTheme.connectedGreen,
          'Connected'
        ),
      FreefallConnectionState.connecting => (
          FreefallTheme.warningAmber,
          'Connecting'
        ),
      FreefallConnectionState.reconnecting => (
          FreefallTheme.warningAmber,
          'Reconnecting'
        ),
      FreefallConnectionState.error => (FreefallTheme.stopRed, 'Error'),
      FreefallConnectionState.disconnected => (
          Theme.of(context).colorScheme.outline,
          'Offline'
        ),
    };
    return Semantics(
      button: onTap != null,
      label: 'Connection status: ${label ?? fallback}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label ?? fallback,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EmergencyStopButton extends StatelessWidget {
  const EmergencyStopButton({
    super.key,
    required this.onPressed,
    this.compact = false,
  });

  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return IconButton.filled(
        onPressed: onPressed,
        tooltip: 'Emergency Stop',
        style: IconButton.styleFrom(
          backgroundColor: FreefallTheme.stopRed,
          foregroundColor: Colors.white,
        ),
        icon: const Icon(Icons.stop_circle_outlined),
      );
    }
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: FreefallTheme.stopRed,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
      icon: const Icon(Icons.stop_circle_rounded),
      label: const Text('Emergency Stop'),
    );
  }
}

class ConfirmActionBanner extends StatefulWidget {
  const ConfirmActionBanner({
    super.key,
    required this.title,
    required this.summary,
    required this.expiresAt,
    required this.onApprove,
    required this.onDeny,
    this.subtitle,
  });

  final String title;
  final String summary;
  final String? subtitle;
  final DateTime expiresAt;
  final VoidCallback onApprove;
  final VoidCallback onDeny;

  @override
  State<ConfirmActionBanner> createState() => _ConfirmActionBannerState();
}

class _ConfirmActionBannerState extends State<ConfirmActionBanner> {
  Timer? _timer;
  int _remainingSec = 60;

  @override
  void initState() {
    super.initState();
    _syncRemaining();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _syncRemaining();
    });
  }

  void _syncRemaining() {
    final diff = widget.expiresAt.difference(DateTime.now()).inSeconds;
    setState(() {
      _remainingSec = diff < 0 ? 0 : diff;
    });
  }

  @override
  void didUpdateWidget(covariant ConfirmActionBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expiresAt != widget.expiresAt) {
      _syncRemaining();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: FreefallTheme.warningAmber.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: FreefallTheme.warningAmber.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  color: FreefallTheme.warningAmber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                Text(
                  '${_remainingSec}s',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: FreefallTheme.warningAmber,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(widget.summary, style: Theme.of(context).textTheme.bodyMedium),
            if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.subtitle!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: widget.onDeny,
                  child: const Text('Deny'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: widget.onApprove,
                  child: const Text('Approve'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'No answer before timeout automatically denies this action.',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class ResponsiveContentBox extends StatelessWidget {
  const ResponsiveContentBox({
    super.key,
    required this.child,
    this.maxWidth = 820,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: scheme.primary.withValues(alpha: 0.75)),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                body,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
