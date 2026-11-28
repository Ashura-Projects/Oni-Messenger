import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/chats_store.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'chats_list.dart';
import 'contacts.dart';
import 'profile.dart';

/// Nouveau groupe : nom, description, public ou privé, membres.
class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});
  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  bool _public = false;
  final Set<String> _picked = {};
  List<User> _contacts = [];

  @override
  void initState() {
    super.initState();
    fetchContacts(context.read<Session>()).then((c) => setState(() => _contacts = c)).catchError((_) {});
  }

  Future<void> _create() async {
    final store = context.read<ChatsStore>();
    late Chat c;
    final ok = await guard(context, () async => c = await store.createGroup(_title.text, _desc.text, _public, _picked.toList()));
    if (ok && mounted) {
      Navigator.pop(context);
      ChatsListScreen.open(context, c);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nouveau groupe')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.check), label: const Text('Créer')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        TextField(controller: _title, decoration: const InputDecoration(hintText: 'Nom du groupe')),
        const SizedBox(height: 10),
        TextField(controller: _desc, decoration: const InputDecoration(hintText: 'Description (facultatif)')),
        const SizedBox(height: 10),
        SwitchListTile(
          value: _public,
          activeThumbColor: kRed,
          onChanged: (v) => setState(() => _public = v),
          title: Text(_public ? 'Groupe public' : 'Groupe privé'),
          subtitle: Text(_public
              ? 'Tout le monde peut le trouver et le rejoindre. Messages non chiffrés.'
              : 'Sur invitation seulement. Messages chiffrés de bout en bout.'),
        ),
        const Padding(padding: EdgeInsets.fromLTRB(4, 12, 4, 4), child: Text('MEMBRES', style: TextStyle(color: kTextDim, fontSize: 12))),
        for (final u in _contacts)
          CheckboxListTile(
            value: _picked.contains(u.id),
            activeColor: kRed,
            onChanged: (v) => setState(() => v == true ? _picked.add(u.id) : _picked.remove(u.id)),
            secondary: Avatar.of(u, size: 38),
            title: Text(u.displayName),
          ),
      ]),
    );
  }
}

