import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:vodozemac/vodozemac.dart' as vod;

import 'aside.dart';

final _rng = Random.secure();

Uint8List randomBytes(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _rng.nextInt(256)));

/// Unpadded URL-safe base64, the encoding used for every id on the wire.
String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
Uint8List unb64(String s) => base64Url.decode(
  base64Url.normalize(s.replaceAll('+', '-').replaceAll('/', '_')),
);

String newId() => b64(randomBytes(16));

Uint8List sha256(List<int> b) => vod.CryptoUtils.sha256(input: b);

Future<Uint8List> hkdf(
  List<int> secret,
  String info, {
  List<int> salt = const [],
  int length = 32,
}) async {
  final k = await c.Hkdf(hmac: c.Hmac.sha256(), outputLength: length).deriveKey(
    secretKey: c.SecretKey(secret),
    nonce: salt,
    info: utf8.encode(info),
  );
  return Uint8List.fromList(await k.extractBytes());
}

/// Ed25519 signing key that names a person. The public half is their user id.
class UserKey {
  UserKey._(this._k) : uid = b64(_k.publicKey.toBytes());
  final vod.PkSigning _k;
  final String uid;

  static Future<UserKey> fromEntropy(Uint8List entropy) async {
    final seed = await hkdf(entropy, 'tacitly-user-v1');
    return UserKey._(
      vod.PkSigning.fromSecretKey(base64.encode(seed).replaceAll('=', '')),
    );
  }

  String sign(String msg) => b64(_k.sign(msg).toBytes());
}

bool verifySig(String key, String msg, String sig) {
  try {
    vod.Ed25519PublicKey.fromBytes(
      unb64(key),
    ).verify(message: msg, signature: vod.Ed25519Signature.fromBytes(unb64(sig)));
    return true;
  } catch (_) {
    return false;
  }
}

/// Anonymous encryption to one device: ephemeral X25519, HKDF, AES-256-GCM.
///
/// This outer layer only hides who is writing. The authenticated, forward
/// secret encryption is the Olm message inside it.
class Seal {
  static final _x = c.X25519();
  static final _aead = c.AesGcm.with256bits();
  static const _nonce = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

  static Future<({Uint8List secret, String public})> newKey() async {
    final secret = randomBytes(32);
    final kp = await _x.newKeyPairFromSeed(secret);
    return (secret: secret, public: b64((await kp.extractPublicKey()).bytes));
  }

  static Future<c.SecretKey> _key(
    c.SimpleKeyPair mine,
    List<int> theirs,
    List<int> eph,
    List<int> recipient,
  ) async {
    final shared = await _x.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: c.SimplePublicKey(theirs, type: c.KeyPairType.x25519),
    );
    final bytes = await shared.extractBytes();
    if (bytes.every((b) => b == 0)) throw const FormatException('weak key');
    return c.SecretKey(
      await hkdf(bytes, 'tacitly-seal-v1', salt: [...eph, ...recipient]),
    );
  }

  static Future<Uint8List> seal(String recipient, List<int> plain) => aside(_seal, (recipient, plain));
  static Future<Uint8List> _seal((String, List<int>) a) async {
    final (recipient, plain) = a;
    final to = unb64(recipient);
    final eph = await _x.newKeyPairFromSeed(randomBytes(32));
    final ephPub = (await eph.extractPublicKey()).bytes;
    // The key is unique to this message, so a fixed nonce is safe.
    final box = await _aead.encrypt(
      plain,
      secretKey: await _key(eph, to, ephPub, to),
      nonce: _nonce,
    );
    return Uint8List.fromList([...ephPub, ...box.cipherText, ...box.mac.bytes]);
  }

  /// Our own key made ready once, not for every message.
  static (Uint8List, Future<(c.SimpleKeyPair, List<int>)>)? _ours;
  static Future<(c.SimpleKeyPair, List<int>)> _load(Uint8List secret) async {
    final me = await _x.newKeyPairFromSeed(secret);
    return (me, (await me.extractPublicKey()).bytes);
  }

  static bool _equal(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a[i] ^ b[i];
    }
    return d == 0;
  }

  static Future<Uint8List> open(Uint8List secret, Uint8List msg) => aside(_open, (secret, msg));
  static Future<Uint8List> _open((Uint8List, Uint8List) a) async {
    final (secret, msg) = a;
    if (msg.length < 48) throw const FormatException('short envelope');
    var ours = _ours;
    if (ours == null || !_equal(ours.$1, secret)) ours = _ours = (secret, _load(secret));
    final (me, pub) = await ours.$2;
    final eph = msg.sublist(0, 32);
    final plain = await _aead.decrypt(
      c.SecretBox(
        msg.sublist(32, msg.length - 16),
        nonce: _nonce,
        mac: c.Mac(msg.sublist(msg.length - 16)),
      ),
      secretKey: await _key(me, eph, eph, pub),
    );
    return Uint8List.fromList(plain);
  }
}

