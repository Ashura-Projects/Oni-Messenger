import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config.dart';
import '../widgets/common.dart';

/// Mises à jour depuis le VPS : au démarrage, l'application demande la dernière version au serveur ; si elle est
/// plus récente, une fenêtre propose « Mettre à jour ». L'application télécharge alors elle-même la nouvelle version
/// et lance l'installation (Android demande juste de confirmer « Installer »).
class Updater {
  static bool _asked = false;

  static Future<void> check(BuildContext context, {bool silent = true}) async {
    if (_asked && silent) return;
    _asked = true;
    try {
      final info = await PackageInfo.fromPlatform();
      final res = await http.get(Uri.parse('$kServer/api/app/version')).timeout(const Duration(seconds: 10));
      final v = jsonDecode(res.body) as Map<String, dynamic>;
      final latest = (v['versionCode'] as num?)?.toInt() ?? 0;
      final mine = int.tryParse(info.buildNumber) ?? 0;
      if (!context.mounted) return;
      if (latest <= mine) {
        if (!silent) toast(context, 'Oni-Messenger est à jour (version ${info.version}).');
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(
          version: v['versionName'] as String? ?? '',
          notes: v['notes'] as String? ?? '',
          url: mediaUrl(v['url'] as String? ?? ''),
        ),
      );
    } catch (_) {
      if (!silent && context.mounted) toast(context, 'Impossible de vérifier les mises à jour.');
    }
  }
}

class _UpdateDialog extends StatefulWidget {
  final String version;
  final String notes;
  final String url;
  const _UpdateDialog({required this.version, required this.notes, required this.url});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress;
  String _status = '';

  void _start() {
    setState(() {
      _progress = 0;
      _status = 'Téléchargement…';
    });
    try {
      OtaUpdate().execute(widget.url, destinationFilename: 'oni-messenger.apk').listen(
        (e) {
          if (!mounted) return;
          setState(() {
            switch (e.status) {
              case OtaStatus.DOWNLOADING:
                _progress = (double.tryParse(e.value ?? '0') ?? 0) / 100.0;
                _status = 'Téléchargement… ${e.value ?? 0} %';
              case OtaStatus.INSTALLING:
                _progress = 1;
                _status = 'Installation : confirmez « Installer ».';
              case OtaStatus.INSTALLATION_DONE:
                _status = 'Mise à jour installée.';
              case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
                _progress = null;
                _status = 'Autorisez Oni-Messenger à installer des applications, puis réessayez.';
              default:
                _progress = null;
                _status = 'Échec de la mise à jour. Réessayez plus tard.';
            }
          });
        },
        onError: (_) => setState(() {
          _progress = null;
          _status = 'Échec du téléchargement.';
        }),
      );
    } catch (_) {
      setState(() {
        _progress = null;
        _status = 'Échec de la mise à jour.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _progress != null;
    return AlertDialog(
      backgroundColor: kSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: kRed, width: 1.5)),
      icon: Image.asset('assets/logo_app.png', height: 84),
      title: const Text('Nouvelle version', style: TextStyle(fontWeight: FontWeight.w800)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Oni-Messenger ${widget.version} est disponible.', textAlign: TextAlign.center),
        if (widget.notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(widget.notes, textAlign: TextAlign.center, style: const TextStyle(color: kTextDim)),
        ],
        if (_status.isNotEmpty) ...[
          const SizedBox(height: 14),
          if (busy) LinearProgressIndicator(value: _progress, color: kRed, backgroundColor: kSurface2, minHeight: 6, borderRadius: BorderRadius.circular(4)),
          const SizedBox(height: 8),
          Text(_status, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
        ],
      ]),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        if (!busy) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Plus tard', style: TextStyle(color: kTextDim))),
        if (!busy) ElevatedButton.icon(onPressed: _start, icon: const Icon(Icons.system_update), label: const Text('Mettre à jour')),
      ],
    );
  }
}
