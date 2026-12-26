// The list of the saved conversations: in the sidebar and, with "Delete all", in the settings.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../features/project/project_controller.dart';
import '../features/schematic/schematic_project.dart';
import '../features/start/start_panel.dart' show startVisibleProvider;
import 'conversation.dart';
import 'conversation_store.dart';
import '../widgets/outline_page.dart';

/// Shows the saved conversation [c] with the project it is about. Nothing happens if the user
/// wants to keep an unsaved project; if the file is gone, the conversation shows without it.
Future<void> openConversation(WidgetRef ref, SavedConversation c) async {
  final actions = ref.read(projectActionsProvider);
  final chat = ref.read(conversationProvider.notifier);
  final start = ref.read(startVisibleProvider.notifier);
  final path = c.project;
  if (path != null && path != ref.read(projectProvider).path) {
    if (await actions.openPath?.call(path) == null) return;
  }
  chat.show(c);
  start.hide();
}

/// Asks [question]; `true` if the user wants to delete.
Future<bool> _confirmDelete(BuildContext context, String question) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('chat.delete.dialog'),
        title: Text(question),
        content: Text(context.l10n.shellChatsDeleteFinal),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.projectUnsavedCancel),
          ),
          FilledButton(
            key: const Key('chat.delete.confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.shellChatDelete),
          ),
        ],
      ),
    ) ??
    false;

/// One saved conversation: its title and a button that deletes it.
class SavedConversationTile extends ConsumerWidget {
  const SavedConversationTile({
    super.key,
    required this.conversation,
    this.selected = false,
    this.onTap,
  });

  final SavedConversation conversation;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = conversation;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      selected: selected,
      title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
      trailing: IconButton(
        key: Key('chat.delete.${c.id}'),
        tooltip: l.shellChatDelete,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.delete_outline),
        onPressed: () async {
          final chats = ref.read(savedConversationsProvider.notifier);
          if (await _confirmDelete(
            context,
            l.shellChatDeleteQuestion(c.title),
          )) {
            chats.delete(c.id);
          }
        },
      ),
    );
  }
}

/// Settings: where conversations are stored, and deleting them.
class SavedConversationsCard extends ConsumerWidget {
  const SavedConversationsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final chats = ref.watch(savedConversationsProvider);
    return Card(
      key: const Key('settings.chats'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            OutlineHeading(l.shellChats, level: 2),
            const SizedBox(height: 8),
            Text(l.shellChatsHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (chats.isEmpty)
              Text(l.shellChatsNone)
            else ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final c in chats)
                      SavedConversationTile(conversation: c),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('settings.chats.deleteAll'),
                icon: const Icon(Icons.delete_outline),
                label: Text(l.shellChatsDeleteAll),
                onPressed: () async {
                  final all = ref.read(savedConversationsProvider.notifier);
                  if (await _confirmDelete(
                    context,
                    l.shellChatsDeleteAllQuestion(chats.length),
                  )) {
                    all.deleteAll();
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
