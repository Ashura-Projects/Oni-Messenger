import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models.dart';
import '../services/e2e.dart';
import '../services/notify.dart';
import 'session.dart';

/// Message écrit mais pas encore accepté par le serveur : gardé sur le téléphone et renvoyé
/// automatiquement dès que l'envoi redevient possible.
class PendingMessage {
  final String localId;
  final String chatId;
  final String text;
  final int ephemeral;
  final DateTime createdAt;
  int tries;
  String lastError;

  PendingMessage({
    required this.localId,
    required this.chatId,
    required this.text,
    required this.ephemeral,
    required this.createdAt,
    this.tries = 0,
    this.lastError = '',
  });

  Map<String, dynamic> toJson() => {
        'id': localId,
        'chatId': chatId,
        'text': text,
        'eph': ephemeral,
        'at': createdAt.toIso8601String(),
        'tries': tries,
      };

  factory PendingMessage.fromJson(Map<String, dynamic> j) => PendingMessage(
        localId: j['id'] as String,
        chatId: j['chatId'] as String,
        text: j['text'] as String? ?? '',
        ephemeral: (j['eph'] as num?)?.toInt() ?? -1,
        createdAt: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
        tries: (j['tries'] as num?)?.toInt() ?? 0,
      );
}

/// Discussions et messages : liste, ouverture, envoi (chiffré si besoin), lecture, événements temps réel.
class ChatsStore extends ChangeNotifier {
  final Session s;
  List<Chat> chats = [];
  final Map<String, List<Message>> messages = {};
  final Map<String, Map<String, int>> reads = {}; // chat -> utilisateur -> dernier message lu
  final Map<String, String> _keys = {}; // utilisateur -> clé publique
  final Map<String, DateTime> typing = {}; // "chat:utilisateur" -> moment
  String? openChatId;
  StreamSubscription? _sub;
  Timer? _tick;

  /// Messages en attente d'envoi, par discussion (conservés sur le téléphone).
  final Map<String, List<PendingMessage>> _outbox = {};
  bool _outboxLoaded = false;
  bool _flushing = false;
  int _ticks = 0;

