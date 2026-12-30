import 'dart:convert';
import 'dart:typed_data';

import 'costs.dart';
import 'crypto.dart';
import 'emoji.dart';
import 'games.dart';
import 'guess.dart';
import 'models.dart';
import 'photo.dart';

// Everything here looks at data other people wrote. A modified app can send any
// JSON it likes, so messages are rebuilt from the fields we know, with the types
// and sizes we expect, before anything is stored.

final _id = RegExp(r'^[A-Za-z0-9_-]{22}$');
final _blob = RegExp(r'^[A-Za-z0-9_-]{32}$');

bool isId(Object? s) => s is String && _id.hasMatch(s);
bool isGroupId(Object? s) => s is String && s.startsWith('g:') && isId(s.substring(2));

/// A 32-byte key in the one spelling we use, so that it can serve as a name.
bool isKey(Object? s) {
  if (s is! String || s.length != 43) return false;
  try {
    final b = unb64(s);
    return b.length == 32 && b64(b) == s;
  } catch (_) {
    return false;
  }
}

int intIn(Object? v, int low, int high, [int or = 0]) => v is num && v.isFinite ? v.clamp(low, high).toInt() : or;

/// Never ends in the middle of an emoji's two halves.
String cut(Object? s, int max) => s is! String ? '' : (s.length > max ? s.substring(0, (s.codeUnitAt(max - 1) & 0xfc00) == 0xd800 ? max - 1 : max) : s);

/// The line people write about themselves.
const maxAbout = 100;

/// Takes up no room, so names that look the same could differ, or show nothing.
final _unseen = RegExp(r'[\u00ad\u061c\u115f\u1160\u180e\u200b\u2060-\u2064\u3164\ufeff\uffa0]');

/// One line, without the invisible characters that hide in or reorder text.
String cleanName(Object? s) => cleanLine(s, 40);
String cleanLine(Object? s, int max) {
  final t = _oneLine(s, max);
  // These join the parts of an emoji, but are nothing without one.
  return t.replaceAll(RegExp(r'[\u200c\u200d\ufe0f\s]'), '').isEmpty ? '' : t;
}

String _oneLine(Object? s, int max) => cut(cut(s, 400).replaceAll(_unseen, '').replaceAll(RegExp(r'[\x00-\x1f\u200e\u200f\u202a-\u202e\u2066-\u2069]'), ' ').trim(), max);

/// The parts of a signed device list. Null when any of it is not as it should be.
({String uid, int ver, List<Map<String, dynamic>> devices})? parseList(String list) {
  try {
    final j = jsonDecode(list) as Map<String, dynamic>;
    final all = j['devices'] as List, ver = j['ver'] as int;
    if (all.isEmpty || all.length > 6 || ver < 0 || !isKey(j['uid'])) return null;
    final out = <Map<String, dynamic>>[];
    for (final d in all) {
      final m = d as Map<String, dynamic>;
      if (!isKey(m['id']) || !isKey(m['c']) || !isKey(m['s'])) return null;
      out.add({'id': m['id'], 'c': m['c'], 's': m['s']});
    }
    return (uid: j['uid'] as String, ver: ver, devices: out);
  } catch (_) {
    return null;
  }
}

