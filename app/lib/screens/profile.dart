import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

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
              if (v == 'share') {
                SharePlus.instance.share(ShareParams(text: 'Installe Oni-Messenger, ma messagerie chiffrée : $kDownloadUrl'));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Modifier le profil')),
              PopupMenuItem(value: 'update', child: Text('Rechercher une mise à jour')),
              PopupMenuItem(
                value: 'share',
                child: Row(children: [Icon(Icons.share_outlined, size: 20), SizedBox(width: 10), Text('Partager')]),
              ),
              // QR code de partage : il pointe vers le téléchargement de l'application.
              PopupMenuItem(value: 'qr', enabled: false, height: 218, child: _ShareQr()),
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

/// QR code du téléchargement, affiché dans le menu du profil juste sous « Partager ».
class _ShareQr extends StatelessWidget {
  const _ShareQr();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 176,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset('assets/qr_partage.png', width: 160, height: 160, filterQuality: FilterQuality.medium),
        ),
        const SizedBox(height: 6),
        const Text('Scannez pour installer', style: TextStyle(fontSize: 12, color: kTextDim)),
      ]),
    );
  }
}

class PostCard extends StatefulWidget {
  final Post post;
  final VoidCallback? onDeleted;
  const PostCard({super.key, required this.post, this.onDeleted});

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  late bool _liked = widget.post.liked;
  late int _likes = widget.post.likes;
  late int _comments = widget.post.comments;

  /// J'aime : changement immédiat à l'écran, confirmé (ou annulé) par le serveur.
  Future<void> _toggleLike() async {
    final api = context.read<Session>().api;
    final was = _liked;
    setState(() {
      _liked = !was;
      _likes += was ? -1 : 1;
    });
    try {
      final r = await api.post('/api/posts/${widget.post.id}/like', {});
      if (!mounted) return;
      setState(() {
        _liked = r['liked'] as bool? ?? _liked;
        _likes = (r['likes'] as num?)?.toInt() ?? _likes;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _liked = was;
        _likes += was ? 1 : -1;
      });
    }
  }

  Future<void> _openComments() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      isScrollControlled: true,
      builder: (c) => CommentsSheet(
        post: widget.post,
        onCount: (n) {
          if (mounted) setState(() => _comments = n);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final post = widget.post;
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
                    widget.onDeleted?.call();
                  }),
                )
              : null,
        ),
        if (post.mediaUrl.isNotEmpty) CachedNetworkImage(imageUrl: mediaUrl(post.mediaUrl), width: double.infinity, fit: BoxFit.cover),
        if (post.text.isNotEmpty) Padding(padding: const EdgeInsets.all(14), child: Text(post.text, style: const TextStyle(fontSize: 15))),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
          child: Row(children: [
            TextButton.icon(
              onPressed: _toggleLike,
              icon: Icon(_liked ? Icons.favorite : Icons.favorite_border, size: 20, color: _liked ? kRed : kTextDim),
              label: Text('$_likes', style: TextStyle(color: _liked ? kRed : kTextDim)),
            ),
            TextButton.icon(
              onPressed: _openComments,
              icon: const Icon(Icons.chat_bubble_outline, size: 19, color: kTextDim),
              label: Text(_comments > 0 ? '$_comments' : 'Commenter', style: const TextStyle(color: kTextDim)),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Commentaires d'une publication : liste et envoi, dans une feuille qui monte du bas.
class CommentsSheet extends StatefulWidget {
  final Post post;
  final ValueChanged<int>? onCount;
  const CommentsSheet({super.key, required this.post, this.onCount});

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _input = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('/api/posts/${widget.post.id}/comments');
      if (!mounted) return;
      setState(() {
        _items = ((r['comments'] as List?) ?? []).cast<Map<String, dynamic>>();
        _loading = false;
      });
      widget.onCount?.call(_items.length);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final s = context.read<Session>();
    setState(() => _sending = true);
    final ok = await guard(context, () => s.api.post('/api/posts/${widget.post.id}/comments', {'text': text}));
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      _input.clear();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(children: [
              const Text('Commentaires', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const Spacer(),
              if (_items.isNotEmpty) Text('${_items.length}', style: const TextStyle(color: kTextDim)),
            ]),
          ),
          SizedBox(
            height: 300,
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: kRed))
                : _items.isEmpty
                    ? const Center(child: Text('Aucun commentaire.\nSoyez le premier !', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)))
                    : ListView.builder(
                        controller: ScrollController(),
                        itemCount: _items.length,
                        itemBuilder: (c, i) {
                          final comment = _items[i];
                          final author = User.fromJson(comment['author'] as Map<String, dynamic>);
                          return ListTile(
                            leading: Avatar.of(author, size: 34),
                            title: Row(children: [
                              Flexible(child: Text(author.displayName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
                              const SizedBox(width: 8),
                              Text(ago(DateTime.parse(comment['createdAt'] as String).toLocal()), style: const TextStyle(color: kTextDim, fontSize: 11)),
                            ]),
                            subtitle: Text(comment['text'] as String? ?? ''),
                          );
                        },
                      ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(hintText: 'Écrire un commentaire…'),
                ),
              ),
              IconButton(
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: kRed))
                    : const Icon(Icons.send, color: kRed),
              ),
            ]),
          ),
        ]),
      ),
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
