import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models.dart';
import 'session.dart';

enum CallState { idle, outgoing, incoming, active }

/// Appels audio (WebRTC) entre deux personnes. La signalisation (offre, réponse, candidats) passe par la
/// connexion temps réel ; le son passe en direct, ou par le relais TURN du serveur si les réseaux bloquent.
class Calls extends ChangeNotifier {
  final Session s;
  CallState state = CallState.idle;
  User? peer;
  bool muted = false;
  bool speaker = false;

  /// Décrochage en cours : les appuis suivants sont ignorés et l'écran affiche une progression.
  bool connecting = false;
  DateTime? startedAt;
  String status = '';
  RTCPeerConnection? _pc;
  MediaStream? _local;
  Map<String, dynamic>? _pendingOffer;

  /// Candidats réseau reçus avant que la description distante soit posée : on les garde pour plus tard
  /// (les ajouter trop tôt fait échouer la connexion et coupe l'appel).
  final List<RTCIceCandidate> _early = [];
  bool _remoteSet = false;
  StreamSubscription? _sub;
  Timer? _ringTimeout;

  Calls(this.s) {
    _sub = s.rt.events.listen((ev) {
      if (ev['type'] != 'call') return;
      final payload = ev['payload'];
      if (payload is Map<String, dynamic>) unawaited(_onSignal(ev['from'] as String, payload));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ringTimeout?.cancel();
    unawaited(_closePeer());
    super.dispose();
  }

  void _signal(String to, Map<String, dynamic> payload) => s.rt.send({'type': 'call', 'to': to, 'payload': payload});

  Future<void> _setupPeer() async {
    await _closePeer();
    final ice = await s.api.get('/api/turn');
    final pc = await createPeerConnection({'iceServers': ice['iceServers'], 'sdpSemantics': 'unified-plan'});
    _pc = pc;
    _remoteSet = false;
    final local = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    _local = local;
    for (final t in local.getAudioTracks()) {
      await pc.addTrack(t, local);
    }
    pc.onIceCandidate = (c) {
      final p = peer;
      if (p == null || c.candidate == null) return;
      _signal(p.id, {'kind': 'ice', 'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});
    };
    pc.onConnectionState = (st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        state = CallState.active;
        connecting = false;
        startedAt ??= DateTime.now();
        status = '';
        notifyListeners();
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _end('Connexion perdue.');
      }
    };
    pc.onIceConnectionState = (st) {
      if (st == RTCIceConnectionState.RTCIceConnectionStateFailed) _end('Connexion perdue.');
    };
    // Le son sort par l'écouteur tant que le haut-parleur n'est pas demandé.
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
  }

  Future<void> _closePeer() async {
    final pc = _pc;
    _pc = null;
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
      await _setupPeer();
      if (state != CallState.outgoing) return; // raccroché pendant la préparation
      final offer = await _pc!.createOffer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(offer);
      if (state != CallState.outgoing) return;
      _signal(u.id, {'kind': 'offer', 'sdp': offer.sdp, 'name': s.me?.displayName ?? ''});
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
    connecting = true;
    status = 'Connexion…';
    notifyListeners();
    try {
      await _setupPeer();
      await _pc!.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String, 'offer'));
      _remoteSet = true;
      await _flushEarly();
      final answer = await _pc!.createAnswer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(answer);
      final p = peer;
      if (p == null) return;
      _signal(p.id, {'kind': 'answer', 'sdp': answer.sdp});
      _ringTimeout?.cancel();
      _ringTimeout = null;
      status = 'Connexion…';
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
        case 'answer':
          if (peer?.id != from || _pc == null) return;
          _ringTimeout?.cancel();
          _ringTimeout = null;
          await _pc!.setRemoteDescription(RTCSessionDescription(p['sdp'] as String, 'answer'));
          _remoteSet = true;
          await _flushEarly();
          status = 'Connexion…';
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
      if (kind != 'ice' && peer?.id == from) _end('Appel interrompu.');
    }
  }

  void _end(String reason) {
    _ringTimeout?.cancel();
    _ringTimeout = null;
    unawaited(_closePeer());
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
