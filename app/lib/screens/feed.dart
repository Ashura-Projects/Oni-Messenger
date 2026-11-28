import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../models.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import 'profile.dart';

/// Fil : stories (24 h) en haut, puis les publications de mes contacts — ou « Découvrir » (publications publiques).
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<StoryGroup> _stories = [];
  List<Post> _posts = [];
  bool _explore = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final s = context.read<Session>();
    try {
      final st = await s.api.get('/api/stories');
      final f = await s.api.get('/api/feed${_explore ? '?explore=1' : ''}');
      if (!mounted) return;
      setState(() {
        _stories = (st['groups'] as List).map((e) => StoryGroup.fromJson(e as Map<String, dynamic>)).toList();
        _posts = (f['posts'] as List).map((e) => Post.fromJson(e as Map<String, dynamic>)).toList();
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<Session>().me!;
    final mine = _stories.where((g) => g.mine).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Fil'), actions: [
        IconButton(
          tooltip: 'Nouvelle publication',
          icon: const Icon(Icons.add_box_outlined),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewPostScreen()));
            _reload();
          },
        ),
      ]),
      body: RefreshIndicator(
        color: kRed,
        onRefresh: _reload,
        child: ListView(children: [
          SizedBox(
            height: 104,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
              _StoryBubble(
                label: 'Ma story',
                avatar: Avatar.of(me, size: 62, ring: mine != null),
                add: true,
                onTap: () async {
                  if (mine != null) {
                    final add = await showModalBottomSheet<bool>(
                      context: context,
                      backgroundColor: kSurface,
                      builder: (c) => SafeArea(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          ListTile(leading: const Icon(Icons.visibility_outlined), title: const Text('Voir ma story'), onTap: () => Navigator.pop(c, false)),
                          ListTile(leading: const Icon(Icons.add), title: const Text('Ajouter à ma story'), onTap: () => Navigator.pop(c, true)),
                        ]),
                      ),
                    );
                    if (add == null || !context.mounted) return;
                    if (!add) {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryViewer(groups: [mine], start: 0)));
                      _reload();
                      return;
                    }
                  }
                  if (!context.mounted) return;
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewStoryScreen()));
                  _reload();
                },
              ),
              for (var i = 0; i < _stories.length; i++)
                if (!_stories[i].mine)
                  _StoryBubble(
                    label: _stories[i].author.displayName,
                    avatar: Avatar.of(_stories[i].author, size: 62, ring: !_stories[i].allSeen),
                    onTap: () async {
                      final others = _stories.where((g) => !g.mine).toList();
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryViewer(groups: others, start: others.indexOf(_stories[i]))));
                      _reload();
                    },
                  ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.people_outline), label: Text('Mes contacts')),
                ButtonSegment(value: true, icon: Icon(Icons.public), label: Text('Découvrir')),
              ],
              selected: {_explore},
              onSelectionChanged: (s) {
                setState(() => _explore = s.first);
                _reload();
              },
            ),
          ),
          for (final p in _posts) PostCard(post: p, onDeleted: _reload),
          if (_posts.isEmpty)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Text('Rien pour l\'instant.\nAjoutez des contacts ou publiez quelque chose !', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)),
            ),
        ]),
      ),
    );
  }
}

