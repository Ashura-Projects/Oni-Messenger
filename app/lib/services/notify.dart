import 'dart:typed_data';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Appui sur « Répondre » / « Raccrocher » alors que l'application est en arrière-plan : Android
/// exécute ce code dans un isolate séparé, qui transmet l'action à l'application par un port.
@pragma('vm:entry-point')
void notificationActionBackground(NotificationResponse response) {
  final port = IsolateNameServer.lookupPortByName(Notify.actionPort);
  port?.send({'action': response.actionId, 'peerId': _peerOf(response.payload)});
}

String _peerOf(String? payload) => (payload ?? '').replaceFirst('call:', '');

/// Notifications du téléphone : messages avec compteur de non-lus, et appels entrants comme un
/// appel de téléphone (plein écran si verrouillé, bandeau avec « Répondre » / « Raccrocher » sinon).
class Notify {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  /// Port qui reçoit les boutons d'appel depuis l'isolate des notifications.
  static const actionPort = 'oni.call.actions';

  /// Toucher une notification de message : ouvre la discussion.
  static void Function(String chatId)? onOpen;

  /// Bouton d'une notification d'appel : 'accept' ou 'decline' avec l'identifiant de l'appelant.
  static void Function(String action, String peerId)? onCallAction;

  /// Toucher une notification d'appel : l'appel doit s'ouvrir en pleine page.
  static void Function()? onCallOpen;

  /// L'application a été lancée en touchant une notification d'appel (pas un bouton) : l'écran
  /// d'appel est ouvert dès que la navigation est prête.
  static bool pendingCallOpen = false;

  /// Action d'appel qui a ouvert l'application (téléphone verrouillé, application fermée) :
  /// transmise dès que l'application est prête, pour ne pas perdre le « Répondre ».
  static String? pendingAction;
  static String pendingPeer = '';

  static const _msgChannel = 'messages';
  static const _summaryChannel = 'messages_resume';

  /// Canal créé par Android (CallChannel.kt) : c'est lui qui porte la sonnerie personnalisée.
  static const _callChannel = 'appels_v2';

  /// Canal de l'appel en cours : discret (pas de son), il porte la durée et le bouton « Raccrocher ».
  static const _activeChannel = 'appels_en_cours';
  static const _group = 'oni_messages';
  static const _summaryId = 7001;
  static const _callId = 7002;
  static const _activeId = 7004;

