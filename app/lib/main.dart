import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'screens/auth.dart';
import 'screens/chat_screen.dart';
import 'screens/home.dart';
import 'services/keep_alive.dart';
import 'services/nav.dart';
import 'services/notify.dart';
import 'services/push.dart';
import 'services/updater.dart';
import 'state/calls.dart';
import 'state/chats_store.dart';
import 'state/session.dart';
import 'widgets/common.dart';

/// Oni-Messenger — messagerie chiffrée, groupes, publications et stories. Projet d'Ashura.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  Intl.defaultLocale = 'fr_FR';
  await Notify.init();
  final session = Session();
  final chats = ChatsStore(session);
  final calls = Calls(session);
  // Session reprise avant l'affichage : la connexion temps réel démarre même sans écran, quand le
  // service d'arrière-plan relance l'application fermée.
  await session.restore();
  Notify.onOpen = (chatId) {
    appNavigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(chatId: chatId)));
  };
  // « Répondre » / « Raccrocher » d'une notification d'appel : Android traite ces boutons dans un
  // isolate séparé (l'application peut être en arrière-plan) et nous les transmet par ce port.
  final actions = ReceivePort();
  IsolateNameServer.registerPortWithName(actions.sendPort, Notify.actionPort);
  actions.listen((message) {
    if (message is Map) {
      final action = message['action'] as String?;
      final peerId = message['peerId'] as String?;
      if (action != null && peerId != null && peerId.isNotEmpty) calls.handleNotificationAction(action, peerId);
    }
  });
  Notify.onCallAction = calls.handleNotificationAction;
  // Toucher une notification d'appel (ou l'appel en cours) ouvre l'appel en pleine page.
  Notify.onCallOpen = CallRoute.open;
  // Un appel, entrant ou sortant, s'affiche même si l'application est sur un autre écran.
  calls.addListener(() {
    if (calls.state != CallState.idle) CallRoute.open();
  });
  WidgetsBinding.instance.addPostFrameCallback((_) {
    // Notification d'appel touchée alors que l'appel sonnait déjà : on l'affiche en pleine page.
    if (calls.state != CallState.idle) CallRoute.open();
    Notify.pendingCallOpen = false;
  });
  // Application ouverte par « Répondre » depuis une notification d'appel : l'offre n'est pas encore
  // arrivée, on la signale pour que le décrochage se fasse dès sa réception.
  final pending = Notify.pendingAction;
  if (pending != null) {
    calls.handleNotificationAction(pending, Notify.pendingPeer);
    Notify.pendingAction = null;
  }
  // Notifications Firebase (elles arrivent même application fermée). Sans configuration, sans effet.
  unawaited(
    Push.init((token) async {
      if (!session.loggedIn) return;
      try {
        await session.api.post('/api/push-token', {'token': token});
      } catch (_) {}
    }),
  );
  if (session.loggedIn) unawaited(OniKeepAlive.start());
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: chats),
        ChangeNotifierProvider.value(value: calls),
      ],
      child: OniApp(session: session),
    ),
  );
}

class OniApp extends StatefulWidget {
  final Session session;
  const OniApp({super.key, required this.session});

  @override
  State<OniApp> createState() => _OniAppState();
}

class _OniAppState extends State<OniApp> {
  bool _splash = true;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _splash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    Widget home;
    if (_splash || !s.ready) {
      home = const SplashScreen();
    } else if (!s.loggedIn) {
      home = const AuthScreen();
    } else {
      home = const HomeScreen();
    }
    if (!_splash && s.ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (s.loggedIn) {
          // Connecté : on garde la réception active même écran éteint ou application fermée.
          OniKeepAlive.start();
          Push.sync();
          final ctx = appNavigatorKey.currentContext;
          if (ctx != null) Updater.check(ctx);
        } else {
          OniKeepAlive.stop();
        }
      });
    }
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Oni-Messenger',
      debugShowCheckedModeBanner: false,
      theme: oniTheme(),
      home: AnimatedSwitcher(duration: const Duration(milliseconds: 400), child: home),
    );
  }
}
