import 'dart:convert';

import 'checks.dart' show isKey;
import 'costs.dart';
import 'games.dart';
import 'guess.dart';
import 'marks.dart';

/// Whether two answers from the database say the same, however deep they go.
bool same(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!same(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) return a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && same(e.value, b[e.key]));
  if (a is Set && b is Set) return a.length == b.length && a.containsAll(b);
  return a == b;
}

/// Equal when everything it holds is, so that a page need not draw what it
/// shows already.
abstract class Held {
  const Held();
  List<Object?> get held;
  @override
  bool operator ==(Object other) => identical(this, other) || other.runtimeType == runtimeType && same(held, (other as Held).held);
  @override
  int get hashCode => held.first.hashCode;
}

/// What our own chat is called.
const notesTitle = 'Notes to self';

/// A line someone wrote about themselves, which may end by itself.
class About {
  const About(this.text, [this.until = 0]);
  static const none = About('');
  final String text;

  /// When it ends, or 0.
  final int until;

  /// What to show now.
  String get now => until > 0 && until <= DateTime.now().millisecondsSinceEpoch ? '' : text;
}

enum Phase { loading, fresh, linking, ready, signedOut }

class Peer extends Held {
  Peer(Map<String, dynamic> r)
    : uid = r['uid'] as String,
      name = r['name'] as String,
      nick = r['nick'] as String? ?? '',
      state = r['state'] as String,
      _about = About(r['about'] as String? ?? '', r['about_until'] as int? ?? 0),
      verified = r['verified'] == 1;
  final String uid, state;

  /// What they call themselves, and what we call them. Only we ever see [nick].
  final String name, nick;
  final bool verified;
  final About _about;

  /// What they say about themselves. Only for people we have added.
  String get about => isContact ? _about.now : '';
  bool get isContact => state == 'contact' || state == 'out';
  @override
  List<Object?> get held => [uid, state, name, nick, verified, _about.text, _about.until];

  /// Our own chat, for notes.
  bool get isSelf => state == 'self';
  String get label => isSelf ? notesTitle : notOurs(nick.isNotEmpty ? nick : (name.isEmpty ? 'Unknown ${uid.length < 4 ? uid : uid.substring(0, 4)}' : name));

  /// Nobody else may pass for our own notes, or we would write them to a stranger.
  static String notOurs(String n) => sameName(n, notesTitle) ? '$n (someone else)' : n;

  /// Whether two names would look the same to a person reading them.
  static bool sameName(String a, String b) {
    String k(String s) => s.toLowerCase().replaceAll(RegExp(r'[\s\u200b-\u200d\u2060\ufeff.,_\-]+'), '');
    return k(a).isNotEmpty && k(a) == k(b);
  }
}

class Member extends Held {
  Member(this.uid, this.name, {this.admin = false});
  factory Member.of(Map j) => Member(j['u'] as String, j['n'] as String? ?? '', admin: j['a'] == 1);
  final String uid, name;
  final bool admin;
  @override
  List<Object?> get held => [uid, name, admin];
  Map<String, dynamic> toJson() => {'u': uid, 'n': name, if (admin) 'a': 1};
}

class GroupState extends Held {
  GroupState(this.id, this.name, this.members, this.ver);
  factory GroupState.of(Map j) => GroupState(
    j['id'] as String,
    j['name'] as String,
    [for (final m in j['members'] as List) Member.of(m as Map)],
    j['ver'] as int,
  );
  final String id, name;
  final List<Member> members;
  final int ver;
  @override
  List<Object?> get held => [id, name, ver, members];
  Map<String, dynamic> toJson() => {
    'id': id, 'name': name, 'ver': ver, 'members': [for (final m in members) m.toJson()], //
  };
  bool has(String uid) => members.any((m) => m.uid == uid);
  bool isAdmin(String uid) => members.any((m) => m.uid == uid && m.admin);
}

class Chat extends Held {
  Chat(this.id, this.title, {this.group, this.peer, this.timer = 0, this.last = 0, this.unread = 0, this.muted = false, this.mutedUntil = 0, this.later = false, this.pinned = false, this.archived = false, this.preview, this.by = '', this.top, this.named = false});
  final String id, title;
  final GroupState? group;
  final Peer? peer;
  final int timer, last, unread;
  final bool muted, pinned, archived;

  /// When the quiet ends, or 0 when it does not end by itself.
  final int mutedUntil;

  /// Marked as unread by hand.
  final bool later;

