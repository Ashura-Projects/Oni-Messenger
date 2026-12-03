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

  /// Connexion avec le compte du site Ashura (pseudo ou email) : un seul compte pour toutes les apps.
  Future<void> login(String login, String password) async {
    final r = await api.post('/api/login', {'login': login, 'password': password});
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
    await ensurePublicKey();
    rt.connect(api.token!);
  }

  /// Garantit une paire de clés utilisable sur cet appareil et que le serveur connaît la clé publique
  /// (elle peut être absente ou abîmée après une réinstallation ou un ancien format).
  Future<String> ensurePublicKey() async {
    final u = me;
    if (u == null) return '';
    final pub = await e2e.ensure(u.id);
    if (pub.isNotEmpty && u.publicKey != pub) {
      try {
        final r = await api.patch('/api/me', {'publicKey': pub});
        me = User.fromJson(r['user'] as Map<String, dynamic>);
        notifyListeners();
      } catch (_) {
        /* hors ligne : la clé sera renvoyée à la prochaine connexion */
      }
    }
    return pub;
  }

  Future<void> updateProfile(Map<String, dynamic> fields) async {
    final r = await api.patch('/api/me', fields);
    me = User.fromJson(r['user'] as Map<String, dynamic>);
    notifyListeners();
  }

  Future<void> logout() async {
    rt.close();
    // Ferme aussi la session côté site (le jeton y est supprimé) ; sans réseau, la session locale suffit.
    try {
      await api.post('/api/logout');
    } catch (_) {
      /* hors ligne */
    }
    await _store.delete(key: 'token');
    api.token = null;
    me = null;
    notifyListeners();
  }
}
