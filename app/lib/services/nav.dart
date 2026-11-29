import 'package:material_ui/material_ui.dart';

import '../screens/call_screen.dart';

/// Navigation globale : permet d'ouvrir une discussion ou un appel depuis une notification, même
/// quand l'application était en arrière-plan.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Ouvre l'écran d'appel par-dessus l'écran affiché, quel qu'il soit (discussion, profil, fil…),
/// et une seule fois : un appel entrant doit s'afficher même si l'application est ailleurs.
class CallRoute {
  static bool _open = false;

  static void open() {
    if (_open) return;
    _open = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final nav = appNavigatorKey.currentState;
      if (nav == null) {
        _open = false;
        return;
      }
      await nav.push(MaterialPageRoute(builder: (_) => const CallScreen(), fullscreenDialog: true));
      _open = false;
    });
  }
}
