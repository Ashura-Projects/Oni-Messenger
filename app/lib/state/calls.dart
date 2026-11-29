import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models.dart';
import '../services/nav.dart';
import '../services/notify.dart';
import 'session.dart';

enum CallState { idle, outgoing, incoming, active }

/// Appels audio (WebRTC) entre deux personnes. La signalisation (offre, réponse, candidats) passe par la
/// connexion temps réel ; le son passe en direct, ou par le relais TURN du serveur si les réseaux bloquent.
class Calls extends ChangeNotifier with WidgetsBindingObserver {
  final Session s;
  CallState state = CallState.idle;
  User? peer;
  bool muted = false;
  bool speaker = false;

  /// L'application est-elle visible ? La notification d'appel en cours ne s'affiche qu'en dehors.
  bool _appVisible = true;

  /// Photo de l'interlocuteur, gardée pour la notification d'appel en cours.
  Uint8List? _avatar;
  bool _avatarTried = false;

  /// Décrochage en cours : les appuis suivants sont ignorés et l'écran affiche une progression.
  bool connecting = false;
  DateTime? startedAt;
  String status = '';
  RTCPeerConnection? _pc;
  MediaStream? _local;
  Map<String, dynamic>? _pendingOffer;

  /// Décrochage demandé depuis la notification avant que l'offre soit arrivée (application qui
  /// vient d'être ouverte).
  bool _wantAccept = false;
  String _wantPeer = '';
  Timer? _wantTimer;

  /// Candidats réseau reçus avant que la description distante soit posée : on les garde pour plus tard
  /// (les ajouter trop tôt fait échouer la connexion et coupe l'appel).
  final List<RTCIceCandidate> _early = [];
  bool _remoteSet = false;
  StreamSubscription? _sub;
  Timer? _ringTimeout;
  Timer? _connectTimeout;
  List<Map<String, dynamic>>? _iceServers;
  Future<RTCPeerConnection>? _preparing;
  int _gen = 0;