  /// Wants attention, for either reason.
  bool get waiting => unread > 0 || later;
  final Msg? preview;

  /// The message kept at the top, by id.
  final String? top;

  /// Someone wrote our name in a message we have not read.
  final bool named;

  /// Who sent [preview], in groups.
  final String by;
  bool get isGroup => group != null;
  bool get isNotes => peer?.isSelf ?? false;

  /// What stays as it is while messages come and go.
  List<Object?> get lasting => [id, title, group, peer, timer, muted, mutedUntil, pinned, archived, top];
  @override
  List<Object?> get held => [...lasting, last, unread, later, named, by, preview];
}

/// What people can say to a plan.
const planAnswers = ['Going', 'Maybe', 'Can’t make it'];

/// How a drawn face can feel, in the order they are sent as numbers. Only ever
/// add to the end.
const moods = ['Happy', 'Laughing', 'In love', 'Surprised', 'Sad', 'Angry', 'Sleepy', 'Winking', 'Cool', 'Party', 'Thinking', 'Shy'];

/// One thing on a shared list.
class Entry {
  const Entry(this.id, this.text, this.done, this.by);
  final String id, text, by;
  final bool done;
}

class Msg extends Held {
  /// [was] is the same message as it was read before. Taking it apart again is
  /// the slowest thing here, and most of the time nothing in it has changed.
  Msg(Map<String, dynamic> r, {Msg? was, this.reacts = const {}, this.votes = const {}, this.given = const {}, this.changes = const []})
    : id = r['id'] as String,
      chat = r['chat'] as String,
      sender = r['sender'] as String,
      ts = r['ts'] as int,
      kind = r['kind'] as String,
      _raw = r['body'] as String,
      body = was != null && was._raw == r['body'] ? was.body : _body(r['body'] as String),
      reply = r['reply'] as String?,
      status = r['status'] as int,
      ttl = r['ttl'] as int,
      expires = (r['expires'] as num?)?.toInt(),
      edited = r['edited'] == 1,
      starred = r['star'] == 1,
      nearby = r['via'] == 1,
      passed = r['passed'] as int? ?? 0;

