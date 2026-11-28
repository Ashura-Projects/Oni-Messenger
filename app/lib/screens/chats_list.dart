import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/chats_store.dart';
import '../widgets/common.dart';
import 'chat_screen.dart';
import 'contacts.dart';
import 'groups.dart';

/// Liste des discussions (dernier message, non lus) ; bouton + : discussion, groupe, groupes publics.
class ChatsListScreen extends StatelessWidget {
  const ChatsListScreen({super.key});

  static void open(BuildContext context, Chat c) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chatId: c.id)));
  }

  Future<void> _new(BuildContext context) async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: kSurface,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.chat_outlined), title: const Text('Nouvelle discussion'), onTap: () => Navigator.pop(c, 0)),
          ListTile(leading: const Icon(Icons.group_add_outlined), title: const Text('Nouveau groupe'), onTap: () => Navigator.pop(c, 1)),
          ListTile(leading: const Icon(Icons.travel_explore), title: const Text('Groupes publics'), onTap: () => Navigator.pop(c, 2)),
        ]),
      ),
    );
    if (!context.mounted || choice == null) return;
    final nav = Navigator.of(context);
    switch (choice) {
      case 0:
        final u = await nav.push<dynamic>(MaterialPageRoute(builder: (_) => const PickContactScreen()));
        if (u != null && context.mounted) {
          final c = await context.read<ChatsStore>().openDirect(u.id as String);
          if (context.mounted) open(context, c);
        }
      case 1:
        nav.push(MaterialPageRoute(builder: (_) => const NewGroupScreen()));
      case 2:
        nav.push(MaterialPageRoute(builder: (_) => const PublicGroupsScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ChatsStore>();
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Image.asset('assets/logo_app.png', height: 32),
          const SizedBox(width: 10),
          const Text('Oni-Messenger', style: TextStyle(fontWeight: FontWeight.w800, color: kRed)),
        ]),
      ),
      floatingActionButton: FloatingActionButton(onPressed: () => _new(context), child: const Icon(Icons.edit)),
      body: RefreshIndicator(
        color: kRed,
        onRefresh: store.load,
        child: store.chats.isEmpty
            ? ListView(children: const [
                SizedBox(height: 160),
                Icon(Icons.forum_outlined, size: 64, color: kTextDim),
                SizedBox(height: 12),
                Text('Aucune discussion.\nTouchez ✎ pour écrire à un contact ou créer un groupe.', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)),
              ])
            : ListView.separated(
                itemCount: store.chats.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 76, color: kSurface2),
                itemBuilder: (c, i) {
                  final chat = store.chats[i];
                  final typing = store.someoneTyping(chat.id);
                  return ListTile(
                    leading: chat.isGroup
                        ? Avatar(url: chat.avatarUrl, name: chat.title, size: 50)
                        : (chat.otherUser != null ? Avatar.of(chat.otherUser!, size: 50) : Avatar(url: '', name: chat.title, size: 50)),
                    title: Row(children: [
                      Expanded(child: Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                      if (chat.isGroup) Icon(chat.isPublic ? Icons.public : Icons.lock, size: 14, color: kTextDim),
                    ]),
                    subtitle: Text(
                      typing ? 'écrit…' : store.preview(chat),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: typing ? kRed : kTextDim),
                    ),
                    trailing: chat.unread > 0
                        ? CircleAvatar(radius: 12, backgroundColor: kRed, child: Text('${chat.unread}', style: const TextStyle(fontSize: 12, color: Colors.white)))
                        : null,
                    onTap: () => open(context, chat),
                  );
                },
              ),
      ),
    );
  }
}
