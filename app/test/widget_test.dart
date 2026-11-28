import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oni_messenger/services/e2e.dart';

/// Chiffrement de bout en bout : seul le destinataire (et l'expéditeur) lisent ; un tiers non.
void main() {
  test('message chiffré lisible par les destinataires seulement', () async {
    final a = E2E();
    final b = E2E();
    final c = E2E();
    await a.loadSeed(List.filled(32, 1));
    await b.loadSeed(List.filled(32, 2));
    await c.loadSeed(List.filled(32, 3));
    final body = await a.seal({'t': 'Salut Bob'}, {'a': a.publicKeyB64, 'b': b.publicKeyB64});
    expect(body.contains('Salut'), isFalse, reason: 'le serveur ne voit pas le texte');
    expect((await b.open(body, 'b', a.publicKeyB64))!['t'], 'Salut Bob');
    expect((await a.open(body, 'a', a.publicKeyB64))!['t'], 'Salut Bob', reason: 'copie pour soi');
    expect(await c.open(body, 'c', a.publicKeyB64), isNull, reason: 'un tiers ne peut pas lire');
    final tampered = jsonDecode(body) as Map<String, dynamic>;
    tampered['c'] = base64Encode(List.filled(40, 0));
    expect(await b.open(jsonEncode(tampered), 'b', a.publicKeyB64), isNull, reason: 'message modifié refusé');
  });

  test('fichiers (photos, vocaux) chiffrés', () async {
    final a = E2E();
    await a.loadSeed(List.filled(32, 9));
    final data = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final (enc, key) = await a.sealFile(data);
    expect(enc, isNot(equals(data)));
    expect(await a.openFile(enc, key), data);
  });
}