  Calls(this.s) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appVisible = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _sub = s.rt.events.listen((ev) {
      if (ev['type'] != 'call') return;
      final payload = ev['payload'];
      if (payload is Map<String, dynamic>) unawaited(_onSignal(ev['from'] as String, payload));
    });
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _ringTimeout?.cancel();
    _connectTimeout?.cancel();
    unawaited(Notify.cancelActiveCall());
    unawaited(_reset());
    super.dispose();
  }

  /// Passage en arrière-plan / retour à l'écran : l'appel garde une notification avec sa durée
  /// tant que l'application n'est pas affichée, et reprend le plein écran quand on y revient.
  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    _appVisible = st == AppLifecycleState.resumed;
    if (_appVisible && state != CallState.idle) CallRoute.open();
    unawaited(_syncCallNotification());
  }

  /// Notification « appel en cours » : photo, durée (chronomètre) et bouton « Raccrocher », hors de
  /// l'application. Toucher la notification ramène l'appel en pleine page.
  Future<void> _syncCallNotification() async {
    final p = peer;
    if (_appVisible || p == null || state == CallState.idle) {
      await Notify.cancelActiveCall();
      return;
    }
    if (state != CallState.active) return; // sonnerie ou appel sortant : notification déjà affichée
    if (_avatar == null && !_avatarTried) {
      _avatarTried = true;
      final url = p.avatarUrl;
      if (url.isNotEmpty) {
        try {
          _avatar = await s.api.download(url);
        } catch (_) {
          /* photo indisponible : la notification s'affiche sans */
        }
      }
    }
    await Notify.activeCall(
      peerId: p.id,
      name: p.displayName,
      username: p.username,
      avatar: _avatar,
      since: startedAt ?? DateTime.now(),
    );
  }

  bool _signal(String to, Map<String, dynamic> payload) => s.rt.send({'type': 'call', 'to': to, 'payload': payload});

  /// Serveurs ICE : ceux du serveur (TURN + STUN), gardés en mémoire pour ne pas les redemander à
  /// chaque appel, avec un STUN public de secours si le serveur ne répond pas.
  Future<List<Map<String, dynamic>>> _ice() async {
    final cached = _iceServers;
    if (cached != null) return cached;
    try {
      final r = await s.api.get('/api/turn');
      final list = (r['iceServers'] as List?)?.cast<Map<String, dynamic>>();
      if (list != null && list.isNotEmpty) return _iceServers = list;
    } catch (_) {
      /* serveur injoignable : le STUN public ci-dessous suffit parfois */
    }
    return _iceServers = [
      {
        'urls': ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'],
      },
    ];
  }

  /// Le téléphone doit-il autoriser le micro ? (demandé tôt pour que décrocher soit rapide)
  Future<bool> _ensureMic() async {
    try {
      final st = await Permission.microphone.status;
      if (st.isGranted || st.isLimited) return true;
      final r = await Permission.microphone.request();
      return r.isGranted || r.isLimited;
    } catch (_) {
      return true; // pas d'API de permission ici : getUserMedia tranchera
    }
  }

  /// Crée (une seule fois) la connexion pair-à-pair, sans ouvrir le micro.
  Future<RTCPeerConnection> _peer() async {
    final existing = _pc;
    if (existing != null) return existing;
    final running = _preparing;
    if (running != null) return running;
    final gen = _gen;
    final future = _createPeer();
    _preparing = future;
    try {
      final pc = await future;
      if (gen != _gen) {
        // Appel raccroché pendant la préparation : on jette la connexion créée entre-temps.
        try {
          await pc.close();
        } catch (_) {}
        throw StateError('appel annulé');
      }
      _pc = pc;
      return pc;
    } finally {
      _preparing = null;
    }
  }

  Future<RTCPeerConnection> _createPeer() async {
    final ice = await _ice();
    final pc = await createPeerConnection({'iceServers': ice, 'sdpSemantics': 'unified-plan'});
    _remoteSet = false;
    pc.onIceCandidate = (c) {
      final p = peer;
      if (p == null || c.candidate == null || state == CallState.idle) return;
      _signal(p.id, {'kind': 'ice', 'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});
    };
    pc.onConnectionState = (st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _connectTimeout?.cancel();
        _connectTimeout = null;
        state = CallState.active;
        connecting = false;
        startedAt ??= DateTime.now();
        status = '';
        notifyListeners();
        unawaited(_syncCallNotification());
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _end('Connexion perdue.');
      }
    };
    pc.onIceConnectionState = (st) {
      if (st == RTCIceConnectionState.RTCIceConnectionStateFailed) _end('Connexion perdue.');
    };
    return pc;
  }

  /// Ouvre le micro et l'ajoute à la connexion.
  Future<bool> _openMic(RTCPeerConnection pc) async {
    if (!await _ensureMic()) return false;
    final local = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    _local = local;
    for (final t in local.getAudioTracks()) {
      await pc.addTrack(t, local);
    }
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    return true;
  }

  Future<void> _reset() async {
    _gen++;
    final pc = _pc;
    _pc = null;
    _preparing = null;
    _remoteSet = false;
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      try {
        t.stop();
      } catch (_) {}
    }
    try {
      await _local?.dispose();
    } catch (_) {}
    _local = null;
    if (pc != null) {
      try {
        await pc.close();
      } catch (_) {}
    }
  }

  Future<void> _flushEarly() async {
    final pending = List<RTCIceCandidate>.of(_early);
    _early.clear();
    for (final c in pending) {
      try {
        await _pc?.addCandidate(c);
      } catch (_) {}
    }
  }

  /// Attend que le temps réel soit connecté (après un retour au premier plan, le socket peut être
  /// en cours de reconnexion : sans lui, l'appel partirait dans le vide).
  Future<bool> _waitRealtime() async {
    final end = DateTime.now().add(const Duration(seconds: 3));
    while (!s.rt.connected && DateTime.now().isBefore(end)) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
    return s.rt.connected;
  }

  void _startConnectTimeout() {
    _connectTimeout?.cancel();
    _connectTimeout = Timer(const Duration(seconds: 20), () {
      if (state != CallState.active) hangup(reason: 'Connexion impossible : relais d\'appels injoignable.');
    });
  }

  /// Appeler quelqu'un.
  Future<void> call(User u) async {
    if (state != CallState.idle) return;
    peer = u;
    state = CallState.outgoing;
    status = 'Appel en cours…';
    connecting = false;
    muted = false;
    speaker = false;
    startedAt = null;
    notifyListeners();
    try {
      unawaited(_ice()); // précharge les serveurs ICE pendant l'affichage de l'écran
      final pc = await _peer();
      if (!await _openMic(pc)) {
        _end('Autorisez le micro pour appeler.');
        return;
      }
      if (state != CallState.outgoing) return; // raccroché pendant la préparation
      final offer = await pc.createOffer({'offerToReceiveAudio': true});
      await pc.setLocalDescription(offer);
      if (state != CallState.outgoing) return;
      if (!await _waitRealtime()) {
        _end('Pas de connexion au service d\'appels. Réessayez.');
        return;
      }
      if (!_signal(u.id, {'kind': 'offer', 'sdp': offer.sdp, 'name': s.me?.displayName ?? ''})) {
        _end('Pas de connexion au service d\'appels.');
        return;
      }
      _ringTimeout?.cancel();
      _ringTimeout = Timer(const Duration(seconds: 45), () {
        if (state == CallState.outgoing) hangup(reason: 'Pas de réponse.');
      });
    } catch (_) {
      _end('Micro indisponible ou réseau absent.');
    }
  }

  /// Décrocher. Plusieurs appuis rapides ne lancent qu'une seule connexion.
  Future<void> accept() async {
    if (state != CallState.incoming || connecting) return;
    final offer = _pendingOffer;
    if (offer == null) return;
    unawaited(Notify.cancelCall()); // la sonnerie s'arrête dès qu'on décroche
    connecting = true;
    status = 'Connexion…';
    notifyListeners();
    try {
      final pc = await _peer(); // déjà préparée pendant la sonnerie
      if (!await _openMic(pc)) {
        hangup(reason: 'Autorisez le micro pour décrocher.');
        return;
      }
      await pc.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String, 'offer'));
      _remoteSet = true;
      await _flushEarly();
      final answer = await pc.createAnswer({'offerToReceiveAudio': true});
      await pc.setLocalDescription(answer);
      final p = peer;
      if (p == null) return;
      if (!_signal(p.id, {'kind': 'answer', 'sdp': answer.sdp})) {
        hangup(reason: 'Pas de connexion au service d\'appels.');
        return;
      }
      _ringTimeout?.cancel();
      _ringTimeout = null;
      status = 'Connexion…';
      _startConnectTimeout();
    } catch (_) {
      hangup(reason: 'Micro indisponible.');
      return;
    } finally {
      connecting = false;
      if (state != CallState.idle) notifyListeners();
    }
  }

  void hangup({String reason = 'Appel terminé.'}) {
    final p = peer;
    if (p != null && state != CallState.idle) _signal(p.id, {'kind': 'hangup'});
    _end(reason);
  }

  void toggleMute() {
    muted = !muted;
    for (final t in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    speaker = !speaker;
    try {
      await Helper.setSpeakerphoneOn(speaker);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _onSignal(String from, Map<String, dynamic> p) async {
    final kind = p['kind'];
    try {
      switch (kind) {
        case 'offer':
          // Offre renouvelée pour un appel déjà en sonnerie (l'appelé vient de se connecter après
          // avoir reçu la notification) : on la remplace par la plus fraîche.
          if (state == CallState.incoming && peer?.id == from) {
            _pendingOffer = p;
            if (p['resumed'] == true) _signal(from, {'kind': 'resume'});
            return;
          }
          if (state != CallState.idle) {
            _signal(from, {'kind': 'busy'});
            return;
          }
          _pendingOffer = p;
          _early.clear();
          try {
            final r = await s.api.get('/api/users/$from');
            peer = User.fromJson(r['user'] as Map<String, dynamic>);
          } catch (_) {
            peer = User(id: from, username: '', displayName: p['name'] as String? ?? 'Inconnu');
          }
          state = CallState.incoming;
          connecting = false;
          status = 'Appel entrant';
          _ringTimeout?.cancel();
          _ringTimeout = Timer(const Duration(seconds: 60), () {
            if (state == CallState.incoming) {
              _signal(from, {'kind': 'hangup'});
              _end('Appel manqué.');
            }
          });
          notifyListeners();
          // Sonnerie et écran d'appel même application fermée : plein écran si le téléphone est
          // verrouillé, bandeau avec « Répondre » / « Raccrocher » si une autre application est ouverte.
          unawaited(_ring(from, p['name'] as String? ?? ''));
          // Pendant la sonnerie : on prépare la connexion et on demande le micro pour que
          // « Décrocher » soit quasi instantané.
          unawaited(_peer().then((_) {}, onError: (_) {}));
          unawaited(_ensureMic());
          // Appel reçu alors que l'application était fermée : on demande tout de suite à l'appelant
          // une offre fraîche (ses candidats réseau ont été perdus pendant l'ouverture).
          if (p['resumed'] == true) _signal(from, {'kind': 'resume'});
          if (_wantAccept && (_wantPeer.isEmpty || _wantPeer == from)) {
            _wantAccept = false;
            _wantTimer?.cancel();
            unawaited(accept());
          }
        case 'resume':
          // L'appelé vient de se connecter (application fermée au moment de l'appel) : on renégocie.
          if (state != CallState.outgoing || peer?.id != from) return;
          final resumed = await _peer();
          final fresh = await resumed.createOffer({'offerToReceiveAudio': true, 'iceRestart': true});
          await resumed.setLocalDescription(fresh);
          _signal(from, {'kind': 'offer', 'sdp': fresh.sdp, 'name': s.me?.displayName ?? ''});
        case 'answer':
          final pc = _pc;
          if (peer?.id != from || pc == null) return;
          _ringTimeout?.cancel();
          _ringTimeout = null;
          await pc.setRemoteDescription(RTCSessionDescription(p['sdp'] as String, 'answer'));
          _remoteSet = true;
          await _flushEarly();
          status = 'Connexion…';
          _startConnectTimeout();
          notifyListeners();
        case 'ice':
          // Un candidat arrive souvent avant la réponse (ou avant l'offre) : on le met de côté.
          final c = RTCIceCandidate(p['candidate'] as String?, p['sdpMid'] as String?, (p['sdpMLineIndex'] as num?)?.toInt());
          if (_pc == null || !_remoteSet) {
            _early.add(c);
            return;
          }
          try {
            await _pc!.addCandidate(c);
          } catch (_) {
            /* candidat tardif ignoré */
          }
        case 'hangup':
          if (peer?.id == from) _end('Appel terminé.');
        case 'busy':
          if (peer?.id == from) _end('Occupé.');
        case 'unavailable':
          if (peer?.id == from) _end('Indisponible (application fermée).');
      }
    } catch (_) {
      // Une signalisation abîmée ne doit pas laisser l'application plantée sur un appel fantôme.
      if (kind != 'ice' && kind != 'offer' && peer?.id == from) _end('Appel interrompu.');
    }
  }

  /// Sonnerie de l'appel entrant, avec le nom, le pseudo et la photo de l'appelant.
  Future<void> _ring(String from, String fallbackName) async {
    final u = peer;
    Uint8List? photo;
    final url = u?.avatarUrl ?? '';
    if (url.isNotEmpty) {
      try {
        photo = await s.api.download(url);
        if (photo != null) {
          _avatar = photo; // déjà téléchargée : la notification d'appel en cours la réutilise
          _avatarTried = true;
        }
      } catch (_) {
        /* photo indisponible : la notification s'affiche sans */
      }
    }
    if (state != CallState.incoming) return; // appel déjà terminé ou décroché
    final name = (u != null && u.displayName.isNotEmpty)
        ? u.displayName
        : (u != null && u.username.isNotEmpty ? u.username : (fallbackName.isNotEmpty ? fallbackName : 'Appel entrant'));
    await Notify.incomingCall(peerId: from, name: name, username: u?.username ?? '', avatar: photo);
  }

  /// Bouton « Répondre » / « Raccrocher » d'une notification d'appel, ou de la notification
  /// d'appel en cours.
  void handleNotificationAction(String action, String peerId) {
    if (action == 'decline' || action == 'hangup') {
      if (state != CallState.idle && (peer == null || peer?.id == peerId)) {
        hangup(reason: 'Appel refusé.');
      } else if (state == CallState.idle) {
        // Notification d'un appel déjà terminé : on la retire, rien d'autre à faire.
        _wantAccept = false;
        _wantTimer?.cancel();
        unawaited(Notify.cancelCall());
      }
      return;
    }
    if (action != 'accept') return;
    if (state == CallState.incoming && peer?.id == peerId) {
      unawaited(accept());
      return;
    }
    // L'offre n'est pas encore arrivée (application qui vient d'être ouverte par « Répondre ») :
    // on décrochera dès sa réception, sans perdre l'appui.
    _wantAccept = true;
    _wantPeer = peerId;
    _wantTimer?.cancel();
    _wantTimer = Timer(const Duration(seconds: 20), () => _wantAccept = false);
  }

  void _end(String reason) {
    unawaited(Notify.cancelCall());
    unawaited(Notify.cancelActiveCall());
    _avatar = null;
    _avatarTried = false;
    _wantAccept = false;
    _wantTimer?.cancel();
    _wantTimer = null;
    _ringTimeout?.cancel();
    _ringTimeout = null;
    _connectTimeout?.cancel();
    _connectTimeout = null;
    unawaited(_reset());
    _early.clear();
    _pendingOffer = null;
    state = CallState.idle;
    status = reason;
    startedAt = null;
    muted = false;
    speaker = false;
    connecting = false;
    notifyListeners();
  }
}