/// What a message says, or null when it is not something we can show.
Map<String, dynamic>? cleanBody(Object? kind, Object? body, int maxText) {
  if (body is! Map) return null;
  final text = cut(body['text'], maxText);
  if (kind == 'text' && intIn(body['opens'], 0, _latest) > 0) return {'text': text, 'opens': intIn(body['opens'], 0, _latest)};
  if (kind == 'text') return {'text': text, if (body['fwd'] == 1) 'fwd': 1, if (body['quiet'] == 1) 'quiet': 1, if (effects.containsKey(body['fx'])) 'fx': body['fx'], ..._mentions(body['at'], text)};
  if (kind == 'game') {
    final g = Game.values.asNameMap()[body['g']];
    return g == null || !isKey(body['b']) ? null : {'text': g.label, 'g': g.name, 'b': body['b']};
  }
  if (kind == 'luck') {
    final l = Luck.values.asNameMap()[body['g']], v = body['v'];
    if (l == null || v is! List || v.length != (l == Luck.dice ? 2 : 1)) return null;
    final opts = l == Luck.pick ? _choices(body['opts']) : const <String>[], sides = l == Luck.pick ? opts.length : l.sides;
    if (l == Luck.pick && opts.length < 2 || v.any((i) => i is! int || i < 0 || i >= sides)) return null;
    return {'text': cleanLine(body['text'], 300), 'g': l.name, 'v': [...v], if (opts.isNotEmpty) 'opts': opts};
  }
  if (kind == 'ask') {
    if (body['hands'] == 1) return {'text': handsGame, 'hands': 1};
    final q = cleanLine(body['text'], 300);
    return q.isEmpty ? null : {'text': q};
  }
  // Not called text, so that no list, quote or search gives it away.
  if (kind == 'word') return isWord(body['word']) ? {'text': '', 'word': body['word']} : null;
  if (kind == 'safe') {
    final la = body['la'], lo = body['lo'], there = la is num && lo is num && la.abs() <= 90 && lo.abs() <= 180, note = cleanLine(body['text'], 200);
    return {
      'text': note, 's': body['s'] == 'help' ? 'help' : 'ok', //
      if (there) ...{'la': la.toDouble(), 'lo': lo.toDouble(), 'acc': intIn(body['acc'], 0, 100000)},
      if (body['bat'] != null) 'bat': intIn(body['bat'], 0, 100),
    };
  }
  if (kind == 'card') {
    final n = cleanName(body['name']);
    return !isKey(body['who']) || n.isEmpty ? null : {'text': '', 'who': body['who'], 'name': n};
  }
  if (kind == 'list') {
    final t = cleanLine(body['text'], 300), given = body['items'];
    final items = [if (given is List) for (final i in given.take(maxItems)) cleanLine(i, maxItem)]..removeWhere((i) => i.isEmpty);
    return t.isEmpty ? null : {'text': t, 'items': items};
  }
  if (kind == 'costs') {
    final t = cleanLine(body['text'], 300), unit = cleanLine(body['unit'], 4), all = body['people'];
    if (t.isEmpty || unit.isEmpty || all is! List || all.length < 2 || all.length > 100) return null;
    final people = <Map<String, dynamic>>[], seen = <String>{};
    for (final p in all) {
      if (p is! Map || !isKey(p['u']) || !seen.add(p['u'] as String)) return null;
      people.add({'u': p['u'], 'n': cleanName(p['n'])});
    }
    return {'text': t, 'unit': unit, 'people': people};
  }
  if (kind == 'plan') {
    final t = cleanLine(body['text'], 300), at = intIn(body['at'], 0, _latest), place = cleanLine(body['place'], 100);
    return t.isEmpty || at == 0 ? null : {'text': t, 'at': at, if (place.isNotEmpty) 'place': place};
  }
  if (kind == 'face') {
    final f = body['f'], m = body['m'];
    if (f is! List || f.length != 5 || f.any((v) => v is! int || v < 0 || v > 99) || m is! int || m < 0 || m >= moods.length) return null;
    return {'text': '', 'f': [...f], 'm': m};
  }
  if (kind == 'poll') {
    final opts = _choices(body['opts']), q = cleanLine(body['text'], 300);
    if (q.isEmpty || opts.length < 2) return null;
    return {'text': q, 'opts': opts, if (body['multi'] == 1) 'multi': 1};
  }
  if (kind != 'file') return null;
  final k = body['key'];
    // Written without internet: the file itself comes from the phone it is on.
  final near = body['blob'] == null && body['near'] == 1;
  if (!near && (body['blob'] is! String || !_blob.hasMatch(body['blob'] as String)) || k is! Map) return null;
  final wave = body['wave'], once = body['once'] == 1 && cut(body['mime'], 100).startsWith('image/');
  return {
    'name': cut(body['name'], 200), 'mime': cut(body['mime'], 100), if (near) 'near': 1 else 'blob': body['blob'], //
    'size': intIn(body['size'], 0, 100 << 20),
    'key': {for (final f in const ['k', 'iv', 'h']) f: cut(k[f], 64)},
    if (body['w'] != null && body['h'] != null) ...{'w': intIn(body['w'], 1, 100000, 4), 'h': intIn(body['h'], 1, 100000, 3)},
    if (body['voice'] == 1) ...{
      'voice': 1, 'secs': intIn(body['secs'], 0, 86400), //
      'wave': [if (wave is List) for (final v in wave.take(100)) intIn(v, 0, 255)],
    },
    if (text.isNotEmpty) 'text': text,
    if (once) 'once': 1,
    if (body['stk'] == 1 && !once && cut(body['mime'], 100).startsWith('image/')) 'stk': 1,
    if (body['fwd'] == 1 && !once) 'fwd': 1,
    if (isId(body['alb']) && !once) 'alb': body['alb'],
  };
}

