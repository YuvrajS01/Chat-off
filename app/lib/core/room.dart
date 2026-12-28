import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'checks.dart';
import 'crypto.dart';

/// How to get into a room: its name and its key. Whoever has it can read along.
class RoomKey {
  RoomKey(this.name, this.key);
  factory RoomKey.fresh(String name) => RoomKey(cleanName(name).isEmpty ? 'Room' : cleanName(name), randomBytes(16));
  final String name;
  final Uint8List key;

  String get code => 'tacitly:room#${b64(utf8.encode(jsonEncode({'n': name, 'k': b64(key)})))}';

  static RoomKey? parse(Object? s) {
    try {
      if (s is! String || !s.trim().startsWith('tacitly:room#') || s.length > 400) return null;
      final j = jsonDecode(utf8.decode(unb64(s.trim().split('#').last))) as Map;
      return isId(j['k']) && cleanName(j['n']) != '' ? RoomKey(cleanName(j['n']), unb64(j['k'] as String)) : null;
    } catch (_) {
      return null;
    }
  }
}

class RoomLine {
  RoomLine(this.who, this.name, this.at, {this.text = '', this.sound, this.mime = ''});
  final String who, name, text, mime;
  final int at;
  final Uint8List? sound;
}

/// A chat that exists only while people are near each other. Nothing of it is
/// stored, and everyone in it goes by a key made for this one room, so it says
/// nothing about anyone's account.
class Room {
  Room(this.invite, this.name, this.me, this._send, this._now, this._changed);

  static Future<UserKey> newMe() => UserKey.fromEntropy(randomBytes(16));

  final RoomKey invite;
  final String name;
  final UserKey me;
  final void Function(Uint8List sealed, {required bool first}) _send;
  final int Function() _now;
  final void Function() _changed;

  final lines = <RoomLine>[];
  final _members = <String, ({String name, int seen})>{};
  final _seen = <String>{};
  final _parts = <String, Map<int, Uint8List>>{};

  /// Voices as they come in, to be played at once.
  Stream<RoomLine> get voices => _voices.stream;
  final _voices = StreamController<RoomLine>.broadcast();

  static const _fresh = 5 * 60000, _piece = 7600, _maxSound = 60000;

  List<({String who, String name})> get others => [
    for (final m in _members.entries) if (_now() - m.value.seen < _fresh) (who: m.key, name: m.value.name), //
  ];

  static String _signed(Map m) => 'tacitly-room-v1|${[for (final k in const ['i', 'at', 'n', 't', 'm', 'x', 'p', 'of']) base64.encode(utf8.encode('${m[k] ?? ''}'))].join('|')}';

  Future<void> _say(Map<String, dynamic> m, {bool first = false}) async {
    m = {'i': newId(), 'at': _now(), 'n': name, ...m};
    _seen.add(m['i'] as String);
    m = {'u': me.uid, 'g': me.sign(_signed(m)), ...m};
    _send(await RoomCipher.seal(invite.key, utf8.encode(jsonEncode(m))), first: first);
  }

  Future<void> hello() => _say({'t': 'here'});
  Future<void> bye() => _say({'t': 'bye'});

  Future<void> say(String text) async {
    final t = cut(text.trim(), 2000);
    if (t.isEmpty) return;
    _add(RoomLine(me.uid, name, _now(), text: t));
    await _say({'t': 'text', 'x': t});
  }

  /// Sends what was said while the button was held. False when it is too long.
  Future<bool> speak(Uint8List sound, String mime) async {
    if (sound.length > _maxSound) return false;
    _add(RoomLine(me.uid, name, _now(), sound: sound, mime: mime));
    final id = newId(), of = (sound.length + _piece - 1) ~/ _piece;
    for (var p = 0; p < of; p++) {
      await _say({'t': 'voice', 'm': '$id $mime', 'p': p, 'of': of, 'x': b64(Uint8List.sublistView(sound, p * _piece, min(sound.length, (p + 1) * _piece)))}, first: true);
    }
    return true;
  }

  void _add(RoomLine l) {
    lines.add(l);
    if (lines.length > 300) lines.removeAt(0);
    _changed();
  }

  /// Takes what a phone nearby sent. Most of it may be for other rooms.
  Future<void> take(Uint8List sealed) async {
    try {
      final plain = await RoomCipher.open(invite.key, sealed);
      if (plain == null) return;
      final m = jsonDecode(utf8.decode(plain)) as Map, who = m['u'], id = m['i'], at = m['at'];
      if (!isKey(who) || !isId(id) || at is! int || (at - _now()).abs() > 45 * 60000 || !_seen.add('$id')) return;
      if (_seen.length > 3000) _seen.remove(_seen.first);
      if (!verifySig(who as String, _signed(m), '${m['g']}')) return;
      final n = cleanName(m['n']);
      if (n.isEmpty) return;
      final was = _members[who];
      if (m['t'] == 'bye') {
        if (_members.remove(who) != null) _changed();
        return;
      }
      if (_members.length >= 100 && was == null) return;
      final seen = max(was?.seen ?? 0, min(at, _now()));
      // The first name holds, so nobody turns into somebody else.
      _members[who] = (name: was?.name ?? n, seen: seen);
      final by = _members[who]!.name;
      if (m['t'] == 'text') {
        final t = cut(m['x'], 2000).trim();
        if (t.isNotEmpty) _add(RoomLine(who, by, at, text: t));
      } else if (m['t'] == 'voice') {
        _voice(who, by, at, m);
      } else if (was == null) {
        _changed();
      }
    } catch (_) {
      // Damaged, or made to look like one of ours.
    }
  }

  void _voice(String who, String by, int at, Map m) {
    final [String id, String mime] = '${m['m']}'.split(' ');
    final p = m['p'], of = m['of'];
    if (!isId(id) || !const {'audio/mp4', 'audio/webm'}.contains(mime) || p is! int || of is! int || of < 1 || of > _maxSound ~/ _piece + 1 || p < 0 || p >= of) return;
    final d = unb64(m['x'] as String), key = '$who$id';
    if (d.length > _piece) return;
    // Pieces of what never came in full make way.
    if (_parts.length > 12 && !_parts.containsKey(key)) _parts.remove(_parts.keys.first);
    final all = _parts[key] ??= {};
    all[p] = d;
    if (all.length < of) return;
    _parts.remove(key);
    final line = RoomLine(who, by, at, sound: Uint8List.fromList([for (var i = 0; i < of; i++) ...?all[i]]), mime: mime);
    _add(line);
    // What was said a while ago is only shown.
    if ((_now() - at).abs() < 60000 && !_voices.isClosed) _voices.add(line);
  }

  void close() {
    lines.clear();
    _members.clear();
    _parts.clear();
    unawaited(_voices.close());
  }
}
