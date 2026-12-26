import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';

import 'harness.dart';

void main() {
  setUpAll(initCrypto);

  test('recovery phrase matches the BIP-39 test vectors', () {
    expect(phrase.encode(Uint8List(16)), '${'abandon ' * 11}about');
    expect(phrase.encode(Uint8List.fromList(List.filled(16, 0x7f))), 'legal winner thank year wave sausage worth useful legal winner thank yellow');
    final e = randomBytes(16);
    expect(phrase.decode('  ${phrase.encode(e).toUpperCase()} '), e);
    expect(phrase.decode('abandon ' * 12), isNull);
    expect(phrase.decode('hello world'), isNull);
  });

  test('user key is stable for a phrase and its signatures verify', () async {
    final a = await UserKey.fromEntropy(Uint8List(16)), b = await UserKey.fromEntropy(Uint8List(16));
    expect(a.uid, b.uid);
    expect(verifySig(a.uid, 'hi', a.sign('hi')), isTrue);
    expect(verifySig(a.uid, 'ho', a.sign('hi')), isFalse);
    expect((await UserKey.fromEntropy(randomBytes(16))).uid, isNot(a.uid));
  });

  test('seal opens only for its recipient and detects changes', () async {
    final k = await Seal.newKey(), other = await Seal.newKey();
    final box = await Seal.seal(k.public, utf8.encode('secret'));
    expect(utf8.decode(await Seal.open(k.secret, box)), 'secret');
    expect(Seal.open(other.secret, box), throwsA(anything));
    expect(Seal.open(k.secret, Uint8List.fromList(box)..[40] ^= 1), throwsA(anything));
    expect(Seal.open(k.secret, Uint8List.fromList([...Uint8List(32), ...box.sublist(32)])), throwsA(anything));
  });

  test('files round-trip and reject tampering', () {
    final d = randomBytes(100001);
    final e = FileCipher.encrypt(d);
    expect(FileCipher.decrypt(e.data, e.key), d);
    expect(() => FileCipher.decrypt(e.data..[5] ^= 1, e.key), throwsFormatException);
  });

  test('backup needs the right phrase', () async {
    final e = randomBytes(16);
    final f = await BackupCipher.encrypt(e, utf8.encode('history'));
    expect(utf8.decode(await BackupCipher.decrypt(e, f)), 'history');
    expect(BackupCipher.decrypt(randomBytes(16), f), throwsA(anything));
  });

  test('safety code is the same from both sides', () {
    expect(safetyCode('a', 'b'), safetyCode('b', 'a'));
    expect(safetyCode('a', 'b'), isNot(safetyCode('a', 'c')));
    expect(safetyCode('a', 'b'), matches(r'^(\d{5} ){11}\d{5}$'));
  });
}
