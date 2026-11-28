import 'dart:async';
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

  /// Au-delà de ce délai, on considère que le serveur ne répond pas.
  static const Duration requestTimeout = Duration(seconds: 20);
  static const Duration uploadTimeout = Duration(seconds: 120);

  Map<String, String> _headers({bool json = false}) => {
        if (json) 'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _send(String method, String path, [Object? body]) async {
    final uri = Uri.parse('$kServer$path');
    final req = http.Request(method, uri)..headers.addAll(_headers(json: body != null));
    if (body != null) req.body = jsonEncode(body);
    http.StreamedResponse res;
    try {
      res = await req.send().timeout(requestTimeout);
    } on TimeoutException {
      throw ApiError('Le serveur ne répond pas. Vérifiez votre connexion, puis réessayez.');
    } catch (_) {
      throw ApiError('Pas de connexion au serveur.');
    }
    String text;
    try {
      text = await res.stream.bytesToString().timeout(requestTimeout);
    } catch (_) {
      throw ApiError('Réponse interrompue par le serveur.');
    }
    final data = _decode(text, res.statusCode);
    if (res.statusCode >= 400) throw ApiError(_errorOf(data, res.statusCode));
    return data;
  }

  Map<String, dynamic> _decode(String text, int status) {
    if (text.isEmpty) return <String, dynamic>{};
    try {
      final v = jsonDecode(text);
      return v is Map<String, dynamic> ? v : <String, dynamic>{};
    } catch (_) {
      // Le serveur (ou un relais) a renvoyé autre chose que du JSON : on garde le code d'erreur.
      if (status < 400) throw ApiError('Réponse inattendue du serveur ($status).');
      return <String, dynamic>{};
    }
  }

  /// Message lisible pour une erreur HTTP (les routes renvoient `{error: "…"}`).
  String _errorOf(Map<String, dynamic> data, int status) {
    const generic = {
      'Bad Request',
      'Unauthorized',
      'Forbidden',
      'Not Found',
      'Internal Server Error',
      'Service Unavailable',
      'Payload Too Large',
      'Unsupported Media Type',
    };
    final e = data['error'];
    if (e is String && e.isNotEmpty && !generic.contains(e)) return e;
    final m = data['message'];
    if (m is String && m.isNotEmpty) return m;
    if (status == 401) return 'Connexion expirée : reconnectez-vous.';
    if (status == 413) return 'Fichier trop gros pour le serveur.';
    return 'Erreur du serveur ($status).';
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
    http.Response res;
    try {
      res = await http.Response.fromStream(await req.send().timeout(uploadTimeout));
    } on TimeoutException {
      throw ApiError('Envoi trop long. Vérifiez votre connexion, puis réessayez.');
    } catch (_) {
      throw ApiError('Pas de connexion au serveur.');
    }
    final data = _decode(res.body, res.statusCode);
    if (res.statusCode >= 400) throw ApiError(_errorOf(data, res.statusCode));
    final url = data['url'];
    if (url is! String || url.isEmpty) throw ApiError('Le serveur n\'a pas renvoyé le fichier.');
    return url;
  }

  Future<Uint8List> download(String url) async {
    http.Response res;
    try {
      res = await http.get(Uri.parse(mediaUrl(url))).timeout(uploadTimeout);
    } on TimeoutException {
      throw ApiError('Téléchargement trop long.');
    } catch (_) {
      throw ApiError('Pas de connexion au serveur.');
    }
    if (res.statusCode >= 400) throw ApiError('Média introuvable.');
    return res.bodyBytes;
  }
}