/// Infos du groupe : membres, administrateurs, ajouter, retirer, quitter, public / privé.
class GroupInfoScreen extends StatelessWidget {
  final String chatId;
  const GroupInfoScreen({super.key, required this.chatId});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ChatsStore>();
    final s = context.read<Session>();
    final c = store.chat(chatId);
    if (c == null) return const Scaffold();
    final myRole = c.members.where((m) => m.id == s.me!.id).firstOrNull?.role ?? 'member';
    final admin = myRole == 'owner' || myRole == 'admin';
    return Scaffold(
      appBar: AppBar(title: const Text('Infos du groupe')),
      body: ListView(children: [
        const SizedBox(height: 16),
        Center(
          child: GestureDetector(
            onTap: !admin
                ? null
                : () async {
                    final img = await askPhoto(context);
                    if (img == null || !context.mounted) return;
                    await guard(context, () async {
                      final url = await s.api.upload(img, 'g.jpg', 'image/jpeg');
                      await s.api.patch('/api/chats/${c.id}', {'avatarUrl': url});
                      await store.refreshChat(c.id);
                    });
                  },
            child: Avatar(url: c.avatarUrl, name: c.title, size: 96),
          ),
        ),
        const SizedBox(height: 10),
        Center(child: Text(c.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
        if (c.description.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(c.description, textAlign: TextAlign.center, style: const TextStyle(color: kTextDim))),
        Center(child: Text(c.isPublic ? 'Groupe public' : 'Groupe privé · chiffré', style: const TextStyle(color: kTextDim))),
        if (admin)
          SwitchListTile(
            value: c.isPublic,
            activeThumbColor: kRed,
            title: const Text('Groupe public'),
            subtitle: const Text('Visible dans « Groupes publics », tout le monde peut rejoindre.'),
            onChanged: (v) => guard(context, () async {
              await s.api.patch('/api/chats/${c.id}', {'isPublic': v});
              await store.refreshChat(c.id);
            }),
          ),
        if (admin)
          ListTile(
            leading: const Icon(Icons.person_add_alt, color: kRed),
            title: const Text('Ajouter un membre'),
            onTap: () async {
              final u = await Navigator.of(context).push<User>(MaterialPageRoute(builder: (_) => const PickContactScreen()));
              if (u == null || !context.mounted) return;
              await guard(context, () async {
                await s.api.post('/api/chats/${c.id}/members', {'userIds': [u.id]});
                await store.refreshChat(c.id);
              });
            },
          ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('${c.members.length} MEMBRES', style: const TextStyle(color: kTextDim, fontSize: 12))),
        for (final m in c.members)
          ListTile(
            leading: Avatar.of(m, size: 40),
            title: Text(m.displayName),
            subtitle: Text(m.role == 'owner' ? 'Propriétaire' : (m.role == 'admin' ? 'Administrateur' : '@${m.username}')),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: m.id))),
            trailing: admin && m.id != s.me!.id && m.role != 'owner'
                ? PopupMenuButton<String>(
                    onSelected: (v) => guard(context, () async {
                      if (v == 'kick') {
                        await s.api.delete('/api/chats/${c.id}/members/${m.id}');
                      } else {
                        await s.api.patch('/api/chats/${c.id}/members/${m.id}', {'role': v});
                      }
                      await store.refreshChat(c.id);
                    }),
                    itemBuilder: (_) => [
                      if (myRole == 'owner') PopupMenuItem(value: m.role == 'admin' ? 'member' : 'admin', child: Text(m.role == 'admin' ? 'Retirer administrateur' : 'Nommer administrateur')),
                      const PopupMenuItem(value: 'kick', child: Text('Retirer du groupe')),
                    ],
                  )
                : null,
          ),
        const SizedBox(height: 10),
        ListTile(
          leading: const Icon(Icons.logout, color: kRed),
          title: const Text('Quitter le groupe', style: TextStyle(color: kRed)),
          onTap: () async {
            final ok = await guard(context, () => s.api.delete('/api/chats/${c.id}/members/${s.me!.id}'));
            if (ok && context.mounted) {
              await store.load();
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            }
          },
        ),
      ]),
    );
  }
}

/// Groupes publics : chercher et rejoindre.
class PublicGroupsScreen extends StatefulWidget {
  const PublicGroupsScreen({super.key});
  @override
  State<PublicGroupsScreen> createState() => _PublicGroupsScreenState();
}

class _PublicGroupsScreenState extends State<PublicGroupsScreen> {
  List<Map<String, dynamic>> _groups = [];

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String q) async {
    final r = await context.read<Session>().api.get('/api/groups/public?q=${Uri.encodeQueryComponent(q)}');
    if (mounted) setState(() => _groups = (r['groups'] as List).cast<Map<String, dynamic>>());
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final store = context.read<ChatsStore>();
    return Scaffold(
      appBar: AppBar(title: const Text('Groupes publics')),
      body: ListView(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(onChanged: _search, decoration: const InputDecoration(hintText: 'Chercher un groupe…', prefixIcon: Icon(Icons.search)))),
        for (final g in _groups)
          ListTile(
            leading: Avatar(url: g['avatarUrl'] as String? ?? '', name: g['title'] as String, size: 46),
            title: Text(g['title'] as String),
            subtitle: Text('${g['memberCount']} membres${(g['description'] as String).isEmpty ? '' : ' · ${g['description']}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: g['joined'] == true
                ? const Text('Membre', style: TextStyle(color: kTextDim))
                : ElevatedButton(
                    onPressed: () => guard(context, () async {
                      await s.api.post('/api/chats/${g['id']}/members', {});
                      await store.load();
                      final c = store.chat(g['id'] as String);
                      if (c != null && context.mounted) ChatsListScreen.open(context, c);
                    }),
                    child: const Text('Rejoindre'),
                  ),
          ),
      ]),
    );
  }
}
