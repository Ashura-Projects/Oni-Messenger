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
  DateTime? startedAt;
  String status = '';
  RTCPeerConnection? _pc;
  MediaStream? _local;
  Map<String, dynamic>? _pendingOffer;
  final List<RTCIceCandidate> _early = [];
  StreamSubscription? _sub;
  Timer? _ringTimeout;

  Calls(this.s) {
    _sub = s.rt.events.listen((ev) {
      if (ev['type'] == 'call') _onSignal(ev['from'] as String, ev['payload'] as Map<String, dynamic>);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _signal(String to, Map<String, dynamic> payload) => s.rt.send({'type': 'call', 'to': to, 'payload': payload});

  Future<void> _setupPeer() async {
    final ice = await s.api.get('/api/turn');
    _pc = await createPeerConnection({'iceServers': ice['iceServers'], 'sdpSemantics': 'unified-plan'});
    _local = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    for (final t in _local!.getAudioTracks()) {
      await _pc!.addTrack(t, _local!);
    }
    _pc!.onIceCandidate = (c) {
      if (peer != null && c.candidate != null) {
        _signal(peer!.id, {'kind': 'ice', 'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});
      }
    };
    _pc!.onConnectionState = (st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        state = CallState.active;
        startedAt ??= DateTime.now();
        status = '';
        notifyListeners();
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _end('Connexion perdue.');
      }
    };
  }

  /// Appeler quelqu'un.
  Future<void> call(User u) async {
    if (state != CallState.idle) return;
    peer = u;
    state = CallState.outgoing;
    status = 'Appel en cours…';
    notifyListeners();
    try {
      await _setupPeer();
      final offer = await _pc!.createOffer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(offer);
      _signal(u.id, {'kind': 'offer', 'sdp': offer.sdp, 'name': s.me?.displayName ?? ''});
      _ringTimeout = Timer(const Duration(seconds: 45), () {
        if (state == CallState.outgoing) hangup(reason: 'Pas de réponse.');
      });
    } catch (e) {
      _end('Micro indisponible ou réseau absent.');
    }
  }

  Future<void> accept() async {
    if (state != CallState.incoming || _pendingOffer == null) return;
    status = 'Connexion…';
    notifyListeners();
    try {
      await _setupPeer();
      await _pc!.setRemoteDescription(RTCSessionDescription(_pendingOffer!['sdp'] as String, 'offer'));
      for (final c in _early) {
        await _pc!.addCandidate(c);
      }
      _early.clear();
      final answer = await _pc!.createAnswer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(answer);
      _signal(peer!.id, {'kind': 'answer', 'sdp': answer.sdp});
    } catch (_) {
      hangup(reason: 'Micro indisponible.');
    }
  }

  void hangup({String reason = 'Appel terminé.'}) {
    if (peer != null) _signal(peer!.id, {'kind': 'hangup'});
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
    await Helper.setSpeakerphoneOn(speaker);
    notifyListeners();
  }

  Future<void> _onSignal(String from, Map<String, dynamic> p) async {
    switch (p['kind']) {
      case 'offer':
        if (state != CallState.idle) {
          _signal(from, {'kind': 'busy'});
          return;
        }
        _pendingOffer = p;
        try {
          final r = await s.api.get('/api/users/$from');
          peer = User.fromJson(r['user'] as Map<String, dynamic>);
        } catch (_) {
          peer = User(id: from, username: '', displayName: p['name'] as String? ?? 'Inconnu');
        }
        state = CallState.incoming;
        status = 'Appel entrant';
        notifyListeners();
      case 'answer':
        if (peer?.id != from || _pc == null) return;
        _ringTimeout?.cancel();
        await _pc!.setRemoteDescription(RTCSessionDescription(p['sdp'] as String, 'answer'));
        status = 'Connexion…';
        notifyListeners();
      case 'ice':
        final c = RTCIceCandidate(p['candidate'] as String?, p['sdpMid'] as String?, (p['sdpMLineIndex'] as num?)?.toInt());
        if (_pc == null || state == CallState.incoming) {
          _early.add(c);
        } else {
          await _pc!.addCandidate(c);
        }
      case 'hangup':
        if (peer?.id == from) _end('Appel terminé.');
      case 'busy':
        if (peer?.id == from) _end('Occupé.');
      case 'unavailable':
        if (peer?.id == from) _end('Indisponible (application fermée).');
    }
  }

  void _end(String reason) {
    _ringTimeout?.cancel();
    _local?.getTracks().forEach((t) => t.stop());
    _local?.dispose();
    _pc?.close();
    _pc = null;
    _local = null;
    _pendingOffer = null;
    _early.clear();
    state = CallState.idle;
    status = reason;
    startedAt = null;
    muted = false;
    speaker = false;
    notifyListeners();
  }
}
