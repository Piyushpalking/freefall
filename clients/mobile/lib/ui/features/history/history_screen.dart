import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/conversation_repository.dart';
import '../../core/widgets.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.conversations,
    required this.onSelectConversation,
  });

  final ConversationRepository conversations;
  final VoidCallback onSelectConversation;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String _query = '';

  Future<void> _rename(BuildContext context, String id, String current) async {
    final ctrl = TextEditingController(text: current);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename conversation'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated != null && updated.trim().isNotEmpty) {
      await widget.conversations.renameConversation(id, updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.conversations,
      builder: (context, _) {
        final items = widget.conversations.search(_query);
        final activeId = widget.conversations.activeConversationId;
        return ResponsiveContentBox(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Search conversations…',
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () async {
                      await widget.conversations.createConversation();
                      widget.onSelectConversation();
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('New'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: items.isEmpty
                    ? const EmptyStateCard(
                        icon: Icons.history_rounded,
                        title: 'No matching conversations',
                        body: 'Try a different search term or start a new conversation.',
                      )
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final convo = items[index];
                          final selected = convo.id == activeId;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              selected: selected,
                              leading: const Icon(Icons.chat_outlined),
                              title: Text(
                                convo.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${convo.messages.length} messages • '
                                '${convo.updatedAt.toLocal().toString().substring(0, 16)}',
                              ),
                              onTap: () async {
                                await widget.conversations
                                    .selectConversation(convo.id);
                                widget.onSelectConversation();
                              },
                              trailing: Wrap(
                                spacing: 2,
                                children: [
                                  IconButton(
                                    tooltip: 'Rename',
                                    icon: const Icon(Icons.edit_outlined, size: 18),
                                    onPressed: () => _rename(
                                      context,
                                      convo.id,
                                      convo.title,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 18,
                                    ),
                                    onPressed: () => widget.conversations
                                        .deleteConversation(convo.id),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
