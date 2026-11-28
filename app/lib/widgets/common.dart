import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../models.dart';

/// Couleurs d'Oni-Messenger : noir profond et rouge du masque.
const kRed = Color(0xFFC8161D);
const kRedDark = Color(0xFF8E0E13);
const kBg = Color(0xFF0D0D0F);
const kSurface = Color(0xFF18181C);
const kSurface2 = Color(0xFF232329);
const kText = Color(0xFFEDEDED);
const kTextDim = Color(0xFF9A9AA2);

ThemeData oniTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: kBg,
    colorScheme: base.colorScheme.copyWith(primary: kRed, secondary: kRed, surface: kSurface, onPrimary: Colors.white),
    appBarTheme: const AppBarTheme(backgroundColor: kBg, foregroundColor: kText, elevation: 0, centerTitle: false),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kSurface,
      indicatorColor: kRed.withValues(alpha: 0.25),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, color: kText)),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(backgroundColor: kRed, foregroundColor: Colors.white),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kSurface2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kRed,
        foregroundColor: Colors.white,
        minimumSize: const Size(64, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(backgroundColor: kSurface2, contentTextStyle: TextStyle(color: kText)),
  );
}

/// Photo de profil (ou initiale sur fond rouge) ; anneau rouge pour une story non vue.
class Avatar extends StatelessWidget {
  final String url;
  final String name;
  final double size;
  final bool ring;
  final bool online;

  const Avatar({super.key, required this.url, required this.name, this.size = 44, this.ring = false, this.online = false});

  factory Avatar.of(User u, {double size = 44, bool ring = false}) =>
      Avatar(url: u.avatarUrl, name: u.displayName, size: size, ring: ring, online: u.online);

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    Widget a = CircleAvatar(
      radius: size / 2,
      backgroundColor: kRedDark,
      backgroundImage: url.isEmpty ? null : CachedNetworkImageProvider(mediaUrl(url)),
      child: url.isEmpty ? Text(initial, style: TextStyle(fontSize: size * 0.42, color: Colors.white, fontWeight: FontWeight.bold)) : null,
    );
    if (ring) {
      a = Container(
        padding: const EdgeInsets.all(2.5),
        decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [kRed, Color(0xFFFF6A3D)])),
        child: Container(padding: const EdgeInsets.all(2), decoration: const BoxDecoration(color: kBg, shape: BoxShape.circle), child: a),
      );
    }
    if (!online) return a;
    return Stack(children: [
      a,
      Positioned(
        right: 0,
        bottom: 0,
        child: Container(
          width: size * 0.28,
          height: size * 0.28,
          decoration: BoxDecoration(color: const Color(0xFF3BD16F), shape: BoxShape.circle, border: Border.all(color: kBg, width: 2)),
        ),
      ),
    ]);
  }
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Lance une action ; affiche l'erreur en bas de l'écran si elle échoue.
Future<bool> guard(BuildContext context, Future<void> Function() f) async {
  try {
    await f();
    return true;
  } catch (e) {
    if (context.mounted) toast(context, e.toString().replaceFirst('Exception: ', ''));
    return false;
  }
}

String timeLabel(DateTime t) {
  final now = DateTime.now();
  if (now.difference(t).inHours < 24 && now.day == t.day) return DateFormat.Hm().format(t);
  if (now.difference(t).inDays < 7) return DateFormat('EEE HH:mm').format(t);
  return DateFormat('dd/MM/yy').format(t);
}

String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'à l\'instant';
  if (d.inMinutes < 60) return 'il y a ${d.inMinutes} min';
  if (d.inHours < 24) return 'il y a ${d.inHours} h';
  return 'il y a ${d.inDays} j';
}

/// Choisit une photo (galerie ou appareil) ; renvoie ses octets, déjà réduits.
Future<Uint8List?> pickPhoto(BuildContext context, {bool camera = false, double maxSide = 1600}) async {
  final f = await ImagePicker().pickImage(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: maxSide,
    maxHeight: maxSide,
    imageQuality: 82,
  );
  return f == null ? null : await f.readAsBytes();
}

/// Petit menu « Galerie / Appareil photo ».
Future<Uint8List?> askPhoto(BuildContext context) async {
  final cam = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: kSurface,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Galerie'), onTap: () => Navigator.pop(c, false)),
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Appareil photo'), onTap: () => Navigator.pop(c, true)),
      ]),
    ),
  );
  if (cam == null || !context.mounted) return null;
  return pickPhoto(context, camera: cam);
}

/// Choix public / contacts pour une publication ou une story.
class VisibilityPicker extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const VisibilityPicker({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(value: 'public', icon: Icon(Icons.public), label: Text('Public')),
        ButtonSegment(value: 'contacts', icon: Icon(Icons.lock_outline), label: Text('Mes contacts')),
      ],
      selected: {value},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}