  /// One damaged row must not hide the whole chat.
  static Map<String, dynamic> _body(String s) {
    try {
      return jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  final String id, chat, sender, kind;
  final int ts, status, ttl;
  final int? expires;
  final bool edited;
  final Map<String, dynamic> body;
  final String _raw;
  @override
  List<Object?> get held => [id, chat, sender, kind, ts, status, ttl, expires, edited, _raw, reply, nearby, passed, starred, reacts, votes, given, changes];
  final String? reply;
  final Map<String, String> reacts; // uid to emoji
  /// Came, or arrived, through phones nearby.
  final bool nearby;

  /// How many phones nearby took it to pass it on.
  final int passed;

  /// Marked to find again, which only we see.
  final bool starred;
  final Map<String, List<int>> votes; // uid to the choices they made
  /// Who answered an `ask`, and what they said. Null while we may not read it.
  final Map<String, String?> given;

  /// What happened to the things on a list since it was sent.
  final List<Map<String, dynamic>> changes;

  /// The things on a list as they are now.
  late final List<Entry> entries = () {
    if (kind != 'list') return const <Entry>[];
    final by = {for (final c in changes) c['item'] as String: c}, out = <Entry>[];
    void put(String id, String text, Map<String, dynamic>? c) {
      if (c?['state'] != 2) out.add(Entry(id, text, c?['state'] == 1, c?['uid'] as String? ?? sender));
    }

    for (final (i, s) in (body['items'] as List? ?? const []).cast<String>().indexed) {
      put('$i', s, by.remove('$i'));
    }
    final added = by.values.where((c) => c['text'] != '').toList()
      ..sort((a, b) => a['at'] != b['at'] ? (a['at'] as int).compareTo(b['at'] as int) : (a['item'] as String).compareTo(b['item'] as String));
    for (final c in added) {
      put(c['item'] as String, c['text'] as String, c);
    }
    return out;
  }();

  /// Who shares the costs written down here, with their names from back then.
  List<({String uid, String name})> get sharing => [if (kind == 'costs') for (final p in body['people'] as List) (uid: '${(p as Map)['u']}', name: '${p['n']}')];
  String get unit => body['unit'] as String? ?? '';

  /// What was paid so far, oldest first.
  late final List<Cost> costs = () {
    if (kind != 'costs') return const <Cost>[];
    final all = changes.where((c) => c['state'] == 0).toList()
      ..sort((a, b) => a['at'] != b['at'] ? (a['at'] as int).compareTo(b['at'] as int) : (a['item'] as String).compareTo(b['item'] as String));
    return [
      for (final c in all)
        if (jsonDecode(c['text'] as String) case [final String what, final int cents, final int payer, final List sharers]) Cost(c['item'] as String, what, cents, payer, sharers.cast<int>(), c['uid'] as String),
    ];
  }();

  /// When a plan is for, or 0, and where.
  int get planned => kind == 'plan' ? (body['at'] as num? ?? 0).toInt() : 0;
  String get place => kind == 'plan' ? body['place'] as String? ?? '' : '';

  /// What can be chosen in a poll.
  List<String> get choices => kind == 'plan' ? planAnswers : (body['opts'] as List? ?? const []).cast<String>();
  bool get manyChoices => body['multi'] == 1;

  /// What flies over the chat when it arrives, if anything.
  String? get fx => kind == 'text' ? body['fx'] as String? : null;

  /// A game goes between whoever sent it and [rival], who begins.
  String get rival => body['b'] as String? ?? '';
  late final Board? board = kind == 'game' ? Board(Game.values.asNameMap()[body['g']] ?? Game.tic, votes[rival] ?? const [], votes[sender] ?? const []) : null;

  /// Whose turn it is, and who won. Null when nobody.
  String? get turn => board == null || board!.over ? null : [rival, sender][board!.turn];
  String? get winner => board?.winner == null ? null : [rival, sender][board!.winner!];

  /// A word to guess, and everyone's guesses so far.
  String get secret => kind == 'word' ? body['word'] as String? ?? '' : '';
  List<String> guesses(String uid) => [for (final n in votes[uid] ?? const <int>[]) wordOf(n, secret.length)];
  bool found(String uid) => guesses(uid).lastOrNull == secret && secret.isNotEmpty;

  /// Nothing left to guess, or nothing to begin with as it is their own word.
  bool solved(String uid) => uid == sender || found(uid) || guesses(uid).length >= maxTries;

  /// A game of rock, paper, scissors, and what someone chose. Null while that is
  /// hidden, or when it was none of the three.
  bool get isHands => kind == 'ask' && body['hands'] == 1;
  int? hand(String uid) => switch (given[uid]) { '0' => 0, '1' => 1, '2' => 2, _ => null };

  /// Someone's account, passed on so that others can add them.
  ({String uid, String name})? get person => kind == 'card' ? (uid: '${body['who']}', name: '${body['name']}') : null;

  Luck? get luck => kind == 'luck' ? Luck.values.asNameMap()[body['g']] : null;
  List<int> get rolled => (body['v'] as List? ?? const []).cast<int>();

  /// How chance decided, in words.
  String get outcome => switch (luck) {
    null => '',
    Luck.coin => rolled[0] == 0 ? 'Heads' : 'Tails',
    Luck.dice => '${rolled[0] + 1} and ${rolled[1] + 1}',
    Luck.pick => choices[rolled[0]],
    Luck.ball => answers[rolled[0]],
  };

  /// People named in it, by the name written there.
  Map<String, String> get mentions => {for (final p in body['at'] as List? ?? const []) '${(p as Map)['n']}': '${p['u']}'};

  /// Photos sent together share this.
  String? get album => isImage ? body['alb'] as String? : null;

  /// What it says. Nothing yet while it is a time capsule that is still shut.
  String get text => sealed ? '' : body['text'] as String? ?? '';

  /// When this time capsule can be opened, or 0 for any other message.
  int get opens => kind == 'text' ? (body['opens'] as num? ?? 0).toInt() : 0;
  bool get sealed => opens > 0 && body['opened'] != 1;

  /// A photo that can be looked at one time, and whether that has happened.
  bool get once => kind == 'file' && body['once'] == 1;
  bool get spent => body['seen'] == 1;

  /// When to bring it up again, or 0. Known to this device only.
  int get remind => (body['remind'] as num? ?? 0).toInt();
  bool get reminded => body['reminded'] == 1;

  /// The moment at which it calls instead of only leaving a notice, or 0. Stays
  /// until somebody has answered.
  int get ring => (body['ring'] as num? ?? 0).toInt();

  /// Sent without a sound.
  bool get quiet => body['quiet'] == 1;
  /// Somebody asks for help.
  bool get isHelp => kind == 'safe' && body['s'] == 'help';
  bool get isImage => kind == 'file' && !once && (body['mime'] as String? ?? '').startsWith('image/');
  /// A picture from the stickers of a keyboard, shown small and without a frame.
  bool get isSticker => isImage && body['stk'] == 1;
  bool get isVoice => kind == 'file' && body['voice'] == 1;
  bool get forwarded => body['fwd'] == 1;

  /// Safe to offer as a name to save under: never a path.
  String get fileName {
    final n = (body['name'] is String ? body['name'] as String : '').split(RegExp(r'[/\\]')).last.replaceAll(RegExp(r'[\x00-\x1f\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '').trim();
    return n.isEmpty || n == '.' || n == '..' ? (isImage ? 'photo.jpg' : 'file') : n;
  }

  /// One line about it, for lists, quotes and notifications.
  String get summary => switch (kind) {
    'text' when sealed => 'Time capsule',
    _ when once => 'Photo to open once',
    'text' => plainOf(text.substring(0, cutAt(text, 400))),
    'info' => text,
    'poll' => 'Poll: $text',
    'ask' => isHands ? text : 'Question: $text',
    'word' => 'Guess my word',
    'card' => 'Contact: ${body['name']}',
    'safe' => '${isHelp ? 'I need help' : 'I’m safe'}${text.isEmpty ? '' : ': $text'}',
    'list' => 'List: $text',
    'plan' => 'Plan: $text',
    'costs' => 'Costs: $text',
    'face' => 'Sticker: ${moods[body['m'] as int? ?? 0]}',
    'game' => text,
    // Not how it went, or a notification would give it away.
    'luck' => text.isEmpty ? luck?.did ?? '' : '${luck?.did ?? ''}: $text',
    'deleted' => 'Message deleted',
    'call' => body['missed'] == 1 ? 'Missed call' : 'Call',
    _ when isVoice => 'Voice message',
    _ when isSticker => 'Sticker',
    _ when isImage => text.isNotEmpty ? plainOf(text) : body['mime'] == 'image/gif' ? 'GIF' : 'Photo',
    _ => fileName,
  };
}

typedef Numbers = ({int total, Map<String, int> by, List<int> hours, int days, int streak, int photos, int voice, int first, Map<String, int> wins, String? reaction, int reactions});

class CallSignal {
  CallSignal(this.uid, this.device, this.data, this.sentAt);
  final String uid, device;
  final Map<String, dynamic> data;
  final DateTime sentAt;
}

/// Leaves out what later signals from the same device made pointless: an offer
/// when a newer one follows, and anything about a connection they then ended.
List<CallSignal> stillTrue(List<CallSignal> all) {
  const link = {'offer', 'answer', 'ice', 'restart', 'now', 'cheer', 'rung', 'wait'};
  final ended = <String>{}, offered = <String>{}, out = <CallSignal>[];
  for (final s in all.reversed) {
    final a = s.data['a'], who = '${s.uid} ${s.device} ${s.data['c']}';
    if (link.contains(a) && ended.contains(who) || a == 'offer' && !offered.add(who)) continue;
    if (a == 'end') ended.add(who);
    out.add(s);
  }
  return out.reversed.toList();
}

/// Invite links carry the account key itself, so adding someone from one does
/// not depend on the relay telling the truth.
class Invite {
  Invite(this.uid, this.name, this.server, this.token, {this.device = '', this.seal = ''});
  final String uid, name, server, token;

  /// This very phone and the key to reach it, to meet without internet.
  final String device, seal;

  String _payload(bool here) => base64Url
      .encode(utf8.encode(jsonEncode({'u': uid, 'n': name, 's': server, 'k': token, if (here && device != '') ...{'d': device, 'x': seal}})))
      .replaceAll('=', '');

  /// The payload follows a #, which browsers never send to the server.
  String get link => '$server/i#${_payload(false)}';

  /// For the code on our screen. Only somebody in front of it needs the rest.
  String get code => '$server/i#${_payload(true)}';

  static Invite? parse(String s) {
    try {
      final p = s.trim().split('#').last;
      final j = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(p)))) as Map;
      final uid = j['u'] as String;
      if (base64Url.decode(base64Url.normalize(uid)).length != 32) return null;
      final d = j['d'], x = j['x'], here = isKey(d) && isKey(x);
      return Invite(uid, j['n'] as String? ?? '', j['s'] as String, j['k'] as String? ?? '', device: here ? d as String : '', seal: here ? x as String : '');
    } catch (_) {
      return null;
    }
  }
}
