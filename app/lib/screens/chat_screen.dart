import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../config.dart';
import '../models.dart';
import '../state/calls.dart';
import '../state/chats_store.dart';
import '../state/session.dart';
import '../widgets/common.dart';
import '../widgets/media.dart';
import 'groups.dart';
import 'profile.dart';

/// Une discussion : messages, envoi de texte, photo ou vocal, messages éphémères, appel audio.
class ChatScreen extends StatefulWidget {
  final String chatId;
  const ChatScreen({super.key, required this.chatId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _rec = AudioRecorder();
  bool _recording = false;
  bool _sending = false;
  DateTime? _recStart;
  DateTime _lastTyping = DateTime(2000);
  int _eph = -1;
  late ChatsStore _store;

  @override
  void initState() {
    super.initState();
    _store = context.read<ChatsStore>();
    _store.openChat(widget.chatId).catchError((_) {});
    _store.ephemeralFor(widget.chatId).then((v) => setState(() => _eph = v));
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 40) _store.loadOlder(widget.chatId);
    });
  }

  @override
  void dispose() {
    _store.closeChat(widget.chatId);
    _rec.dispose();
    super.dispose();
  }

  Chat? get _chat => _store.chat(widget.chatId);

  Future<void> _sendText() async {
    final t = _text.text.trim();
    final c = _chat;
    if (t.isEmpty || c == null || _sending) return;
    _text.clear();
    setState(() => _sending = true);
    final ok = await guard(context, () => _store.send(c, text: t));
    if (!mounted) return;
    setState(() {
      _sending = false;
      // Envoi refusé : on remet le texte dans le champ pour ne pas le perdre.
      if (!ok && _text.text.isEmpty) {
        _text.text = t;
        _text.selection = TextSelection.collapsed(offset: t.length);
      }
    });
  }

  Future<void> _sendPhoto() async {
    final c = _chat;
    if (c == null || _sending) return;
    final bytes = await askPhoto(context);
    if (bytes == null || !mounted) return;
    setState(() => _sending = true);
    await guard(context, () => _store.send(c, file: bytes, kind: 'image', mime: 'image/jpeg'));
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _toggleRecord() async {
    final c = _chat;
    if (c == null || _sending) return;
    if (!_recording) {
      if (!await _rec.hasPermission()) {
        if (mounted) toast(context, 'Autorisez le micro pour envoyer un vocal.');
        return;
      }
      final dir = await getTemporaryDirectory();
      await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100), path: '${dir.path}/rec.m4a');
      setState(() {
        _recording = true;
        _recStart = DateTime.now();
      });
      return;
    }
    final path = await _rec.stop();
    setState(() => _recording = false);
    if (path == null || DateTime.now().difference(_recStart!).inMilliseconds < 700) return;
    final bytes = await File(path).readAsBytes();
    if (!mounted) return;
    setState(() => _sending = true);
    await guard(context, () => _store.send(c, file: bytes, kind: 'voice', mime: 'audio/mp4'));
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _cancelRecord() async {
    await _rec.cancel();
    setState(() => _recording = false);
  }

  Future<void> _pickEphemeral() async {
    final v = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: kSurface,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('Messages éphémères\nLes nouveaux messages s\'effaceront pour tout le monde.', textAlign: TextAlign.center, style: TextStyle(color: kTextDim)),
          ),
          for (final (secs, label) in kEphemeralChoices)
            ListTile(
              leading: Icon(secs < 0 ? Icons.timer_off_outlined : Icons.timer_outlined, color: secs == _eph ? kRed : null),
              title: Text(label),
              trailing: secs == _eph ? const Icon(Icons.check, color: kRed) : null,
              onTap: () => Navigator.pop(c, secs),
            ),
        ]),
      ),
    );
    if (v == null) return;
    await _store.setEphemeral(widget.chatId, v);
    setState(() => _eph = v);
  }

  void _onTyping(String _) {
    if (DateTime.now().difference(_lastTyping).inSeconds > 2) {
      _lastTyping = DateTime.now();
      _store.sendTyping(widget.chatId);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ChatsStore>();
    final me = context.read<Session>().me!;
    final c = store.chat(widget.chatId);
    final list = store.messages[widget.chatId] ?? [];
    final pending = store.pendingFor(widget.chatId);
    final reads = store.reads[widget.chatId] ?? {};
    if (c == null) return const Scaffold(body: Center(child: CircularProgressIndicator(color: kRed)));
    final other = c.otherUser;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () {
            if (c.isGroup) {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupInfoScreen(chatId: c.id)));
            } else if (other != null) {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: other.id)));
            }
          },
          child: Row(children: [
            c.isGroup ? Avatar(url: c.avatarUrl, name: c.title, size: 38) : Avatar.of(other ?? me, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)),
                Text(
                  store.someoneTyping(c.id)
                      ? 'écrit…'
                      : (c.isGroup ? '${c.members.length} membres · ${c.encrypted ? '🔒 chiffré' : 'public'}' : '🔒 chiffré de bout en bout'),
                  style: const TextStyle(fontSize: 12, color: kTextDim),
                ),
              ]),
            ),
          ]),
        ),
        actions: [
          IconButton(
            tooltip: 'Messages éphémères',
            onPressed: _pickEphemeral,
            icon: Icon(_eph < 0 ? Icons.timer_off_outlined : Icons.timer, color: _eph < 0 ? null : kRed),
          ),
          if (!c.isGroup && other != null)
            IconButton(tooltip: 'Appel audio', onPressed: () => context.read<Calls>().call(other), icon: const Icon(Icons.call)),
        ],
      ),
      body: Column(children: [
        if (_eph >= 0)
          Container(
            width: double.infinity,
            color: kRedDark.withValues(alpha: 0.35),
            padding: const EdgeInsets.all(6),
            child: Text(
              '⏱ Messages éphémères : ${kEphemeralChoices.firstWhere((e) => e.$1 == _eph).$2.toLowerCase()}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            itemCount: list.length + pending.length,
            itemBuilder: (ctx, i) {
              if (i < pending.length) {
                final p = pending[pending.length - 1 - i];
                return _PendingBubble(p: p, onDiscard: () => store.discardPending(p));
              }
              final m = list[list.length - 1 - (i - pending.length)];
              final mine = m.senderId == me.id;
              final sender = c.members.where((u) => u.id == m.senderId).firstOrNull;
              final readByAll = mine && reads.entries.where((e) => e.key != me.id).every((e) => e.value >= m.id);
              return _Bubble(
                m: m,
                mine: mine,
                senderName: c.isGroup && !mine ? sender?.displayName ?? '' : null,
                read: readByAll && reads.length > 1,
                onDelete: mine ? () => guard(context, () => _store.deleteMessage(m)) : null,
              );
            },
          ),
        ),
        _composer(),
      ]),
    );
  }

  Widget _composer() {
    final empty = _text.text.trim().isEmpty;
    return SafeArea(
      top: false,
      child: Container(
        color: kSurface,
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        child: _recording
            ? Row(children: [
                IconButton(onPressed: _cancelRecord, icon: const Icon(Icons.delete_outline, color: kTextDim)),
                const Icon(Icons.fiber_manual_record, color: kRed, size: 14),
                const SizedBox(width: 8),
                Expanded(
                  child: StreamBuilder(
                    stream: Stream.periodic(const Duration(seconds: 1)),
                    builder: (_, _) => Text('Enregistrement… ${DateTime.now().difference(_recStart!).inSeconds} s'),
                  ),
                ),
                IconButton.filled(onPressed: _toggleRecord, icon: const Icon(Icons.send), style: IconButton.styleFrom(backgroundColor: kRed)),
              ])
            : Row(children: [
                IconButton(onPressed: _sending ? null : _sendPhoto, icon: const Icon(Icons.photo_camera_outlined)),
                Expanded(
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 5,
                    onChanged: _onTyping,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(hintText: 'Message', isDense: true),
                  ),
                ),
                const SizedBox(width: 6),
                _sending
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: kRed)))
                    : IconButton.filled(
                        onPressed: empty ? _toggleRecord : _sendText,
                        icon: Icon(empty ? Icons.mic : Icons.send),
                        style: IconButton.styleFrom(backgroundColor: kRed),
                      ),
              ]),
      ),
    );
  }
}

