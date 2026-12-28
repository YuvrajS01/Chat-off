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

  /// Grows while somebody is still talking.
  Uint8List? sound;

  /// The voice as it comes in, for as long as they talk.
  Stream<Uint8List>? get live => _live?.stream;
  StreamController<Uint8List>? _live;
  bool get talking => _live != null && !_live!.isClosed;
}

/// Something for everyone in a room, also for those who come later.
class RoomNote {
  RoomNote._(this.id, this.who, this.name, this.text, this.until, this._raw);
  final String id, who, name, text;
  final int until;
  final Map _raw;
  bool get _gone => text.isEmpty;
}

/// A voice on its way in: pieces that wait for one before them.
class _Coming {
  _Coming(this.line);
  final RoomLine line;
  final all = <int, Uint8List>{};
  int next = 0, of = 0;
  Timer? quiet;
}

/// Our own voice on its way out, sent while we talk.
class Speaking {
  Speaking._(this._room, this.line);
  final Room _room;
  final RoomLine line;
  final _id = newId(), _all = BytesBuilder(), _now = BytesBuilder();
  int _p = 0;
  Future<void> _sent = Future.value();

  /// About eight tenths of a second.
  static const piece = 1600;

  /// Takes whole AAC frames as they come from the microphone.
  void add(Uint8List frames) {
    if (_all.length + frames.length > Room._maxSound) return;
    _all.add(frames);
    _now.add(frames);
    if (_now.length >= piece) _send(false);
  }

  void _send(bool last) {
    final d = _now.takeBytes(), p = _p++;
    line.sound = _all.toBytes();
    _sent = _sent.then((_) => _room._say({'t': 'live', 'm': _id, 'p': p, 'of': last ? p + 1 : 0, 'x': b64(d)}, first: true)).catchError((_) {});
  }

  /// The button was only touched. What has gone out already is ended properly.
  Future<void> cancel() {
    if (_p > 0) return end();
    _room.lines.remove(line);
    _room._changed();
    return Future.value();
  }

  Future<void> end() {
    _send(true);
    _room._changed();
    return _sent;
  }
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
  final _coming = <String, _Coming>{};
  final _ended = <String>{};
  final _notes = <String, RoomNote>{};
  final _said = <String, int>{}; // when a notice was last heard
  Timer? _telling;

  /// Voices as they come in, to be played at once.
  Stream<RoomLine> get voices => _voices.stream;
  final _voices = StreamController<RoomLine>.broadcast();

  static const _fresh = 5 * 60000, _piece = 7600, _maxSound = 60000;

  List<({String who, String name})> get others => [
    for (final m in _members.entries) if (_now() - m.value.seen < _fresh) (who: m.key, name: m.value.name), //
  ];

  static String _signed(Map m) => 'tacitly-room-v1|${[for (final k in const ['i', 'at', 'n', 't', 'm', 'x', 'p', 'of']) base64.encode(utf8.encode('${m[k] ?? ''}'))].join('|')}';