/// Attachment encryption, the scheme Matrix uses: AES-256-CTR with a fresh key,
/// with the SHA-256 of the ciphertext carried inside the encrypted message.
class FileCipher {
  /// Loads the library that does the work, for a thread that has not got it. Null
  /// where there are no threads.
  static Future<void> Function()? load;

  /// Smaller files are done before a thread would have started.
  static const _small = 256 << 10;

  /// The same as [encrypt] and [decrypt], without holding up the page.
  static Future<({Uint8List data, Map<String, String> key})> lock(Uint8List plain) async =>
      load == null || plain.length < _small ? encrypt(plain) : apart(_lock, (load!, plain));
  static Future<({Uint8List data, Map<String, String> key})> _lock((Future<void> Function(), Uint8List) a) async {
    await a.$1();
    return encrypt(a.$2);
  }

  static Future<Uint8List> unlock(Uint8List data, Map key) async =>
      load == null || data.length < _small ? decrypt(data, key) : apart(_unlock, (load!, data, key));
  static Future<Uint8List> _unlock((Future<void> Function(), Uint8List, Map) a) async {
    await a.$1();
    return decrypt(a.$2, a.$3);
  }

  static ({Uint8List data, Map<String, String> key}) encrypt(Uint8List plain) {
    final k = randomBytes(32);
    // Low half zero so the counter cannot overflow into the random half.
    final iv = Uint8List(16)..setAll(0, randomBytes(8));
    final ct = vod.CryptoUtils.aesCtr(input: plain, key: k, iv: iv);
    return (data: ct, key: {'k': b64(k), 'iv': b64(iv), 'h': b64(sha256(ct))});
  }

  static Uint8List decrypt(Uint8List data, Map key) {
    if (b64(sha256(data)) != key['h']) {
      throw const FormatException('file does not match its fingerprint');
    }
    return vod.CryptoUtils.aesCtr(
      input: data,
      key: unb64(key['k'] as String),
      iv: unb64(key['iv'] as String),
    );
  }
}

/// Everyone in a room nearby shares one key. Each message is locked with its own,
/// made from that and a salt, so a fixed nonce is safe here too.
class RoomCipher {
  static final _aead = c.AesGcm.with256bits();
  static Future<c.SecretKey> _key(Uint8List room, List<int> salt) async => c.SecretKey(await hkdf(room, 'tacitly-room-v1', salt: salt));

  static Future<Uint8List> seal(Uint8List room, List<int> plain) async {
    final salt = randomBytes(16), n = plain.length;
    // Spaces after the JSON hide the exact length.
    final box = await _aead.encrypt([...plain, ...List.filled((128 - n % 128) % 128, 32)], secretKey: await _key(room, salt), nonce: Seal._nonce);
    return Uint8List.fromList([...salt, ...box.cipherText, ...box.mac.bytes]);
  }

  /// Null when it was locked with another key.
  static Future<Uint8List?> open(Uint8List room, Uint8List b) async {
    if (b.length < 33) return null;
    try {
      return Uint8List.fromList(await _aead.decrypt(
        c.SecretBox(b.sublist(16, b.length - 16), nonce: Seal._nonce, mac: c.Mac(b.sublist(b.length - 16))),
        secretKey: await _key(room, b.sublist(0, 16)),
      ));
    } on c.SecretBoxAuthenticationError {
      return null;
    }
  }
}

