import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart';
import '../models.dart';
import '../state/chats_store.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'chats_list.dart';
import 'profile.dart';

Future<List<User>> fetchContacts(Session s) async {
  final r = await s.api.get('/api/contacts');
  return (r['contacts'] as List).map((e) => User.fromJson(e as Map<String, dynamic>)).toList();
}

/// Contacts : liste, ajout par pseudo, par code QR (scanner) ou par lien d'invitation ; mon code QR.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<User> _contacts = [];
  List<User> _found = [];
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final c = await fetchContacts(context.read<Session>());
      if (mounted) setState(() => _contacts = c);
    } catch (_) {}
  }

  Future<void> _search(String q) async {
    if (q.trim().length < 2) {
      setState(() => _found = []);
      return;
    }
    final r = await context.read<Session>().api.get('/api/users/search?q=${Uri.encodeQueryComponent(q.trim())}');
    if (mounted) setState(() => _found = (r['users'] as List).map((e) => User.fromJson(e as Map<String, dynamic>)).toList());
  }

  Future<void> _add(String usernameOrLink) async {
    final ok = await guard(context, () async {
      await context.read<Session>().api.post('/api/contacts', {'username': usernameOrLink});
    });
    if (ok && mounted) {
      toast(context, 'Contact ajouté.');
      _q.clear();
      setState(() => _found = []);
      _reload();
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text?.trim() ?? '';
    if (t.isEmpty) {
      if (mounted) toast(context, 'Copiez d\'abord un lien d\'invitation.');
      return;
    }
    await _add(t);
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (code != null) await _add(code);
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<Session>().me!;
    return Scaffold(
      appBar: AppBar(title: const Text('Contacts'), actions: [
        IconButton(tooltip: 'Mon code QR', icon: const Icon(Icons.qr_code), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MyQrScreen(user: me)))),
      ]),
      body: RefreshIndicator(
        color: kRed,
        onRefresh: _reload,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(controller: _q, onChanged: _search, decoration: const InputDecoration(hintText: 'Chercher un pseudo…', prefixIcon: Icon(Icons.search))),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scanner un QR'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: _paste, icon: const Icon(Icons.link), label: const Text('Coller un lien'))),
            ]),
          ),
          for (final u in _found)
            ListTile(
              leading: Avatar.of(u),
              title: Text(u.displayName),
              subtitle: Text('@${u.username}', style: const TextStyle(color: kTextDim)),
              trailing: IconButton(icon: const Icon(Icons.person_add_alt_1, color: kRed), onPressed: () => _add(u.username)),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: u.id))),
            ),
          const Padding(padding: EdgeInsets.fromLTRB(16, 14, 16, 4), child: Text('MES CONTACTS', style: TextStyle(color: kTextDim, fontSize: 12, letterSpacing: 1))),
          if (_contacts.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: Text('Ajoutez vos amis par leur pseudo, leur code QR ou leur lien.', textAlign: TextAlign.center, style: TextStyle(color: kTextDim))),
          for (final u in _contacts)
            ListTile(
              leading: Avatar.of(u),
              title: Text(u.displayName),
              subtitle: Text('@${u.username}', style: const TextStyle(color: kTextDim)),
              trailing: IconButton(
                icon: const Icon(Icons.chat_bubble_outline),
                onPressed: () async {
                  final c = await context.read<ChatsStore>().openDirect(u.id);
                  if (context.mounted) ChatsListScreen.open(context, c);
                },
              ),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: u.id))),
            ),
        ]),
      ),
    );
  }
}

/// Choisir un contact (nouvelle discussion, ajout à un groupe).
class PickContactScreen extends StatelessWidget {
  final bool multi;
  const PickContactScreen({super.key, this.multi = false});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choisir un contact')),
      body: FutureBuilder<List<User>>(
        future: fetchContacts(context.read<Session>()),
        builder: (c, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: kRed));
          if (snap.data!.isEmpty) return const Center(child: Text('Aucun contact pour l\'instant.', style: TextStyle(color: kTextDim)));
          return ListView(children: [
            for (final u in snap.data!)
              ListTile(leading: Avatar.of(u), title: Text(u.displayName), subtitle: Text('@${u.username}'), onTap: () => Navigator.pop(context, u)),
          ]);
        },
      ),
    );
  }
}

class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});
  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  bool _done = false;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scanner un code QR')),
      body: MobileScanner(
        onDetect: (cap) {
          final v = cap.barcodes.isEmpty ? null : cap.barcodes.first.rawValue;
          if (v != null && !_done) {
            _done = true;
            Navigator.pop(context, v);
          }
        },
      ),
    );
  }
}

class MyQrScreen extends StatelessWidget {
  final User user;
  const MyQrScreen({super.key, required this.user});

  @override
  Widget build(BuildContext context) {
    final link = inviteLink(user.username);
    return Scaffold(
      appBar: AppBar(title: const Text('Mon code QR')),
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Avatar.of(user, size: 72),
          const SizedBox(height: 10),
          Text(user.displayName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          Text('@${user.username}', style: const TextStyle(color: kTextDim)),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: QrImageView(data: link, size: 230, eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: kRedDark)),
          ),
          const SizedBox(height: 18),
          SelectableText(link, style: const TextStyle(color: kTextDim)),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(text: 'Ajoute-moi sur Oni-Messenger : $link (pseudo : ${user.username})')),
            icon: const Icon(Icons.share),
            label: const Text('Partager mon lien'),
          ),
        ]),
      ),
    );
  }
}
