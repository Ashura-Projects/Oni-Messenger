import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/calls.dart';
import '../widgets/common.dart';

/// Écran d'appel audio : entrant (décrocher / refuser), en cours (micro, haut-parleur, raccrocher).
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _tick;
  Timer? _close;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _close?.cancel();
    super.dispose();
  }

  String _duration(Calls c) {
    if (c.startedAt == null) return c.status;
    final d = DateTime.now().difference(c.startedAt!);
    return '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<Calls>();
    final idle = c.state == CallState.idle;
    if (idle) {
      // Appel terminé : on laisse voir le motif un court instant puis on referme l'écran.
      _close ??= Timer(const Duration(milliseconds: 900), () {
        if (mounted) Navigator.of(context).maybePop();
      });
    } else if (_close != null) {
      _close!.cancel();
      _close = null;
    }
    final peer = c.peer;
    return PopScope(
      // Le bouton « retour » ne doit pas faire perdre un appel en cours.
      canPop: idle,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(children: [
            const SizedBox(height: 60),
            if (peer != null) Avatar.of(peer, size: 120, ring: true),
            const SizedBox(height: 20),
            Text(peer?.displayName ?? '', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
            if (peer != null && peer.username.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('@${peer.username}', style: const TextStyle(color: kTextDim, fontSize: 15)),
              ),
            const SizedBox(height: 8),
            Text(idle ? c.status : _duration(c), style: const TextStyle(color: kTextDim, fontSize: 16)),
            const Spacer(),
            if (c.state == CallState.incoming)
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _round(Icons.call_end, Colors.red.shade700, c.connecting ? null : () => c.hangup(reason: 'Appel refusé.'), 'Refuser'),
                _round(Icons.call, const Color(0xFF2EAD5B), c.connecting ? null : c.accept, 'Décrocher', busy: c.connecting),
              ])
            else if (c.state != CallState.idle)
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _round(c.muted ? Icons.mic_off : Icons.mic, c.muted ? kRed : kSurface2, c.toggleMute, c.muted ? 'Micro coupé' : 'Micro'),
                _round(Icons.call_end, Colors.red.shade700, () => c.hangup(), 'Raccrocher'),
                _round(c.speaker ? Icons.volume_up : Icons.volume_down, c.speaker ? kRed : kSurface2, c.toggleSpeaker, 'Haut-parleur'),
              ]),
            const SizedBox(height: 60),
          ]),
        ),
      ),
    );
  }

  Widget _round(IconData icon, Color color, VoidCallback? onTap, String label, {bool busy = false}) {
    return Column(children: [
      GestureDetector(
        onTap: onTap,
        child: CircleAvatar(
          radius: 34,
          backgroundColor: onTap == null && !busy ? color.withValues(alpha: 0.4) : color,
          child: busy
              ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : Icon(icon, color: Colors.white, size: 30),
        ),
      ),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(color: kTextDim)),
    ]);
  }
}
