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
  Timer? _t;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t?.cancel();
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
    if (c.state == CallState.idle && !_closing) {
      _closing = true;
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
    final peer = c.peer;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          const SizedBox(height: 60),
          if (peer != null) Avatar.of(peer, size: 120, ring: true),
          const SizedBox(height: 20),
          Text(peer?.displayName ?? '', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(c.state == CallState.idle ? c.status : _duration(c), style: const TextStyle(color: kTextDim, fontSize: 16)),
          const Spacer(),
          if (c.state == CallState.incoming)
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _round(Icons.call_end, Colors.red.shade700, () => c.hangup(reason: 'Appel refusé.'), 'Refuser'),
              _round(Icons.call, const Color(0xFF2EAD5B), c.accept, 'Décrocher'),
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
    );
  }

  Widget _round(IconData icon, Color color, VoidCallback onTap, String label) {
    return Column(children: [
      GestureDetector(onTap: onTap, child: CircleAvatar(radius: 34, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 30))),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(color: kTextDim)),
    ]);
  }
}