  /// Icône de la barre d'état : silhouette blanche (res/drawable/ic_notification.xml). Une icône de
  /// lanceur en couleur s'affiche en carré blanc sur Xiaomi/MIUI.
  static const _icon = 'ic_notification';

  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      const settings = InitializationSettings(android: AndroidInitializationSettings(_icon));
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          final action = response.actionId;
          final payload = response.payload ?? '';
          if (action != null && action.isNotEmpty) {
            onCallAction?.call(action, _peerOf(payload));
            // « Répondre » : l'appel s'ouvre en pleine page et se connecte.
            if (action == 'accept') onCallOpen?.call();
            return;
          }
          if (payload.startsWith('call:')) {
            // Toucher la notification d'appel (ou l'appel en cours) ouvre l'écran d'appel.
            onCallOpen?.call();
            return;
          }
          if (payload.isNotEmpty) onOpen?.call(payload);
        },
        onDidReceiveBackgroundNotificationResponse: notificationActionBackground,
      );
      // L'application a été ouverte par un bouton de notification (Répondre / Raccrocher).
      try {
        final launch = await _plugin.getNotificationAppLaunchDetails();
        final response = launch?.notificationResponse;
        if (launch?.didNotificationLaunchApp == true && response != null) {
          if ((response.actionId ?? '').isNotEmpty) {
            pendingAction = response.actionId;
            pendingPeer = _peerOf(response.payload);
          }
          if ((response.payload ?? '').startsWith('call:')) pendingCallOpen = true;
        }
      } catch (_) {}
      // Android 13+ : l'utilisateur doit autoriser les notifications (une seule fois).
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
      // Les canaux sont créés ici : leur son et leur importance sont figés à la première création.
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _msgChannel,
          'Messages',
          description: 'Nouveaux messages reçus',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
      );
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _activeChannel,
          'Appel en cours',
          description: 'Durée de l\'appel et bouton pour raccrocher',
          importance: Importance.low,
          playSound: false,
          enableVibration: false,
        ),
      );
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _summaryChannel,
          'Résumé des messages',
          description: 'Nombre total de messages non lus',
          importance: Importance.low,
          playSound: false,
          enableVibration: false,
        ),
      );
      // Le canal des appels est créé côté Android (CallChannel.kt) avec la sonnerie de
      // l'application : le créer ici avec un nom de fichier donnerait un canal muet.
    } catch (_) {
      /* plateforme sans notifications : l'application continue normalement */
    }
  }

  /// Nouveau message : une notification par discussion, plus le résumé avec le nombre total de
  /// messages non lus (« 10 messages non lus · 3 discussions »).
  static Future<void> message({
    required String chatId,
    required String title,
    required String body,
    int unread = 1,
    int total = 0,
    int chats = 0,
  }) async {
    try {
      await init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _msgChannel,
          'Messages',
          channelDescription: 'Nouveaux messages reçus',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          groupKey: _group,
          groupAlertBehavior: GroupAlertBehavior.children,
          styleInformation: BigTextStyleInformation(body),
          number: unread,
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
      await summary(total: total, chats: chats);
    } catch (_) {
      /* notifications refusées ou indisponibles : on n'empêche pas l'application de fonctionner */
    }
  }

  /// Notification simple (j'aime, commentaire) : pas d'ouverture de discussion au toucher.
  static Future<void> simple({required String title, required String body, int id = 7003}) async {
    try {
      await init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _msgChannel,
          'Messages',
          channelDescription: 'Nouveaux messages reçus',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          styleInformation: BigTextStyleInformation(body),
        ),
      );
      await _plugin.show(id: id, title: title, body: body, notificationDetails: details, payload: '');
    } catch (_) {}
  }

  /// Résumé groupé de toutes les discussions, avec le compteur de non-lus. Disparaît à zéro.
  static Future<void> summary({required int total, required int chats}) async {
    try {
      await init();
      if (total <= 0) {
        await _plugin.cancel(id: _summaryId);
        return;
      }
      final un = total > 1 ? 's' : '';
      final text = chats > 1 ? '$total messages non lus · $chats discussions' : '$total message$un non lu$un';
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _summaryChannel,
          'Résumé des messages',
          channelDescription: 'Nombre total de messages non lus',
          importance: Importance.low,
          priority: Priority.low,
          groupKey: _group,
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.children,
          playSound: false,
          enableVibration: false,
          onlyAlertOnce: true,
          styleInformation: BigTextStyleInformation(text),
          number: total,
        ),
      );
      await _plugin.show(
        id: _summaryId,
        title: 'Oni-Messenger',
        body: text,
        notificationDetails: details,
        payload: '',
      );
    } catch (_) {}
  }

  /// Appel entrant : plein écran si le téléphone est verrouillé ou en veille, bandeau avec
  /// « Répondre » / « Raccrocher » si une autre application est ouverte. La sonnerie boucle.
  static Future<void> incomingCall({
    required String peerId,
    required String name,
    String username = '',
    Uint8List? avatar,
    bool video = false,
  }) async {
    try {
      await init();
      final action = video ? 'Appel vidéo entrant' : 'Appel audio entrant';
      // Pseudo affiché sous le nom, sauf quand le nom est déjà le pseudo.
      final body = username.isNotEmpty && username.toLowerCase() != name.toLowerCase() ? '$action · @$username' : action;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _callChannel,
          'Appels entrants',
          channelDescription: 'Sonnerie des appels entrants',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
          ongoing: true,
          autoCancel: false,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound('sonnerie'),
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 900, 700, 900, 700]),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          visibility: NotificationVisibility.public,
          ticker: action,
          styleInformation: BigTextStyleInformation(body),
          // Photo de l'appelant dans la notification (si elle a pu être téléchargée).
          largeIcon: avatar == null || avatar.isEmpty ? null : ByteArrayAndroidBitmap(avatar),
          // FLAG_INSISTENT : la sonnerie se répète jusqu'à la réponse ou le refus.
          additionalFlags: Int32List.fromList([4]),
          actions: const [
            AndroidNotificationAction('decline', 'Raccrocher', showsUserInterface: false, cancelNotification: true),
            // Ouvre l'application : l'appel s'affiche en pleine page et se connecte.
            AndroidNotificationAction('accept', 'Répondre', showsUserInterface: true, cancelNotification: true),
          ],
        ),
      );
      await _plugin.show(
        id: _callId,
        title: name.isEmpty ? 'Appel entrant' : name,
        body: body,
        notificationDetails: details,
        payload: 'call:$peerId',
      );
    } catch (_) {}
  }

  /// Appel en cours alors que l'application n'est pas à l'écran : notification permanente avec le
  /// temps d'appel (chronomètre), bouton « Raccrocher » au dépliage, ouverture en pleine page au
  /// toucher — comme une messagerie.
  static Future<void> activeCall({
    required String peerId,
    required String name,
    String username = '',
    Uint8List? avatar,
    required DateTime since,
  }) async {
    try {
      await init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _activeChannel,
          'Appel en cours',
          channelDescription: 'Durée de l\'appel et bouton pour raccrocher',
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.call,
          icon: _icon,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          playSound: false,
          enableVibration: false,
          showWhen: true,
          when: since.millisecondsSinceEpoch,
          usesChronometer: true,
          chronometerCountDown: false,
          visibility: NotificationVisibility.public,
          subText: username.isEmpty ? null : '@$username',
          styleInformation: const BigTextStyleInformation('Appel en cours'),
          largeIcon: avatar == null || avatar.isEmpty ? null : ByteArrayAndroidBitmap(avatar),
          actions: const [
            AndroidNotificationAction('hangup', 'Raccrocher', showsUserInterface: false, cancelNotification: true),
          ],
        ),
      );
      await _plugin.show(
        id: _activeId,
        title: name.isEmpty ? 'Appel en cours' : name,
        body: 'Appel en cours',
        notificationDetails: details,
        payload: 'call:$peerId',
      );
    } catch (_) {}
  }

  /// L'appel n'est plus en cours (ou l'application est revenue à l'écran) : la notification part.
  static Future<void> cancelActiveCall() async {
    try {
      await _plugin.cancel(id: _activeId);
    } catch (_) {}
  }

  /// Arrête la sonnerie (réponse, refus, appel manqué ou terminé).
  static Future<void> cancelCall() async {
    try {
      await _plugin.cancel(id: _callId);
    } catch (_) {}
  }

  static Future<void> cancel(String chatId) async {
    try {
      await _plugin.cancel(id: chatId.hashCode & 0x7fffffff);
    } catch (_) {}
  }
}