  Future<void> _say(Map<String, dynamic> m, {bool first = false, void Function(Map)? then}) async {
    m = {'i': newId(), 'at': _now(), 'n': name, ...m};
    _seen.add(m['i'] as String);
    m = {'u': me.uid, 'g': me.sign(_signed(m)), ...m};
    then?.call(m);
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

  /// Starts sending what we say while we say it.
  Speaking startSpeaking() {
    final l = RoomLine(me.uid, name, _now(), mime: 'audio/aac');
    _add(l);
    return Speaking._(this, l);
  }

  void _liveVoice(String who, String by, int at, Map m) {
    final p = m['p'], of = m['of'], id = m['m'];
    if (!isId(id) || p is! int || of is! int || p < 0 || p > 150 || of != 0 && of != p + 1) return;
    final d = unb64(m['x'] as String), key = '$who$id';
    if (d.length > 4000) return;
    var c = _coming[key];
    if (c == null) {
      // One at a time for each, and no more than a few at once.
      if (_coming.length >= 6 || _ended.contains(key)) return;
      c = _coming[key] = _Coming(RoomLine(who, by, at, mime: 'audio/aac').._live = StreamController());
      _add(c.line);
      if ((_now() - at).abs() < 60000 && !_voices.isClosed) _voices.add(c.line);
    }
    if (c.all.values.fold(0, (n, b) => n + b.length) + d.length > _maxSound) return;
    c.all[p] = d;
    if (of > 0) c.of = of;
    final v = c;
    void next() {
      while (v.all[v.next] != null) {
        if (!v.line._live!.isClosed) v.line._live!.add(v.all[v.next]!);
        v.next++;
      }
    }

    next();
    // One got lost. Better a gap than silence.
    if (v.all.length >= v.next + 3 && v.all.keys.any((k) => k >= v.next + 3)) {
      v.next = v.all.keys.where((k) => k > v.next).reduce(min);
      next();
    }
    v.quiet?.cancel();
    if (v.of > 0 && v.all.length >= v.of) return _finish(key);
    // They may have walked away in the middle of a sentence.
    v.quiet = Timer(const Duration(seconds: 6), () => _finish(key));
  }

  void _finish(String key) {
    final c = _coming.remove(key);
    if (c == null) return;
    if (_ended.length > 200) _ended.remove(_ended.first);
    _ended.add(key);
    c.quiet?.cancel();
    c.line.sound = Uint8List.fromList([for (final k in c.all.keys.toList()..sort()) ...c.all[k]!]);
    unawaited(c.line._live!.close());
    _changed();
  }

  // ---------------------------------------------------------------- notices

  static const _maxNotes = 30, _maxEach = 5, _longest = 24 * 3600000;

  /// How long to wait before telling someone new, so that not everyone does.
  static Duration Function() pause = () => Duration(milliseconds: 500 + Random().nextInt(3000));

  /// What is still true, the newest first.
  List<RoomNote> get notes => [for (final n in _notes.values) if (!n._gone && n.until > _now()) n].reversed.toList();

  Future<void> addNote(String text, Duration keep) async {
    final t = cut(text.trim(), 280);
    if (t.isEmpty) return;
    if (notes.where((n) => n.who == me.uid).length >= _maxEach) throw const FormatException('You have five notices here. Take one off first.');
    await _tellAll({'t': 'note', 'x': t, 'm': '${_now() + min(keep.inMilliseconds, _longest)}'});
  }

  /// Only for our own.
  Future<void> dropNote(RoomNote n) => _tellAll({'t': 'unnote', 'x': n.id, 'm': '${n.until}'});

  Future<void> _tellAll(Map<String, dynamic> m) => _say(m, then: _keepNote);

  /// Keeps a notice whose signature was checked. A notice is known by who wrote
  /// it and its id, so nobody can touch those of others.
  void _keepNote(Map m) {
    final who = m['u'] as String, at = m['at'], until = int.tryParse('${m['m']}'), off = m['t'] == 'unnote', id = off ? m['x'] : m['i'];
    if (!isId(id) || at is! int || until == null || at > _now() + 5 * 60000 || until <= _now() || until > _now() + _longest + 5 * 60000) return;
    _notes.removeWhere((_, n) => n.until <= _now());
    final key = '$who$id', was = _notes[key];
    _said['$key$off'] = _now();
    if (was != null && (was._gone || !off)) return;
    if (was == null) {
      if (_notes.length >= _maxNotes * 2 || !off && notes.length >= _maxNotes) return;
      if (_notes.values.where((n) => n.who == who).length >= _maxEach * 2 || !off && notes.where((n) => n.who == who).length >= _maxEach) return;
    }
    final by = cleanName(m['n']), text = off ? '' : cut(m['x'], 280).trim();
    if (by.isEmpty || !off && text.isEmpty) return;
    _notes[key] = RoomNote._('$id', who, _members[who]?.name ?? by, text, until, Map.of(m));
    _changed();
  }

  /// Someone new is here. Whoever is quickest tells them what there is to know.
  void _welcome() {
    if (_notes.isEmpty || _telling != null) return;
    final from = _now();
    _telling = Timer(pause(), () async {
      _telling = null;
      for (final e in _notes.entries.toList()) {
        if (e.value.until <= _now() || (_said['${e.key}${e.value._gone}'] ?? 0) >= from) continue;
        _said['${e.key}${e.value._gone}'] = _now();
        _send(await RoomCipher.seal(invite.key, utf8.encode(jsonEncode(e.value._raw))), first: false);
      }
    });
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
      if (!isKey(who) || !isId(id) || at is! int) return;
      if (m['t'] == 'note' || m['t'] == 'unnote') {
        // Told again to those who come later, by anyone. So its age does not count.
        if (verifySig(who as String, _signed(m), '${m['g']}')) _keepNote(m);
        return;
      }
      if ((at - _now()).abs() > 45 * 60000 || !_seen.add('$id')) return;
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
      if (was == null) _welcome();
      final by = _members[who]!.name;
      if (m['t'] == 'text') {
        final t = cut(m['x'], 2000).trim();
        if (t.isNotEmpty) _add(RoomLine(who, by, at, text: t));
      } else if (m['t'] == 'voice') {
        _voice(who, by, at, m);
      } else if (m['t'] == 'live') {
        _liveVoice(who, by, at, m);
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
    _telling?.cancel();
    _coming.keys.toList().forEach(_finish);
    _notes.clear();
    unawaited(_voices.close());
  }
}
