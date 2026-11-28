import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';

/// Connexion temps réel (WebSocket) avec reconnexion automatique et « ping » régulier.
class Realtime {
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _ch;
  Timer? _ping;
  Timer? _retry;
  String? _token;
  bool connected = false;
  void Function()? onReconnect;

  Stream<Map<String, dynamic>> get events => _events.stream;

  void connect(String token) {
    _token = token;
    _open();
  }

  void _open() {
    if (_token == null) return;
    try {
      _ch = WebSocketChannel.connect(Uri.parse('$kWsServer?token=$_token'));
    } catch (_) {
      _scheduleRetry();
      return;
    }
    _ch!.ready.then((_) {
      final first = !connected;
      connected = true;
      if (first) onReconnect?.call();
    }).catchError((_) => _scheduleRetry());
    _ch!.stream.listen(
      (data) {
        try {
          _events.add(jsonDecode(data as String) as Map<String, dynamic>);
        } catch (_) {}
      },
      onDone: _scheduleRetry,
      onError: (_) => _scheduleRetry(),
    );
    _ping?.cancel();
    _ping = Timer.periodic(const Duration(seconds: 25), (_) => send({'type': 'ping'}));
  }

  void _scheduleRetry() {
    connected = false;
    _ping?.cancel();
    if (_token == null) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), _open);
  }

  void send(Map<String, dynamic> ev) {
    try {
      _ch?.sink.add(jsonEncode(ev));
    } catch (_) {}
  }

  void close() {
    _token = null;
    _ping?.cancel();
    _retry?.cancel();
    _ch?.sink.close();
    connected = false;
  }
}