/// The end of 2099. No time capsule opens later than that.
const _latest = 4102444799000;

/// Different, and none of them empty. Nothing at all when that is not so.
List<String> _choices(Object? v) {
  final all = [for (final o in (v is List ? v : const []).take(maxChoices)) cleanLine(o, 100)];
  return all.any((o) => o.isEmpty) || all.toSet().length != all.length ? const [] : all;
}

/// Someone's moves in a game. Whether each is allowed is up to [Board].
List<int> cleanMoves(Object? v, Game g) {
  if (v is! List || v.length > (g.cells + 1) ~/ 2 || v.any((i) => i is! int || i < 0 || i >= g.places)) return const [];
  return [...v.cast<int>()];
}

/// The most choices a poll can have.
const maxChoices = 10;

/// The most things a shared list can hold, with those taken off it, and how
/// long the name of each can be.
const maxItems = 200, maxItem = 100;

/// A change to one thing on a list that began with [n] of them, or to a cost
/// shared by [people]. Null when it makes no sense.
({String item, int state, int rev, int at, String text})? cleanItem(Object? v, int n, int now, {int people = 0}) {
  if (v is! Map) return null;
  final i = v['i'], s = v['s'], r = v['r'], first = i is String ? int.tryParse(i) : null;
  if (s is! int || s < 0 || s > 2 || r is! int || r < 1) return null;
  if (first != null && '$first' == i && first >= 0 && first < n) return (item: i as String, state: s, rev: r, at: 0, text: '');
  final text = people > 0 ? cleanCost(v['n'], people) : cleanLine(v['n'], maxItem);
  return !isId(i) || text.isEmpty ? null : (item: i as String, state: s, rev: r, at: intIn(v['a'], 1, now + 1000, now), text: text);
}

/// What someone chose in a poll of [n] choices. Empty takes their vote back.
List<int> cleanVote(Object? v, int n, {required bool multi}) {
  final s = {if (v is List) for (final i in v.take(maxChoices)) if (i is int && i >= 0 && i < n) i}.toList()..sort();
  return multi || s.length < 2 ? s : const [];
}

/// People named in a message, kept only when their name is really in it.
Map<String, dynamic> _mentions(Object? at, String text) {
  final out = <Map<String, dynamic>>[];
  for (final p in (at is List ? at : const []).take(20)) {
    if (p is! Map || !isKey(p['u'])) continue;
    final n = cleanName(p['n']);
    if (n.isNotEmpty && text.contains('@$n')) out.add({'u': p['u'], 'n': n});
  }
  return out.isEmpty ? const {} : {'at': out};
}

/// The largest profile photo that still fits in one envelope after encryption.
const maxPhoto = 32 << 10;

/// A profile photo as other people may send it: a small JPEG of a sensible
/// size, or empty for none. Null when it is anything else.
bool isPhoto(Uint8List d) {
  if (d.length > maxPhoto || d.length < 30 || d[0] != 0xff || d[1] != 0xd8) return false;
  final n = photoPixels(d);
  return n > 0 && n <= 1 << 20;
}

Uint8List? cleanPhoto(Object? s) {
  if (s is! String || s.length > maxPhoto * 4 ~/ 3 + 4) return null;
  try {
    final d = unb64(s);
    return d.isEmpty || isPhoto(d) ? d : null;
  } catch (_) {
    return null;
  }
}

GroupState? cleanGroup(Object? g, int maxGroup) {
  if (g is! Map || !isGroupId(g['id']) || g['members'] is! List || g['ver'] is! int) return null;
  final members = <Member>[], seen = <String>{};
  for (final m in g['members'] as List) {
    if (m is! Map || !isKey(m['u']) || !seen.add(m['u'] as String)) return null;
    members.add(Member(m['u'] as String, cleanName(m['n']), admin: m['a'] == 1));
  }
  if (members.length > maxGroup) return null;
  return GroupState(g['id'] as String, cleanName(g['name']), members, g['ver'] as int);
}

/// A reaction from someone else: an emoji, or empty to take it back. Null for
/// anything else, so words cannot be stuck to a message.
String? cleanReaction(Object? v) => v == null || v == '' ? '' : (v is String && v.length <= 24 && !v.contains(RegExp(r'\s')) && onlyEmoji(v) ? v : null);
