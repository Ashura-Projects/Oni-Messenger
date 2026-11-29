import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import 'notify.dart';

/// Notifications poussées par Firebase : elles arrivent même application fermée, sans dépendre de la
/// connexion temps réel. Tant que la configuration Firebase (google-services.json) n'est pas en
/// place, tout ce module reste inactif et l'application fonctionne comme avant.
class Push {
  static bool active = false;
  static String? _token;
  static Future<void> Function(String token)? _register;

  /// À appeler au démarrage : initialise Firebase et enregistre le téléphone auprès du serveur.
  static Future<void> init(Future<void> Function(String token) register) async {
    _register = register;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      return; // pas de configuration Firebase : push désactivé
    }
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      FirebaseMessaging.onBackgroundMessage(pushBackground);
      // Application au premier plan : la connexion temps réel s'occupe déjà des notifications,
      // on n'affiche donc rien ici pour éviter les doublons.
      final token = await messaging.getToken();
      _token = token;
      if (token != null && token.isNotEmpty) await register(token);
      messaging.onTokenRefresh.listen((t) {
        _token = t;
        if (t.isNotEmpty) register(t);
      });
      active = true;
    } catch (_) {
      /* Firebase présent mais refusé : on continue sans push */
    }
  }

  /// Renvoie le jeton au serveur (après une connexion, par exemple).
  static Future<void> sync() async {
    final token = _token;
    final register = _register;
    if (token != null && token.isNotEmpty && register != null) {
      try {
        await register(token);
      } catch (_) {}
    }
  }

  /// Affiche la notification correspondant à un message poussé par le serveur.
  static Future<void> show(Map<String, dynamic> data) async {
    final type = '${data['type'] ?? ''}';
    if (type == 'call') {
      Uint8List? photo;
      final avatar = '${data['avatar'] ?? ''}';
      if (avatar.isNotEmpty) {
        try {
          final r = await http.get(Uri.parse(mediaUrl(avatar))).timeout(const Duration(seconds: 4));
          if (r.statusCode == 200) photo = r.bodyBytes;
        } catch (_) {
          /* photo indisponible : la notification s'affiche sans */
        }
      }
      await Notify.incomingCall(
        peerId: '${data['peerId'] ?? ''}',
        name: '${data['name'] ?? ''}',
        username: '${data['username'] ?? ''}',
        avatar: photo,
        video: data['video'] == '1',
      );
      return;
    }
    if (type == 'message') {
      await Notify.message(
        chatId: '${data['chatId'] ?? ''}',
        title: '${data['title'] ?? 'Nouveau message'}',
        body: '${data['body'] ?? 'Nouveau message'}',
      );
      return;
    }
    if (type == 'like' || type == 'comment') {
      await Notify.simple(
        title: '${data['title'] ?? 'Oni-Messenger'}',
        body: '${data['body'] ?? ''}',
        id: (data['postId'] ?? type).hashCode & 0x7fffffff,
      );
    }
  }
}

/// Android appelle cette fonction dans un isolate séparé quand une notification arrive alors que
/// l'application est fermée.
@pragma('vm:entry-point')
Future<void> pushBackground(RemoteMessage message) async {
  await Push.show(message.data);
}
