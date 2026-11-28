import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../services/updater.dart';
import '../models.dart';
import '../state/calls.dart';
import '../state/chats_store.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'chats_list.dart';
import 'contacts.dart';

/// Profil : photo, nom, bio, publications. Le mien (modifier, publier, déconnexion) ou celui d'un autre
/// (ajouter, écrire, appeler).
class ProfileScreen extends StatefulWidget {
  final String? userId;
  const ProfileScreen({super.key, this.userId});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  User? _u;
  List<Post> _posts = [];

  String get _id => widget.userId ?? context.read<Session>().me!.id;
  bool get _mine => widget.userId == null || widget.userId == context.read<Session>().me!.id;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final s = context.read<Session>();
    try {
      final r = await s.api.get('/api/users/$_id');
      final p = await s.api.get('/api/users/$_id/posts');
      if (!mounted) return;
      setState(() {
        _u = User.fromJson(r['user'] as Map<String, dynamic>);
        _posts = (p['posts'] as List).map((e) => Post.fromJson(e as Map<String, dynamic>)).toList();
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final u = _mine ? (s.me ?? _u) : _u;
    if (u == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator(color: kRed)));
    return Scaffold(
      appBar: AppBar(title: Text('@${u.username}'), actions: [
        if (_mine) IconButton(icon: const Icon(Icons.qr_code), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MyQrScreen(user: u)))),
        if (_mine)
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'edit') Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EditProfileScreen()));
              if (v == 'logout') s.logout();
              if (v == 'update') Updater.check(context, silent: false);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Modifier le profil')),
              PopupMenuItem(value: 'update', child: Text('Rechercher une mise à jour')),
              PopupMenuItem(value: 'logout', child: Text('Se déconnecter')),
            ],
          ),
      ]),
      floatingActionButton: _mine
          ? FloatingActionButton(
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewPostScreen()));
                _reload();
              },
              child: const Icon(Icons.add_a_photo_outlined),
            )
          : null,
      body: RefreshIndicator(
        color: kRed,
        onRefresh: _reload,
        child: ListView(children: [
          const SizedBox(height: 12),
          Center(child: Avatar.of(u, size: 96)),
          const SizedBox(height: 10),
          Center(child: Text(u.displayName, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
          if (u.bio.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(24, 6, 24, 0), child: Text(u.bio, textAlign: TextAlign.center)),
          Center(child: Padding(padding: const EdgeInsets.all(8), child: Text('${_posts.length} publication(s)', style: const TextStyle(color: kTextDim)))),
          if (!_mine && _u != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                if (!_u!.isContact)
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => guard(context, () async {
                        await s.api.post('/api/contacts', {'username': _u!.username});
                        await _reload();
                      }),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Ajouter'),
                    ),
                  ),
                if (!_u!.isContact) const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final c = await context.read<ChatsStore>().openDirect(_u!.id);
                      if (context.mounted) ChatsListScreen.open(context, c);
                    },
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: const Text('Écrire'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: () => context.read<Calls>().call(_u!), icon: const Icon(Icons.call), style: IconButton.styleFrom(backgroundColor: kRed)),
              ]),
            ),
          const SizedBox(height: 12),
          for (final p in _posts) PostCard(post: p, onDeleted: _mine ? _reload : null),
          if (_posts.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Text('Aucune publication.', textAlign: TextAlign.center, style: TextStyle(color: kTextDim))),
        ]),
      ),
    );
  }
}

class PostCard extends StatelessWidget {
  final Post post;
  final VoidCallback? onDeleted;
  const PostCard({super.key, required this.post, this.onDeleted});

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    return Card(
      color: kSurface,
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: Avatar.of(post.author, size: 38),
          title: Text(post.author.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('${ago(post.createdAt)} · ${post.visibility == 'public' ? 'Public' : 'Contacts'}', style: const TextStyle(color: kTextDim, fontSize: 12)),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: post.author.id))),
          trailing: post.author.id == s.me?.id
              ? IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => guard(context, () async {
                    await s.api.delete('/api/posts/${post.id}');
                    onDeleted?.call();
                  }),
                )
              : null,
        ),
        if (post.mediaUrl.isNotEmpty) CachedNetworkImage(imageUrl: mediaUrl(post.mediaUrl), width: double.infinity, fit: BoxFit.cover),
        if (post.text.isNotEmpty) Padding(padding: const EdgeInsets.all(14), child: Text(post.text, style: const TextStyle(fontSize: 15))),
      ]),
    );
  }
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final _name = TextEditingController(text: context.read<Session>().me!.displayName);
  late final _bio = TextEditingController(text: context.read<Session>().me!.bio);
  final _pass = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    return Scaffold(
      appBar: AppBar(title: const Text('Modifier le profil')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: GestureDetector(
            onTap: () async {
              final img = await askPhoto(context);
              if (img == null || !context.mounted) return;
              await guard(context, () async {
                final url = await s.api.upload(img, 'a.jpg', 'image/jpeg');
                await s.updateProfile({'avatarUrl': url});
              });
            },
            child: Stack(children: [
              Avatar.of(s.me!, size: 100),
              const Positioned(right: 0, bottom: 0, child: CircleAvatar(radius: 16, backgroundColor: kRed, child: Icon(Icons.camera_alt, size: 16, color: Colors.white))),
            ]),
          ),
        ),
        const SizedBox(height: 20),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom affiché')),
        const SizedBox(height: 12),
        TextField(controller: _bio, maxLines: 3, maxLength: 300, decoration: const InputDecoration(labelText: 'Bio')),
        const SizedBox(height: 12),
        TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau mot de passe (facultatif)')),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: () async {
            final ok = await guard(context, () => s.updateProfile({'displayName': _name.text.trim(), 'bio': _bio.text.trim(), if (_pass.text.length >= 8) 'password': _pass.text}));
            if (ok && context.mounted) Navigator.pop(context);
          },
          child: const Text('Enregistrer'),
        ),
      ]),
    );
  }
}

/// Nouvelle publication : texte et/ou photo, publique ou pour mes contacts.
class NewPostScreen extends StatefulWidget {
  const NewPostScreen({super.key});
  @override
  State<NewPostScreen> createState() => _NewPostScreenState();
}

class _NewPostScreenState extends State<NewPostScreen> {
  final _text = TextEditingController();
  Uint8List? _img;
  String _vis = 'public';
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle publication')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _text, maxLines: 5, decoration: const InputDecoration(hintText: 'Quoi de neuf ?')),
        const SizedBox(height: 12),
        if (_img != null) ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(_img!, height: 220, fit: BoxFit.cover)),
        TextButton.icon(
          onPressed: () async {
            final b = await askPhoto(context);
            if (b != null) setState(() => _img = b);
          },
          icon: const Icon(Icons.image_outlined),
          label: Text(_img == null ? 'Ajouter une photo' : 'Changer la photo'),
        ),
        const SizedBox(height: 8),
        VisibilityPicker(value: _vis, onChanged: (v) => setState(() => _vis = v)),
        const SizedBox(height: 20),
        ElevatedButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final ok = await guard(context, () async {
                    var url = '';
                    if (_img != null) url = await s.api.upload(_img!, 'p.jpg', 'image/jpeg');
                    await s.api.post('/api/posts', {'text': _text.text.trim(), 'mediaUrl': url, 'visibility': _vis});
                  });
                  if (!context.mounted) return;
                  setState(() => _busy = false);
                  if (ok) Navigator.pop(context);
                },
          child: const Text('Publier'),
        ),
      ]),
    );
  }
}
