import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Chiffrement de bout en bout. Chaque appareil a une paire de clés X25519 (la clé privée ne quitte jamais le
/// téléphone ; la clé publique est envoyée au serveur). Un message est chiffré une fois avec une clé aléatoire
/// (AES-256-GCM), et cette clé est « emballée » pour chaque destinataire (et pour soi) avec le secret partagé
/// X25519 dérivé par HKDF. Le serveur ne voit que des données illisibles. Les médias (photos, vocaux) sont
/// chiffrés de la même façon avant l'envoi ; leur clé voyage dans le message chiffré.
class E2E {
  static final _x = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const _store = FlutterSecureStorage();

  SimpleKeyPair? _pair;
  String publicKeyB64 = '';
  final Map<String, SecretKey> _wrapCache = {};

  /// Clés tirées d'une graine (tests).
  Future<void> loadSeed(List<int> seed) async {
    _pair = await _x.newKeyPairFromSeed(seed);
    publicKeyB64 = base64Encode((await _pair!.extractPublicKey()).bytes);
    _wrapCache.clear();
  }

  /// Charge (ou crée) la paire de clés de cet appareil pour ce compte.
  Future<void> load(String userId) async {
    final saved = await _store.read(key: 'e2e_$userId');
    if (saved != null) {
      _pair = await _x.newKeyPairFromSeed(base64Decode(saved));
    } else {
      final seed = _randomBytes(32);
      _pair = await _x.newKeyPairFromSeed(seed);
      await _store.write(key: 'e2e_$userId', value: base64Encode(seed));
    }
    final pub = await _pair!.extractPublicKey();
    publicKeyB64 = base64Encode(pub.bytes);
    _wrapCache.clear();
  }

  static Uint8List _randomBytes(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  Future<SecretKey> _wrapKey(String otherPublicB64) async {
    final cached = _wrapCache[otherPublicB64];
    if (cached != null) return cached;
    final shared = await _x.sharedSecretKey(
      keyPair: _pair!,
      remotePublicKey: SimplePublicKey(base64Decode(otherPublicB64), type: KeyPairType.x25519),
    );
    final k = await _hkdf.deriveKey(secretKey: shared, info: utf8.encode('oni-messenger-wrap-v1'), nonce: const []);
    _wrapCache[otherPublicB64] = k;
    return k;
  }

  static String _pack(SecretBox b) => base64Encode([...b.nonce, ...b.cipherText, ...b.mac.bytes]);

  static SecretBox _unpack(String s) {
    final all = base64Decode(s);
    return SecretBox(all.sublist(12, all.length - 16), nonce: all.sublist(0, 12), mac: Mac(all.sublist(all.length - 16)));
  }

  /// Chiffre `content` (JSON) pour ces destinataires : {id utilisateur: clé publique}.
  Future<String> seal(Map<String, dynamic> content, Map<String, String> recipients) async {
    if (_pair == null) throw StateError('Clés de chiffrement indisponibles : reconnectez-vous.');
    final msgKey = await _aes.newSecretKey();
    final box = await _aes.encrypt(utf8.encode(jsonEncode(content)), secretKey: msgKey);
    final raw = await msgKey.extractBytes();
    final keys = <String, String>{};
    for (final e in recipients.entries) {
      if (e.value.isEmpty) continue;
      try {
        final wk = await _wrapKey(e.value);
        keys[e.key] = _pack(await _aes.encrypt(raw, secretKey: wk));
      } catch (_) {
        // Clé publique inutilisable (ancien appareil, valeur abîmée) : on n'empêche pas l'envoi
        // du message pour les autres destinataires.
      }
    }
    if (keys.isEmpty) throw StateError('Aucune clé de destinataire valable : reconnectez-vous.');
    return jsonEncode({'v': 1, 'c': _pack(box), 'k': keys});
  }

  /// Déchiffre un message ; `senderPublic` = clé publique de l'expéditeur. null si illisible (autre appareil).
  Future<Map<String, dynamic>?> open(String body, String myId, String senderPublic) async {
    try {
      final env = jsonDecode(body) as Map<String, dynamic>;
      final wrapped = (env['k'] as Map<String, dynamic>)[myId] as String?;
      if (wrapped == null || senderPublic.isEmpty) return null;
      final wk = await _wrapKey(senderPublic);
      final raw = await _aes.decrypt(_unpack(wrapped), secretKey: wk);
      final clear = await _aes.decrypt(_unpack(env['c'] as String), secretKey: SecretKey(raw));
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Chiffre un fichier ; renvoie (données chiffrées, clé en base64).
  Future<(Uint8List, String)> sealFile(Uint8List data) async {
    final k = await _aes.newSecretKey();
    final box = await _aes.encrypt(data, secretKey: k);
    return (Uint8List.fromList([...box.nonce, ...box.cipherText, ...box.mac.bytes]), base64Encode(await k.extractBytes()));
  }

  Future<Uint8List> openFile(Uint8List data, String keyB64) async {
    final box = SecretBox(data.sublist(12, data.length - 16), nonce: data.sublist(0, 12), mac: Mac(data.sublist(data.length - 16)));
    return Uint8List.fromList(await _aes.decrypt(box, secretKey: SecretKey(base64Decode(keyB64))));
  }
}
