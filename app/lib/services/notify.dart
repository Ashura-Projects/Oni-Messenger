import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notifications du téléphone : un nouveau message reçu hors de la discussion ouverte affiche une
/// notification ; la toucher ouvre la discussion.
class Notify {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static void Function(String chatId)? onOpen;

  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          final chatId = response.payload;
          if (chatId != null && chatId.isNotEmpty) onOpen?.call(chatId);
        },
      );
      // Android 13+ : l'utilisateur doit autoriser les notifications (une seule fois).
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    } catch (_) {
      /* plateforme sans notifications : l'application continue normalement */
    }
  }

  static Future<void> message({required String chatId, required String title, required String body}) async {
    try {
      await init();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'messages',
          'Messages',
          channelDescription: 'Nouveaux messages reçus',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          styleInformation: BigTextStyleInformation(''),
        ),
      );
      // Un identifiant par discussion : la notification se met à jour au lieu de s'empiler.
      await _plugin.show(
        id: chatId.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
        payload: chatId,
      );
    } catch (_) {
      /* notifications refusées ou indisponibles : on n'empêche pas l'application de fonctionner */
    }
  }

  static Future<void> cancel(String chatId) async {
    try {
      await _plugin.cancel(id: chatId.hashCode & 0x7fffffff);
    } catch (_) {}
  }
}
