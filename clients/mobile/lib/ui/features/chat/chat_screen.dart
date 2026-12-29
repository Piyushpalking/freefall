import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/conversation_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../data/services/platform_bridge_service.dart';
import '../../../domain/models/app_models.dart';
import '../../core/markdown_view.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversations,
    required this.session,
    required this.platformBridge,
    required this.onOpenPairing,
    required this.onOpenVoice,
  });

  final ConversationRepository conversations;
  final SessionRepository session;
  final PlatformBridgeService platformBridge;
  final VoidCallback onOpenPairing;
  final VoidCallback onOpenVoice;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _composerCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _composerCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send([String? override]) async {
    final text = (override ?? _composerCtrl.text).trim();
    if (text.isEmpty) return;
    if (override == null) {
      _composerCtrl.clear();
    }
    await widget.session.sendTextMessage(text);
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _copy(String text) {
    widget.platformBridge.copyToClipboard(text);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied to clipboard.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.conversations, widget.session]),
      builder: (context, _) {
        final convo = widget.conversations.activeConversation;
        final messages = convo?.messages ?? const <ChatMessage>[];
        final snap = widget.session.snapshot;
        final scheme = Theme.of(context).colorScheme;

        return Column(
          children: [
            if (snap.pendingConfirm != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: ConfirmActionBanner(
                  title: 'Confirmation required',
                  summary: snap.pendingConfirm!.summary,
                  expiresAt: snap.pendingConfirm!.expiresAt,
                  onApprove: () => widget.session.replyToConfirm(
                    snap.pendingConfirm!.confirmId,
                    approved: true,
                  ),
                  onDeny: () => widget.session.replyToConfirm(
                    snap.pendingConfirm!.confirmId,
                    approved: false,
                  ),
                ),
              ),
            Expanded(
              child: ResponsiveContentBox(
                child: messages.isEmpty
                    ? EmptyStateCard(
                        icon: Icons.chat_bubble_outline_rounded,
                        title: snap.isConnected
                            ? 'Connected to ${snap.activeDeviceName ?? 'Freefall'}'
                            : 'Connect to start chatting',
                        body: snap.isConnected
                            ? 'Mode: ${snap.mode.label}. Ask a question, start voice push-to-talk, or share your screen.'
                            : 'Pair with a Freefall Python engine running with --allow-remote and FREEFALL_MCP_TOKEN (or an SSH tunnel).',
                        actionLabel:
                            snap.isConnected ? null : 'Open Pairing',
                        onAction: snap.isConnected ? null : widget.onOpenPairing,
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final msg = messages[index];
                          return _MessageBubble(
                            message: msg,
                            onCopy: () => _copy(msg.text),
                            onCopyCode: _copy,
                            onRetry: msg.role == MessageRole.error && index > 0
                                ? () {
                                    final prev = messages[index - 1];
                                    if (prev.role == MessageRole.user) {
                                      _send(prev.text);
                                    }
                                  }
                                : null,
                          );
                        },
                      ),
              ),
            ),
            if (snap.isStreaming || snap.isSharingScreen)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                child: Row(
                  children: [
                    if (snap.isSharingScreen) ...[
                      const Icon(
                        Icons.screen_share_rounded,
                        size: 16,
                        color: FreefallTheme.stopRed,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Sharing screen (${snap.framesSent} frames)',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(width: 12),
                    ],
                    if (snap.isStreaming) ...[
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        snap.statusLabel,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => widget.session.emergencyStop(),
                      icon: const Icon(
                        Icons.stop_circle_outlined,
                        size: 16,
                        color: FreefallTheme.stopRed,
                      ),
                      label: const Text(
                        'Stop',
                        style: TextStyle(color: FreefallTheme.stopRed),
                      ),
                    ),
                  ],
                ),
              ),
            SafeArea(
              top: false,
              child: ResponsiveContentBox(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton.filledTonal(
                      onPressed: widget.onOpenVoice,
                      tooltip: 'Voice assistant',
                      icon: Icon(
                        snap.isRecordingAudio
                            ? Icons.graphic_eq_rounded
                            : Icons.mic_none_rounded,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _composerCtrl,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: snap.isConnected
                              ? 'Message Freefall…'
                              : 'Connect in Pairing first…',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (snap.isStreaming)
                      EmergencyStopButton(
                        compact: true,
                        onPressed: () => widget.session.emergencyStop(),
                      )
                    else
                      IconButton.filled(
                        onPressed: () => _send(),
                        tooltip: 'Send message',
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.onCopy,
    required this.onCopyCode,
    this.onRetry,
  });

  final ChatMessage message;
  final VoidCallback onCopy;
  final void Function(String code) onCopyCode;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isUser = message.role == MessageRole.user;
    final isError = message.role == MessageRole.error;
    final bg = isUser
        ? scheme.primaryContainer
        : isError
            ? FreefallTheme.stopRed.withValues(alpha: 0.12)
            : scheme.surfaceContainerLow;
    final fg = isUser
        ? scheme.onPrimaryContainer
        : isError
            ? FreefallTheme.stopRed
            : scheme.onSurface;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: isError
                ? Border.all(
                    color: FreefallTheme.stopRed.withValues(alpha: 0.5),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isUser)
                SelectableText(
                  message.text,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: fg, height: 1.4),
                )
              else
                MarkdownMessageView(
                  text: message.text,
                  textColor: fg,
                  onCopyCode: onCopyCode,
                ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.status == MessageStatus.streaming)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        'Streaming…',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                            ),
                      ),
                    )
                  else if (message.status == MessageStatus.stopped)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        'Stopped',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: FreefallTheme.warningAmber,
                            ),
                      ),
                    ),
                  InkWell(
                    onTap: onCopy,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.copy_rounded, size: 14),
                    ),
                  ),
                  if (onRetry != null) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: onRetry,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          'Retry',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