class _StoryBubble extends StatelessWidget {
  final String label;
  final Widget avatar;
  final VoidCallback onTap;
  final bool add;
  const _StoryBubble({required this.label, required this.avatar, required this.onTap, this.add = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 78,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          Stack(children: [
            avatar,
            if (add) const Positioned(right: 0, bottom: 0, child: CircleAvatar(radius: 11, backgroundColor: kRed, child: Icon(Icons.add, size: 16, color: Colors.white))),
          ]),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

/// Lecture des stories : plein écran, 6 secondes chacune, toucher à droite / à gauche pour avancer / revenir.
class StoryViewer extends StatefulWidget {
  final List<StoryGroup> groups;
  final int start;
  const StoryViewer({super.key, required this.groups, required this.start});
  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer> with SingleTickerProviderStateMixin {
  late int _g = widget.start;
  int _i = 0;
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(seconds: 6))
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  StoryGroup get _group => widget.groups[_g];

  void _show() {
    final st = _group.stories[_i];
    if (!st.seen && !_group.mine) {
      st.seen = true;
      unawaited(context.read<Session>().api.post('/api/stories/${st.id}/view').catchError((_) => <String, dynamic>{}));
    }
    _anim.forward(from: 0);
  }

  void _next() {
    if (_i < _group.stories.length - 1) {
      setState(() => _i++);
    } else if (_g < widget.groups.length - 1) {
      setState(() {
        _g++;
        _i = 0;
      });
    } else {
      Navigator.pop(context);
      return;
    }
    _show();
  }

  void _prev() {
    if (_i > 0) {
      setState(() => _i--);
    } else if (_g > 0) {
      setState(() {
        _g--;
        _i = 0;
      });
    }
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final st = _group.stories[_i];
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (d) => d.globalPosition.dx > MediaQuery.of(context).size.width / 3 ? _next() : _prev(),
        onLongPressStart: (_) => _anim.stop(),
        onLongPressEnd: (_) => _anim.forward(),
        child: Stack(fit: StackFit.expand, children: [
          if (st.mediaUrl.isNotEmpty)
            CachedNetworkImage(imageUrl: mediaUrl(st.mediaUrl), fit: BoxFit.contain)
          else
            Container(decoration: const BoxDecoration(gradient: LinearGradient(colors: [kRedDark, Colors.black], begin: Alignment.topLeft, end: Alignment.bottomRight))),
          if (st.text.isNotEmpty)
            Align(
              alignment: st.mediaUrl.isEmpty ? Alignment.center : Alignment.bottomCenter,
              child: Container(
                margin: const EdgeInsets.fromLTRB(20, 20, 20, 60),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text(st.text, textAlign: TextAlign.center, style: TextStyle(fontSize: st.mediaUrl.isEmpty ? 26 : 17, color: Colors.white)),
              ),
            ),
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  for (var k = 0; k < _group.stories.length; k++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: AnimatedBuilder(
                          animation: _anim,
                          builder: (_, _) => LinearProgressIndicator(
                            value: k < _i ? 1 : (k == _i ? _anim.value : 0),
                            color: Colors.white,
                            backgroundColor: Colors.white24,
                            minHeight: 3,
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
              ListTile(
                leading: Avatar.of(_group.author, size: 38),
                title: Text(_group.author.displayName, style: const TextStyle(color: Colors.white)),
                subtitle: Text('${ago(st.createdAt)} · ${st.visibility == 'public' ? 'Public' : 'Contacts'}', style: const TextStyle(color: Colors.white70)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (_group.mine)
                    IconButton(
                      icon: const Icon(Icons.visibility, color: Colors.white),
                      onPressed: () async {
                        _anim.stop();
                        final r = await context.read<Session>().api.get('/api/stories/${st.id}/views');
                        if (!context.mounted) return;
                        await showModalBottomSheet(
                          context: context,
                          backgroundColor: kSurface,
                          builder: (c) => ListView(shrinkWrap: true, children: [
                            Padding(padding: const EdgeInsets.all(14), child: Text('Vue par ${(r['viewers'] as List).length}', style: const TextStyle(fontWeight: FontWeight.bold))),
                            for (final v in r['viewers'] as List)
                              ListTile(leading: Avatar.of(User.fromJson(v as Map<String, dynamic>), size: 36), title: Text(v['displayName'] as String)),
                          ]),
                        );
                        _anim.forward();
                      },
                    ),
                  if (_group.mine)
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.white),
                      onPressed: () async {
                        await context.read<Session>().api.delete('/api/stories/${st.id}');
                        if (context.mounted) Navigator.pop(context);
                      },
                    ),
                  IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Nouvelle story (24 h) : photo et/ou texte, publique ou pour mes contacts.
class NewStoryScreen extends StatefulWidget {
  const NewStoryScreen({super.key});
  @override
  State<NewStoryScreen> createState() => _NewStoryScreenState();
}

class _NewStoryScreenState extends State<NewStoryScreen> {
  final _text = TextEditingController();
  Uint8List? _img;
  String _vis = 'public';
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle story')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        GestureDetector(
          onTap: () async {
            final b = await askPhoto(context);
            if (b != null) setState(() => _img = b);
          },
          child: Container(
            height: 320,
            decoration: BoxDecoration(color: kSurface2, borderRadius: BorderRadius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: _img == null
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_a_photo_outlined, size: 48, color: kTextDim), Text('Ajouter une photo', style: TextStyle(color: kTextDim))]))
                : Image.memory(_img!, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 12),
        TextField(controller: _text, maxLength: 500, decoration: const InputDecoration(hintText: 'Texte de la story')),
        VisibilityPicker(value: _vis, onChanged: (v) => setState(() => _vis = v)),
        const SizedBox(height: 8),
        const Text('Visible 24 heures, puis effacée.', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final ok = await guard(context, () async {
                    var url = '';
                    if (_img != null) url = await s.api.upload(_img!, 's.jpg', 'image/jpeg');
                    await s.api.post('/api/stories', {'text': _text.text.trim(), 'mediaUrl': url, 'visibility': _vis});
                  });
                  if (!context.mounted) return;
                  setState(() => _busy = false);
                  if (ok) Navigator.pop(context);
                },
          child: const Text('Publier la story'),
        ),
      ]),
    );
  }
}