/// Password-free encryption for backup files, keyed from the recovery phrase.
class BackupCipher {
  static final _aead = c.AesGcm.with256bits();
  static final _magic = utf8.encode('TACITLY1');

  static Future<Uint8List> encrypt(Uint8List entropy, List<int> plain) => apart(_encrypt, (entropy, plain));
  static Future<Uint8List> _encrypt((Uint8List, List<int>) a) async {
    final (entropy, plain) = a;
    final salt = randomBytes(16);
    final nonce = randomBytes(12);
    final key = await hkdf(entropy, 'tacitly-backup-v1', salt: salt);
    final b = await _aead.encrypt(
      plain,
      secretKey: c.SecretKey(key),
      nonce: nonce,
      aad: _magic,
    );
    return Uint8List.fromList([
      ..._magic, ...salt, ...nonce, ...b.cipherText, ...b.mac.bytes, //
    ]);
  }

  static Future<Uint8List> decrypt(Uint8List entropy, Uint8List f) => apart(_decrypt, (entropy, f));
  static Future<Uint8List> _decrypt((Uint8List, Uint8List) a) async {
    final (entropy, f) = a;
    if (f.length < 52 || utf8.decode(f.sublist(0, 8), allowMalformed: true) != 'TACITLY1') {
      throw const FormatException('not a Tacitly backup');
    }
    final key = await hkdf(entropy, 'tacitly-backup-v1', salt: f.sublist(8, 24));
    return Uint8List.fromList(
      await _aead.decrypt(
        c.SecretBox(
          f.sublist(36, f.length - 16),
          nonce: f.sublist(24, 36),
          mac: c.Mac(f.sublist(f.length - 16)),
        ),
        secretKey: c.SecretKey(key),
        aad: _magic,
      ),
    );
  }
}

/// BIP-39 recovery phrases: 128 bits of entropy as twelve English words.
class Phrase {
  Phrase(this.words) : assert(words.length == 2048);
  final List<String> words;

  String encode(Uint8List entropy) {
    final bits = StringBuffer();
    for (final b in entropy) {
      bits.write(b.toRadixString(2).padLeft(8, '0'));
    }
    final sum = sha256(entropy)[0].toRadixString(2).padLeft(8, '0');
    bits.write(sum.substring(0, entropy.length ~/ 4));
    final s = bits.toString();
    return [
      for (var i = 0; i < s.length; i += 11)
        words[int.parse(s.substring(i, i + 11), radix: 2)],
    ].join(' ');
  }

  /// Returns null when a word is unknown or the checksum does not match.
  Uint8List? decode(String phrase) {
    final w = phrase.toLowerCase().trim().split(RegExp(r'[\s,]+'));
    if (w.length != 12) return null;
    final bits = StringBuffer();
    for (final x in w) {
      final i = words.indexOf(x);
      if (i < 0) return null;
      bits.write(i.toRadixString(2).padLeft(11, '0'));
    }
    final s = bits.toString();
    final e = Uint8List.fromList([
      for (var i = 0; i < 128; i += 8)
        int.parse(s.substring(i, i + 8), radix: 2),
    ]);
    return encode(e) == w.join(' ') ? e : null;
  }
}

/// Sixty digits two people can compare to confirm nobody sits between them.
String safetyCode(String a, String b) {
  final ids = [a, b]..sort();
  var h = utf8.encode('tacitly-safety-v1|${ids[0]}|${ids[1]}');
  var d = Uint8List.fromList(h);
  for (var i = 0; i < 5200; i++) {
    d = vod.CryptoUtils.sha512(input: [...d, ...h]);
  }
  final out = <String>[];
  for (var i = 0; i < 12; i++) {
    var n = 0;
    for (var j = 0; j < 5; j++) {
      n = (n * 256 + d[i * 5 + j]) % 100000;
    }
    out.add(n.toString().padLeft(5, '0'));
  }
  return out.join(' ');
}
