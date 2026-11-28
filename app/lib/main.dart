import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'screens/auth.dart';
import 'screens/chat_screen.dart';
import 'screens/home.dart';
import 'services/notify.dart';
import 'services/updater.dart';
import 'state/calls.dart';
import 'state/chats_store.dart';
import 'state/session.dart';
import 'widgets/common.dart';

/// Navigation globale : permet d'ouvrir une discussion depuis une notification, même lancée en arrière-plan.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Oni-Messenger — messagerie chiffrée, groupes, publications et stories. Projet d'Ashura.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  Intl.defaultLocale = 'fr_FR';
  await Notify.init();
  Notify.onOpen = (chatId) {
    appNavigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(chatId: chatId)));
  };
  final session = Session();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider(create: (_) => ChatsStore(session)),
        ChangeNotifierProvider(create: (_) => Calls(session)),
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
    widget.session.restore();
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
        final ctx = appNavigatorKey.currentContext;
        if (ctx != null) Updater.check(ctx);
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
