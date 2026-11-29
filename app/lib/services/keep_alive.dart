import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Maintient l'application connectée en arrière-plan : sans cela Android coupe la connexion et les
/// appels comme les messages n'arrivent plus quand l'écran est éteint ou l'application fermée.
class OniKeepAlive {
  static const _channel = MethodChannel('oni/device');
  static bool _on = false;

  static Future<void> start() async {
    if (_on) return;
    try {
      await _channel.invokeMethod<bool>('keepAlive', {'on': true});
      _on = true;
    } catch (_) {
      return; // plateforme sans service (tests, bureau) : on continue normalement
    }
    await _askOnce();
  }

  static Future<void> stop() async {
    _on = false;
    try {
      await _channel.invokeMethod<bool>('keepAlive', {'on': false});
    } catch (_) {}
  }

  /// Une seule fois : autoriser l'application à rester active en arrière-plan, et les appels en
  /// plein écran sur les Android récents (l'utilisateur peut refuser, l'application fonctionne).
  static Future<void> _askOnce() async {
    // Sans écran (service d'arrière-plan), aucune demande d'autorisation ne peut s'afficher.
    if (WidgetsBinding.instance.platformDispatcher.views.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('bg_asked') != true) {
        await prefs.setBool('bg_asked', true);
        if (!await Permission.ignoreBatteryOptimizations.isGranted) {
          await Permission.ignoreBatteryOptimizations.request();
        }
      }
    } catch (_) {}
    try {
      final allowed = await _channel.invokeMethod<bool>('canFullScreen') ?? true;
      if (!allowed) await _channel.invokeMethod<bool>('askFullScreen');
    } catch (_) {}
  }
}
