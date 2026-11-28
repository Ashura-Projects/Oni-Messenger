import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';

/// Connexion temps réel (WebSocket) avec reconnexion automatique et « ping » régulier.
class Realtime {
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _ch;
  StreamSubscription? _sub;
  Timer? _ping;
  Timer? _retry;
  String? _token;
  int _gen = 0; // numéro de la connexion courante : ignore les événements des anciennes
  int _failures = 0;
  bool connected = false;
  void Function()? onReconnect;

  Stream<Map<String, dynamic>> get events => _events.stream;

  void connect(String token) {
    _token = token;
    _failures = 0;
    _closeChannel();
    _open();
  }

  void _closeChannel() {
    _ping?.cancel();
    _ping = null;
    _sub?.cancel();
    _sub = null;
    final ch = _ch;
    _ch = null;
    if (ch != null) {
      try {
        ch.sink.close();
      } catch (_) {}
    }
  }

  void _open() {
    final token = _token;
    if (token == null) return;
    _retry?.cancel();
    _retry = null;
    _closeChannel();
    final gen = ++_gen;
    WebSocketChannel ch;
    try {
      ch = WebSocketChannel.connect(Uri.parse('$kWsServer?token=$token'));
    } catch (_) {
      _scheduleRetry(gen);
      return;
    }
    _ch = ch;
    ch.ready.then((_) {
      if (gen != _gen) return;
      final first = !connected;
      _failures = 0;
      connected = true;
      if (first) onReconnect?.call();
      _ping?.cancel();
      _ping = Timer.periodic(const Duration(seconds: 25), (_) => send({'type': 'ping'}));
    }).catchError((_) {
      if (gen == _gen) _scheduleRetry(gen);
    });
    _sub = ch.stream.listen(
      (data) {
        if (gen != _gen) return;
        try {
          final ev = jsonDecode(data as String);
          if (ev is Map<String, dynamic>) _events.add(ev);
        } catch (_) {}
      },
      onDone: () => _scheduleRetry(gen),
      onError: (_) => _scheduleRetry(gen),
      cancelOnError: true,
    );
  }

  void _scheduleRetry(int gen) {
    if (gen != _gen) return;
    connected = false;
    _closeChannel();
    if (_token == null) return;
    _retry?.cancel();
    const waits = [1, 2, 3, 5, 8];
    _retry = Timer(Duration(seconds: waits[_failures < waits.length ? _failures : waits.length - 1]), _open);
    _failures++;
  }

  bool send(Map<String, dynamic> ev) {
    final ch = _ch;
    if (ch == null) return false;
    try {
      ch.sink.add(jsonEncode(ev));
      return true;
    } catch (_) {
      return false;
    }
  }

  void close() {
    _token = null;
    _gen++;
    _retry?.cancel();
    _retry = null;
    _closeChannel();
    connected = false;
  }
}
