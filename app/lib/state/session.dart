import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/e2e.dart';
import '../services/realtime.dart';

/// Compte connecté : jeton, profil, clés de chiffrement de l'appareil, connexion temps réel.
class Session extends ChangeNotifier {
  final api = Api();
  final rt = Realtime();
  final e2e = E2E();
  static const _store = FlutterSecureStorage();

  User? me;
  bool ready = false;

  bool get loggedIn => me != null;

  /// Au démarrage : reprend la session enregistrée.
  Future<void> restore() async {
    final token = await _store.read(key: 'token');
    if (token != null) {
      api.token = token;
      try {
        final r = await api.get('/api/me');
        await _start(User.fromJson(r['user'] as Map<String, dynamic>));
      } on ApiError {
        api.token = null;
      }
    }
    ready = true;
    notifyListeners();
  }

  Future<void> login(String username, String password) async {
    final r = await api.post('/api/login', {'username': username, 'password': password});
    await _afterAuth(r);
  }

  Future<void> register(String username, String displayName, String password) async {
    final r = await api.post('/api/register', {'username': username, 'displayName': displayName, 'password': password});
    await _afterAuth(r);
  }

  Future<void> _afterAuth(Map<String, dynamic> r) async {
    api.token = r['token'] as String;
    await _store.write(key: 'token', value: api.token);
    await _start(User.fromJson(r['user'] as Map<String, dynamic>));
    notifyListeners();
  }

  Future<void> _start(User u) async {
    me = u;
    await e2e.load(u.id);
    if (u.publicKey != e2e.publicKeyB64) {
      final r = await api.patch('/api/me', {'publicKey': e2e.publicKeyB64});
      me = User.fromJson(r['user'] as Map<String, dynamic>);
    }
    rt.connect(api.token!);
  }

  Future<void> updateProfile(Map<String, dynamic> fields) async {
    final r = await api.patch('/api/me', fields);
    me = User.fromJson(r['user'] as Map<String, dynamic>);
    notifyListeners();
  }

  Future<void> logout() async {
    rt.close();
    await _store.delete(key: 'token');
    api.token = null;
    me = null;
    notifyListeners();
  }
}