  ChatsStore(this.s) {
    _sub = s.rt.events.listen(_onEvent);
    s.rt.onReconnect = () async {
      await load();
      await _flushAll();
    };
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      _expire();
      _ticks++;
      if (_ticks % 20 == 0) unawaited(_flushAll());
    });
    unawaited(_loadOutbox());
  }

  /// Messages en attente d'envoi pour une discussion (le plus ancien d'abord).
  List<PendingMessage> pendingFor(String chatId) => List.unmodifiable(_outbox[chatId] ?? const <PendingMessage>[]);

  Future<void> _loadOutbox() async {
    if (_outboxLoaded) return;
    _outboxLoaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('outbox_v1');
      if (raw == null || raw.isEmpty) return;
      final all = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in all.entries) {
        final list = (e.value as List).map((x) => PendingMessage.fromJson(x as Map<String, dynamic>)).toList();
        if (list.isNotEmpty) _outbox[e.key] = list;
      }
      if (_outbox.isNotEmpty) {
        notifyListeners();
        unawaited(_flushAll());
      }
    } catch (_) {
      /* file d'attente illisible : on repart de zéro */
    }
  }

  Future<void> _saveOutbox() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        'outbox_v1',
        jsonEncode({
          for (final e in _outbox.entries)
            if (e.value.isNotEmpty) e.key: e.value.map((x) => x.toJson()).toList(),
        }),
      );
    } catch (_) {
      /* stockage indisponible : la file reste en mémoire */
    }
  }

  /// Abandonne un message en attente.
  Future<void> discardPending(PendingMessage pm) async {
    _outbox[pm.chatId]?.removeWhere((x) => x.localId == pm.localId);
    if ((_outbox[pm.chatId] ?? const <PendingMessage>[]).isEmpty) _outbox.remove(pm.chatId);
    await _saveOutbox();
    notifyListeners();
  }

  Future<void> _flushAll() async {
    if (_flushing) return;
    _flushing = true;
    try {
      for (final id in List<String>.of(_outbox.keys)) {
        final c = chat(id);
        if (c != null) await _flushPending(c);
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> _flushPending(Chat c) async {
    final list = _outbox[c.id];
    if (list == null || list.isEmpty) return;
    for (final pm in List<PendingMessage>.of(list)) {
      if (!(_outbox[c.id]?.any((x) => x.localId == pm.localId) ?? false)) continue;
      // On garde l'ordre : si un message échoue, les suivants attendent aussi.
      if (!await _trySendPending(c, pm)) return;
    }
  }

  Future<bool> _trySendPending(Chat c, PendingMessage pm) async {
    try {
      final body = c.encrypted ? await _sealText(c, pm.text) : pm.text;
      final r = await s.api.post('/api/chats/${c.id}/messages', {
        'kind': 'text',
        'body': body,
        'mediaUrl': '',
        'e2e': c.encrypted,
        'ephemeral': pm.ephemeral < 0 ? 'none' : (pm.ephemeral == 0 ? 'after_read' : 'timer'),
        'ttlSeconds': pm.ephemeral > 0 ? pm.ephemeral : 0,
      });
      _outbox[c.id]?.removeWhere((x) => x.localId == pm.localId);
      if ((_outbox[c.id] ?? const <PendingMessage>[]).isEmpty) _outbox.remove(c.id);
      await _saveOutbox();
      _showSent(c, r['message'], text: pm.text);
      return true;
    } catch (e) {
      pm.tries++;
      pm.lastError = e.toString().replaceFirst('Exception: ', '');
      await _saveOutbox();
      notifyListeners();
      return false;
    }
  }

  /// Chiffre un texte pour les membres de la discussion. La clé de cet appareil n'est jamais
  /// remplacée par celle du serveur, et seules les clés réellement utilisables sont gardées.
  Future<String> _sealText(Chat c, String text, {String? mk}) async {
    final me = s.me!;
    final recipients = <String, String>{};
    for (final m in c.members) {
      if (m.id != me.id && E2E.isValidPublicKey(m.publicKey)) recipients[m.id] = m.publicKey;
    }
    final myKey = await s.ensurePublicKey();
    if (myKey.isNotEmpty) recipients[me.id] = myKey;
    var members = c.members;
    // Les clés publiques changent (nouvel appareil, nouveau membre) : on prend la dernière version
    // quand le serveur répond, sinon on garde celles que l'on connaît.
    try {
      final fresh = await refreshChat(c.id);
      members = fresh.members;
      for (final m in fresh.members) {
        if (m.id != me.id && E2E.isValidPublicKey(m.publicKey)) recipients[m.id] = m.publicKey;
      }
    } catch (_) {
      /* hors ligne : on garde les clés déjà connues */
    }
    // Un destinataire sans clé (application pas encore à jour) ne pourrait pas lire le message :
    // on préfère le garder en attente plutôt que de l'envoyer illisible pour lui.
    final waiting = <String>[
      for (final m in members)
        if (m.id != me.id && !E2E.isValidPublicKey(m.publicKey)) (m.displayName.isEmpty ? m.username : m.displayName),
    ];
    if (waiting.isNotEmpty) {
      throw StateError('En attente : clé de ${waiting.join(', ')} indisponible (application pas à jour).');
    }
    return s.e2e.seal({'t': text, if (mk != null) 'mk': mk}, recipients);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  int get totalUnread => chats.fold(0, (a, c) => a + c.unread);

  Future<void> load() async {
    final r = await s.api.get('/api/chats');
    chats = (r['chats'] as List).map((e) => Chat.fromJson(e as Map<String, dynamic>)).toList();
    for (final c in chats) {
      for (final m in c.members) {
        if (m.publicKey.isNotEmpty) _keys[m.id] = m.publicKey;
      }
    }
    notifyListeners();
  }

  Chat? chat(String id) => chats.where((c) => c.id == id).firstOrNull;

  Future<Chat> refreshChat(String id) async {
    final r = await s.api.get('/api/chats/$id');
    final c = Chat.fromJson(r['chat'] as Map<String, dynamic>);
    for (final m in c.members) {
      if (m.publicKey.isNotEmpty) _keys[m.id] = m.publicKey;
    }
    final i = chats.indexWhere((x) => x.id == id);
    if (i >= 0) {
      c.lastMessage = chats[i].lastMessage;
      c.unread = chats[i].unread;
      chats[i] = c;
    } else {
      chats.insert(0, c);
    }
    notifyListeners();
    return c;
  }

  Future<Chat> openDirect(String userId) async {
    final r = await s.api.post('/api/chats/direct', {'userId': userId});
    final c = Chat.fromJson(r['chat'] as Map<String, dynamic>);
    await load();
    return chat(c.id) ?? c;
  }

  Future<Chat> createGroup(String title, String description, bool isPublic, List<String> memberIds) async {
    final r = await s.api.post('/api/chats/group', {'title': title, 'description': description, 'isPublic': isPublic, 'memberIds': memberIds});
    await load();
    return Chat.fromJson(r['chat'] as Map<String, dynamic>);
  }

  Future<String> _keyOf(String userId) async {
    final k = _keys[userId];
    if (k != null) return k;
    try {
      final r = await s.api.get('/api/users/$userId');
      final u = User.fromJson(r['user'] as Map<String, dynamic>);
      _keys[userId] = u.publicKey;
      return u.publicKey;
    } catch (_) {
      return '';
    }
  }

  Future<void> _decrypt(Message m) async {
    if (!m.e2e) {
      m.text = m.body;
      return;
    }
    final c = await s.e2e.open(m.body, s.me!.id, await _keyOf(m.senderId ?? ''));
    if (c == null) {
      m.unreadable = true;
      m.text = 'Message chiffré pour un autre appareil.';
      return;
    }
    m.text = c['t'] as String? ?? '';
    m.mediaKey = c['mk'] as String?;
  }

  /// Met à jour le résumé des notifications (« 10 messages non lus · 3 discussions »).
  void _refreshSummary() {
    unawaited(Notify.summary(total: totalUnread, chats: chats.where((c) => c.unread > 0).length));
  }

  Future<void> openChat(String id) async {
    openChatId = id;
    unawaited(Notify.cancel(id));
    _refreshSummary();
    final r = await s.api.get('/api/chats/$id/messages?limit=80');
    final list = <Message>[];
    for (final e in r['messages'] as List) {
      final m = Message.fromJson(e as Map<String, dynamic>);
      await _decrypt(m);
      list.add(m);
    }
    messages[id] = list;
    reads[id] = (r['reads'] as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toInt()));
    await markRead(id);
    await _loadOutbox();
    final c = chat(id);
    if (c != null) unawaited(_flushPending(c));
    notifyListeners();
  }

  void closeChat(String id) {
    if (openChatId == id) openChatId = null;
  }

  Future<void> loadOlder(String id) async {
    final list = messages[id];
    if (list == null || list.isEmpty) return;
    final r = await s.api.get('/api/chats/$id/messages?before=${list.first.id}&limit=60');
    final older = <Message>[];
    for (final e in r['messages'] as List) {
      final m = Message.fromJson(e as Map<String, dynamic>);
      await _decrypt(m);
      older.add(m);
    }
    list.insertAll(0, older);
    notifyListeners();
  }

  Future<void> markRead(String id) async {
    final list = messages[id];
    if (list == null || list.isEmpty) return;
    await s.api.post('/api/chats/$id/read', {'lastId': list.last.id});
    final c = chat(id);
    if (c != null) c.unread = 0;
    notifyListeners();
    _refreshSummary();
  }

  /// Enregistre un message envoyé par ce téléphone : il apparaît tout de suite, même si l'événement
  /// temps réel arrive en retard (ou se perd lors d'une coupure réseau).
  void _showSent(Chat c, Object? raw, {String text = '', String? mediaKey}) {
    if (raw is! Map<String, dynamic>) return;
    final m = Message.fromJson(raw);
    m.text = m.e2e ? text : m.body;
    m.mediaKey = mediaKey;
    final list = messages[c.id];
    if (list != null && !list.any((x) => x.id == m.id)) list.add(m);
    // On met à jour la discussion telle qu'elle est en mémoire (elle vient peut-être d'être rafraîchie).
    final target = chat(c.id) ?? c;
    target.lastMessage = {'id': m.id, 'kind': m.kind, 'body': m.body, 'e2e': m.e2e, 'sender_id': m.senderId};
    target.unread = 0;
    final i = chats.indexWhere((x) => x.id == target.id);
    if (i > 0) chats.removeAt(i);
    if (i != 0) chats.insert(0, target);
    notifyListeners();
  }

  /// Le réglage « messages éphémères » est enregistré sur le téléphone : une valeur laissée par une
  /// ancienne version ne doit pas bloquer l'envoi (le serveur refuse les durées qu'il ne connaît pas).
  Future<int> _checkedEphemeral(String chatId) async {
    final v = await ephemeralFor(chatId);
    if (kEphemeralChoices.any((e) => e.$1 == v)) return v;
    await setEphemeral(chatId, -1);
    return -1;
  }

  // --- Messages éphémères : réglage par discussion (-1 = désactivé, 0 = après lecture, sinon secondes) ---
  final Map<String, int> _ephemeral = {};

  Future<int> ephemeralFor(String chatId) async {
    if (_ephemeral.containsKey(chatId)) return _ephemeral[chatId]!;
    final p = await SharedPreferences.getInstance();
    return _ephemeral[chatId] = p.getInt('eph_$chatId') ?? -1;
  }

  Future<void> setEphemeral(String chatId, int v) async {
    _ephemeral[chatId] = v;
    final p = await SharedPreferences.getInstance();
    await p.setInt('eph_$chatId', v);
    notifyListeners();
  }

  /// Envoie un message (texte, photo ou vocal). Les fichiers sont chiffrés avant l'envoi si la discussion l'est.
  /// Un texte est toujours gardé dans la file d'attente : il apparaît tout de suite et part dès que possible,
  /// même si le chiffrement ou le réseau échoue pour l'instant.
  Future<void> send(Chat c, {String text = '', Uint8List? file, String kind = 'text', String mime = ''}) async {
    final eph = await _checkedEphemeral(c.id);
    if (file == null) {
      final pm = PendingMessage(
        localId: '${DateTime.now().microsecondsSinceEpoch}_${c.id.hashCode}',
        chatId: c.id,
        text: text,
        ephemeral: eph,
        createdAt: DateTime.now(),
      );
      _outbox.putIfAbsent(c.id, () => []).add(pm);
      await _saveOutbox();
      notifyListeners();
      await _flushPending(c);
      return;
    }
    String mediaPath = '';
    String? mk;
    if (c.encrypted) {
      final (enc, key) = await s.e2e.sealFile(file);
      mk = key;
      mediaPath = await s.api.upload(enc, 'f.bin', 'application/octet-stream');
    } else {
      mediaPath = await s.api.upload(file, kind == 'voice' ? 'v.m4a' : 'p.jpg', mime);
    }
    final body = c.encrypted ? await _sealText(c, text, mk: mk) : text;
    final r = await s.api.post('/api/chats/${c.id}/messages', {
      'kind': kind,
      'body': body,
      'mediaUrl': mediaPath,
      'e2e': c.encrypted,
      'ephemeral': eph < 0 ? 'none' : (eph == 0 ? 'after_read' : 'timer'),
      'ttlSeconds': eph > 0 ? eph : 0,
    });
    _showSent(c, r['message'], text: text, mediaKey: mk);
  }

  Future<void> deleteMessage(Message m) async {
    await s.api.delete('/api/messages/${m.id}');
  }

  void sendTyping(String chatId) => s.rt.send({'type': 'typing', 'chatId': chatId});

  bool someoneTyping(String chatId) {
    final now = DateTime.now();
    return typing.entries.any((e) => e.key.startsWith('$chatId:') && now.difference(e.value).inSeconds < 4);
  }

  /// Texte court affiché dans la notification (le contenu déchiffré, jamais le corps chiffré).
  String _previewOf(Message m) {
    if (m.kind == 'image') return '📷 Photo';
    if (m.kind == 'voice') return '🎤 Message vocal';
    if (m.unreadable) return '🔒 Message chiffré';
    final t = m.text.trim();
    if (t.isEmpty) return 'Nouveau message';
    return t.length > 120 ? '${t.substring(0, 120)}…' : t;
  }

  Future<void> _onEvent(Map<String, dynamic> ev) async {
    switch (ev['type']) {
      case 'message.new':
        final m = Message.fromJson(ev['message'] as Map<String, dynamic>);
        await _decrypt(m);
        final list = messages[m.chatId];
        if (list != null && !list.any((x) => x.id == m.id)) list.add(m);
        var c = chat(m.chatId);
        if (c == null) {
          await load();
          c = chat(m.chatId);
        }
        if (c != null) {
          c.lastMessage = {'id': m.id, 'kind': m.kind, 'body': m.body, 'e2e': m.e2e, 'sender_id': m.senderId};
          if (m.senderId != s.me?.id && openChatId != m.chatId) c.unread++;
          chats.remove(c);
          chats.insert(0, c);
        }
        // Notification du téléphone : uniquement pour les messages des autres, et si la
        // discussion n'est pas déjà ouverte sous les yeux de l'utilisateur.
        if (m.senderId != s.me?.id && openChatId != m.chatId) {
          var name = '';
          for (final u in c?.members ?? const <User>[]) {
            if (u.id == m.senderId) {
              name = u.displayName.isNotEmpty ? u.displayName : u.username;
              break;
            }
          }
          unawaited(
            Notify.message(
              chatId: m.chatId,
              title: c == null ? 'Nouveau message' : (c.isGroup ? '${c.title} · $name' : c.title),
              body: _previewOf(m),
              unread: c?.unread ?? 1,
              total: totalUnread,
              chats: chats.where((x) => x.unread > 0).length,
            ),
          );
        }
        typing.remove('${m.chatId}:${m.senderId}');
        if (openChatId == m.chatId && m.senderId != s.me?.id) unawaited(markRead(m.chatId));
        notifyListeners();
      case 'message.deleted':
        messages[ev['chatId']]?.removeWhere((x) => x.id == (ev['id'] as num).toInt());
        notifyListeners();
      case 'message.read':
        reads.putIfAbsent(ev['chatId'] as String, () => {})[ev['userId'] as String] = (ev['lastId'] as num).toInt();
        notifyListeners();
      case 'typing':
        typing['${ev['chatId']}:${ev['userId']}'] = DateTime.now();
        notifyListeners();
      case 'chat.updated':
        unawaited(refreshChat(ev['chatId'] as String).catchError((_) => Chat(id: ev['chatId'] as String, kind: 'group', title: '')));
      case 'contact.added':
        notifyListeners();
    }
  }

  /// Les messages éphémères disparaissent à l'heure prévue, même sans nouvelle du serveur.
  void _expire() {
    final now = DateTime.now();
    var changed = false;
    for (final list in messages.values) {
      final before = list.length;
      list.removeWhere((m) => m.expiresAt != null && m.expiresAt!.isBefore(now));
      changed |= list.length != before;
    }
    if (changed) notifyListeners();
  }

  /// Texte d'aperçu du dernier message dans la liste.
  String preview(Chat c) {
    final lm = c.lastMessage;
    if (lm == null) return c.isGroup ? (c.isPublic ? 'Groupe public' : 'Groupe privé') : 'Nouvelle discussion';
    final kind = lm['kind'] as String? ?? 'text';
    if (kind == 'image') return '📷 Photo';
    if (kind == 'voice') return '🎤 Message vocal';
    if (kind == 'system') return lm['body'] as String? ?? '';
    if (lm['e2e'] == true) {
      final list = messages[c.id];
      final m = list?.where((x) => x.id == (lm['id'] as num).toInt()).firstOrNull;
      return m?.text ?? '🔒 Message chiffré';
    }
    return lm['body'] as String? ?? '';
  }
}
