import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../config.dart';

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}

/// Appels au serveur (JSON), avec le jeton de connexion.
class Api {
  String? token;

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _send(String method, String path, [Object? body]) async {
    final uri = Uri.parse('$kServer$path');
    final req = http.Request(method, uri)..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    http.StreamedResponse res;
    try {
      res = await req.send().timeout(const Duration(seconds: 25));
    } catch (_) {
      throw ApiError('Pas de connexion au serveur.');
    }
    final text = await res.stream.bytesToString();
    final data = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw ApiError(data['error'] as String? ?? 'Erreur ${res.statusCode}');
    return data;
  }

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);
  Future<Map<String, dynamic>> post(String path, [Object? body]) => _send('POST', path, body ?? {});
  Future<Map<String, dynamic>> patch(String path, Object body) => _send('PATCH', path, body);
  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  /// Envoie un fichier ; renvoie son adresse (/media/…).
  Future<String> upload(Uint8List bytes, String filename, String mime) async {
    final req = http.MultipartRequest('POST', Uri.parse('$kServer/api/media'));
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    final parts = mime.split('/');
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename, contentType: MediaType(parts[0], parts[1])));
    final res = await http.Response.fromStream(await req.send());
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw ApiError(data['error'] as String? ?? 'Envoi impossible.');
    return data['url'] as String;
  }

  Future<Uint8List> download(String url) async {
    final res = await http.get(Uri.parse(mediaUrl(url)));
    if (res.statusCode >= 400) throw ApiError('Média introuvable.');
    return res.bodyBytes;
  }
}
