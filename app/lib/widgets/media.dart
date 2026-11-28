import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../state/session.dart';
import 'common.dart';

/// Médias des messages : téléchargés puis déchiffrés sur le téléphone si la discussion est chiffrée.
class MediaCache {
  static final Map<String, Future<Uint8List>> _cache = {};

  static Future<Uint8List> load(Session s, String url, String? key) {
    return _cache.putIfAbsent('$url|$key', () async {
      final raw = await s.api.download(url);
      return key == null ? raw : await s.e2e.openFile(raw, key);
    });
  }
}

class MessageImage extends StatelessWidget {
  final String url;
  final String? mediaKey;
  const MessageImage({super.key, required this.url, this.mediaKey});

  @override
  Widget build(BuildContext context) {
    Widget img;
    if (mediaKey == null) {
      img = CachedNetworkImage(imageUrl: mediaUrl(url), fit: BoxFit.cover, placeholder: (_, _) => const _Loading());
    } else {
      img = FutureBuilder<Uint8List>(
        future: MediaCache.load(context.read<Session>(), url, mediaKey),
        builder: (c, snap) => snap.hasData ? Image.memory(snap.data!, fit: BoxFit.cover) : const _Loading(),
      );
    }
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black),
          body: Center(child: InteractiveViewer(child: MessageImage(url: url, mediaKey: mediaKey))),
        ),
      )),
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 320, maxWidth: 260), child: img)),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 200, height: 160, child: Center(child: CircularProgressIndicator(color: kRed, strokeWidth: 2)));
}

/// Lecteur de message vocal (lecture / pause, avancement).
class VoicePlayer extends StatefulWidget {
  final String url;
  final String? mediaKey;
  final bool mine;
  const VoicePlayer({super.key, required this.url, this.mediaKey, this.mine = false});

  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  final _p = AudioPlayer();
  bool _ready = false;
  bool _loading = false;

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_p.playing) {
      await _p.pause();
      return;
    }
    if (!_ready) {
      setState(() => _loading = true);
      final bytes = await MediaCache.load(context.read<Session>(), widget.url, widget.mediaKey);
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/voice_${widget.url.hashCode}.m4a');
      await f.writeAsBytes(bytes);
      await _p.setFilePath(f.path);
      _ready = true;
      if (mounted) setState(() => _loading = false);
    }
    if (_p.processingState == ProcessingState.completed) await _p.seek(Duration.zero);
    await _p.play();
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: StreamBuilder<PlayerState>(
        stream: _p.playerStateStream,
        builder: (c, st) {
          final playing = st.data?.playing ?? false;
          return Row(children: [
            IconButton(
              onPressed: _loading ? null : _toggle,
              icon: _loading
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(playing ? Icons.pause_circle_filled : Icons.play_circle_fill, size: 36, color: widget.mine ? Colors.white : kRed),
            ),
            Expanded(
              child: StreamBuilder<Duration>(
                stream: _p.positionStream,
                builder: (c, pos) {
                  final total = _p.duration ?? Duration.zero;
                  final v = total.inMilliseconds == 0 ? 0.0 : (pos.data?.inMilliseconds ?? 0) / total.inMilliseconds;
                  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    LinearProgressIndicator(value: v.clamp(0, 1), color: widget.mine ? Colors.white : kRed, backgroundColor: Colors.white24),
                    const SizedBox(height: 4),
                    Text(_ready ? _fmt(total) : '🎤 Vocal', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  ]);
                },
              ),
            ),
          ]);
        },
      ),
    );
  }
}