/// Message écrit mais pas encore parti : affiché tout de suite, renvoyé automatiquement.
class _PendingBubble extends StatelessWidget {
  final PendingMessage p;
  final VoidCallback onDiscard;
  const _PendingBubble({required this.p, required this.onDiscard});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onLongPress: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Supprimer ce message ?'),
              content: Text(p.tries == 0
                  ? 'Il est encore en attente d\'envoi.'
                  : 'Il n\'a pas pu être envoyé :\n${p.lastError}'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Garder')),
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Supprimer', style: TextStyle(color: kRed))),
              ],
            ),
          );
          if (ok == true) onDiscard();
        },
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
          decoration: BoxDecoration(
            color: kRed.withValues(alpha: 0.45),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(4),
            ),
            border: Border.all(color: kRed.withValues(alpha: 0.9)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(p.text, style: const TextStyle(fontSize: 15.5)),
            const SizedBox(height: 3),
            Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.schedule, size: 12, color: Colors.white70),
              const SizedBox(width: 4),
              Text(
                p.tries == 0 ? 'en attente' : 'en attente · ${p.tries} essai${p.tries > 1 ? 's' : ''}',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ]),
            if (p.lastError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  p.lastError.length > 90 ? '${p.lastError.substring(0, 90)}…' : p.lastError,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white70, fontStyle: FontStyle.italic),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final Message m;
  final bool mine;
  final String? senderName;
  final bool read;
  final VoidCallback? onDelete;

  const _Bubble({required this.m, required this.mine, this.senderName, this.read = false, this.onDelete});

  @override
  Widget build(BuildContext context) {
    if (m.kind == 'system') {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: kSurface2, borderRadius: BorderRadius.circular(10)),
          child: Text(m.text, style: const TextStyle(fontSize: 12, color: kTextDim)),
        ),
      );
    }
    Widget content;
    if (m.kind == 'image' && !m.unreadable) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MessageImage(url: m.mediaUrl, mediaKey: m.mediaKey),
        if (m.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(m.text)),
      ]);
    } else if (m.kind == 'voice' && !m.unreadable) {
      content = VoicePlayer(url: m.mediaUrl, mediaKey: m.mediaKey, mine: mine);
    } else {
      content = Text(m.text, style: TextStyle(fontSize: 15.5, fontStyle: m.unreadable ? FontStyle.italic : null));
    }
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onDelete == null
            ? null
            : () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('Supprimer ce message ?'),
                    content: const Text('Il sera effacé pour tout le monde.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
                      TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Supprimer', style: TextStyle(color: kRed))),
                    ],
                  ),
                );
                if (ok == true) onDelete!();
              },
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
          decoration: BoxDecoration(
            color: mine ? kRed : kSurface2,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (senderName != null && senderName!.isNotEmpty)
              Text(senderName!, style: const TextStyle(fontSize: 12, color: Color(0xFFFF7A7F), fontWeight: FontWeight.w600)),
            content,
            const SizedBox(height: 3),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (m.ephemeral != 'none') const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.timer, size: 12, color: Colors.white70)),
              Text(timeLabel(m.createdAt), style: const TextStyle(fontSize: 11, color: Colors.white70)),
              if (mine) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(read ? Icons.done_all : Icons.done, size: 14, color: Colors.white70)),
            ]),
          ]),
        ),
      ),
    );
  }
}
