import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'crypto.dart';

/// A radio that carries bytes, in order, between directly connected phones.
abstract class MeshTransport {
  /// Called with a link id when a neighbour connects or goes away.
  void Function(String link, bool up)? onLink;
  void Function(String link, Uint8List chunk)? onChunk;
  int mtu(String link);
  Future<void> send(String link, Uint8List chunk);
  Future<void> start();
  Future<void> stop();
}

class _Packet {
  _Packet(this.ttl, this.expiry, this.dest, this.body) : id = idOf(dest, body);
  final int ttl, expiry; // expiry in unix minutes
  final Uint8List dest, body;
  final String id;

  // Derived from the content, so nobody can suppress a message by reusing its id.
  static String idOf(List<int> dest, List<int> body) => b64(sha256([...dest, ...body]).sublist(0, 9));

  Uint8List encode(int ttl) {
    final h = ByteData(6)
      ..setUint8(0, 1)
      ..setUint8(1, ttl)
      ..setUint32(2, expiry);
    return Uint8List.fromList([...h.buffer.asUint8List(), ...dest, ...body]);
  }

  static _Packet? decode(Uint8List b) {
    if (b.length < 14 + 48 || b.length > MeshRouter.maxPacket || b[0] != 1) return null;
    final h = ByteData.sublistView(b);
    return _Packet(h.getUint8(1), h.getUint32(2), b.sublist(6, 14), b.sublist(14));
  }
}

/// A packet that is carried for a while, as it is kept on this phone. [from]
/// is the neighbour it came from, [up] whether the relay should still get it.
typedef Carried = ({Uint8List packet, String from, bool up});

/// What is carried, with fair shares: when it gets too much, the neighbour that
/// brought the most loses its oldest. One that sends without end pushes out its
/// own packets and nobody else's. What we wrote ourselves counts like the rest
/// that did not come from a neighbour, and has no better place than that.
class _Hold {
  _Hold(this.most, this.mostBytes);
  final int most, mostBytes;
  final _all = <String, ({_Packet p, String from})>{};
  final _count = <String, int>{}, _bytes = <String, int>{};
  int _total = 0;

  int get length => _all.length;
  bool has(String id) => _all.containsKey(id);
  Iterable<String> get ids => _all.keys;
  Iterable<_Packet> get packets => _all.values.map((e) => e.p);
  _Packet? operator [](String id) => _all[id]?.p;
  String fromOf(String id) => _all[id]?.from ?? '';

  void _add(String from, int n, int bytes) {
    _count[from] = (_count[from] ?? 0) + n;
    _bytes[from] = (_bytes[from] ?? 0) + bytes;
    _total += bytes;
    if (_count[from] == 0) {
      _count.remove(from);
      _bytes.remove(from);
    }
  }

  /// Returns the ids of what had to go.
  List<String> put(_Packet p, String from) {
    // A better copy stays with whoever brought it first, or somebody could take
    // over the packets of others and have them pushed out.
    final was = _all[p.id];
    if (was != null) remove(p.id);
    from = was?.from ?? from;
    _all[p.id] = (p: p, from: from);
    _add(from, 1, p.body.length);
    final gone = <String>[];
    while (_all.length > most || _total > mostBytes) {
      final by = _all.length > most ? _count : _bytes;
      final whose = by.entries.reduce((a, b) => b.value > a.value ? b : a).key;
      final id = _all.entries.firstWhere((e) => e.value.from == whose).key;
      remove(id);
      gone.add(id);
    }
    return gone;
  }

  void remove(String id) {
    final e = _all.remove(id);
    if (e != null) _add(e.from, -1, -e.p.body.length);
  }

  List<String> expire(int minute) {
    final old = [for (final e in _all.values) if (e.p.expiry <= minute) e.p.id];
    old.forEach(remove);
    return old;
  }

  /// One from each neighbour in turn, so that none has to wait for another.
  List<_Packet> take(int n) {
    final by = <String, List<_Packet>>{};
    for (final e in _all.values) {
      (by[e.from] ??= []).add(e.p);
    }
    final out = <_Packet>[];
    for (var i = 0; out.length < n && by.values.any((l) => l.length > i); i++) {
      out.addAll([for (final l in by.values) if (l.length > i) l[i]].take(n - out.length));
    }
    return out;
  }
}

/// How hard to look for other phones.
enum Pace {
  /// Not at all. Others still find us.
  rest,
  low,
  balanced,
  fast;

  /// [fresh] is just after starting or coming back to the app. [links] is how
  /// many phones to connect to ourselves.
  static ({Pace pace, int links, bool saving}) of({required int level, required bool charging, required bool saver, required bool visible, required bool fresh, required int near}) {
    if (!charging && (saver || level <= 15)) return (pace: near > 0 ? rest : low, links: 2, saving: true);
    if (fresh) return (pace: fast, links: 5, saving: false);
    if (charging || visible && level > 40) return (pace: balanced, links: 5, saving: false);
    return (pace: low, links: level > 30 ? 5 : 3, saving: false);
  }
}

/// Store-and-forward flooding for short sealed messages.
///
/// Phones relay for each other without learning anything useful: the body is
/// sealed, the sender is inside the seal, and the destination is a daily hint
/// says nothing to anyone who does not know the device.
///
/// In a crowd a packet goes to one neighbour at once, and the others are told
/// its id a little later. They ask for it if nobody else brought it by then.
class MeshRouter {
  MeshRouter({required this.transport, required this.device, required this.deliver, DateTime Function()? clock, Random? lot, this._pause})
    : _clock = clock ?? DateTime.now, _lot = lot ?? Random.secure() {
    transport
      ..onLink = _link
      ..onChunk = _chunk;
  }

  static const maxHops = 7;
  static const maxPacket = 12 << 10;
  static const _maxHeld = 400;
  static const _maxHeldBytes = 1 << 20;
  static const _hold = Duration(hours: 6);
  static const _perMinute = 120; // packets accepted per neighbour

  final MeshTransport transport;
  final String device;
  final Future<void> Function(String body) deliver;
  final DateTime Function() _clock;
  final Random _lot;

  final _links = <String, _Link>{};
  final _seen = <String, ({int ttl, int expiry})>{}; // the best copy so far
  final _held = _Hold(_maxHeld, _maxHeldBytes);

  /// How long to wait before telling the rest of a crowd.
  final Duration Function()? _pause;
  Timer? _telling, _asking;
  static const _few = 2; // no more than this, and all get it at once

  /// What we asked a neighbour for, and who else has it.
  final _asked = <String, ({String link, List<String> others, int ttl, int expiry})>{};

  final _unsaved = <String>{};

  /// Packets taken this minute from links that are gone, or a neighbour could
  /// start counting again by leaving and coming back.
  int _before = 0, _beforeAt = 0;

  void Function()? onChange;

  /// A neighbour now has one of our own messages.
  void Function(String id)? onPassed;

  /// There is something to pass on to the internet, or a ticket to use.
  void Function()? onErrand;

  final _own = <String>{}; // only ever kept here: neighbours must not be able to tell
  final _up = _Hold(_maxHeld, _maxHeldBytes); // heard, and not yet passed on to the internet
  final _tickets = <String, ({String ticket, int until, String from})>{};

  /// Something changed in what is carried. See [changes].
  void Function()? onCarry;

  void _note(Iterable<String> ids) {
    if (ids.isEmpty) return;
    final first = _unsaved.isEmpty;
    _unsaved.addAll(ids);
    if (first) onCarry?.call();
  }

  /// What is different since the last time: null for what is gone.
  Map<String, Carried?> changes() {
    final out = <String, Carried?>{
      for (final i in _unsaved)
        i: switch (_held[i]) { null => null, final p => (packet: p.encode(p.ttl), from: _held.fromOf(i), up: _up.has(i)) }, //
    };
    _unsaved.clear();
    return out;
  }

  /// Takes up again what was carried before the app was closed. Called before
  /// there are any neighbours.
  void restore(Iterable<Carried> all) {
    final m = _minute;
    for (final c in all) {
      final p = _Packet.decode(c.packet);
      if (p == null || p.expiry <= m || p.expiry > m + _hold.inMinutes + 60) continue;
      _seen[p.id] = (ttl: p.ttl, expiry: p.expiry);
      _note(_held.put(p, c.from));
      if (c.up) _up.put(p, c.from);
    }
  }

  int get neighbours => _links.length;

  int get _minute => _clock().millisecondsSinceEpoch ~/ 60000;

  static Uint8List hint(String device, int day) =>
      sha256(utf8.encode('tacitly-mesh-v1|$device|$day')).sublist(0, 8);

  bool _mine(Uint8List dest) {
    final day = _minute ~/ 1440;
    return [day, day - 1, day + 1].any((d) => _same(hint(device, d), dest));
  }

  static bool _same(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> start() => transport.start();

  Future<void> stop() async {
    _telling?.cancel();
    _asking?.cancel();
    _telling = _asking = null;
    await transport.stop();
    _links.clear();
    _asked.clear();
    _tickets.clear();
    onChange?.call();
  }

  static String idOf(List<int> dest, List<int> body) => _Packet.idOf(dest, body);

  Uint8List hintNow(String device) => hint(device, _minute ~/ 1440);

  /// Offers a sealed envelope to the mesh and returns its id there. Null when it
  /// is too big to carry. With [first] it goes ahead of what else is waiting.
  Future<String?> send(String device, String body, {bool first = false}) async {
    final raw = unb64(body);
    if (!fits(raw.length)) return null;
    final p = _fresh(hintNow(device), raw);
    if (_own.length > 2000) _own.remove(_own.first);
    _own.add(p.id);
    _offer(p, first: first);
    return p.id;
  }

  bool carries(String id) => _held.has(id);

  static bool fits(int bytes) => bytes + 14 <= maxPacket;

  // Not a round number of hours, which would say that it was written just now.
  _Packet _fresh(Uint8List dest, Uint8List body) => _Packet(maxHops, _minute + _hold.inMinutes - _lot.nextInt(60), dest, body);

  void _offer(_Packet p, {bool first = false}) {
    _seen[p.id] = (ttl: maxHops, expiry: p.expiry);
    _keep(p, '');
    _forward(p, maxHops, first: first);
  }

  // ------------------------------------------------- for whoever can read it

  static final _hereTo = sha256(utf8.encode('tacitly-here-v1')).sublist(0, 8);
  static final _roomTo = sha256(utf8.encode('tacitly-nearby-room-v1')).sublist(0, 8);

  /// Signs of contacts being near, and what is said in rooms. Everyone nearby
  /// gets all of them, and only those who have the key can make anything of it.
  void Function(Uint8List body)? onHere, onRoom;

  /// Says that we are here. Goes no further than two or three phones, and is
  /// not carried around: it is only true right now.
  void here(Uint8List token) {
    final p = _Packet(2 + _lot.nextInt(2), _minute + 6, _hereTo, Uint8List.fromList([...token, ...List.generate(32, (_) => _lot.nextInt(256))]));
    _seen[p.id] = (ttl: p.ttl, expiry: p.expiry);
    _forward(p, p.ttl);
  }

  void inRoom(Uint8List body, {bool first = false}) {
    if (fits(body.length)) _offer(_Packet(maxHops, _minute + 25 + _lot.nextInt(10), _roomTo, body), first: first);
  }

  // ---------------------------------------------------- errands for neighbours

  /// Where tickets go. They are for whoever has internet.
  static final _ticketTo = sha256(utf8.encode('tacitly-ticket-v1')).sublist(0, 8);

  /// Asks phones with internet to collect what waits for us at the relay. The
  /// ticket names us only by our hint of the day, and is good for ten minutes.
  void askForMail(String Function(String) sign) {
    final h = hintNow(device), until = _minute + 10;
    final sig = unb64(sign('tacitly-fetch-v1|${b64(h)}|$until'));
    _offer(_Packet(maxHops, until, _ticketTo, Uint8List.fromList([...h, ...(ByteData(4)..setUint32(0, until)).buffer.asUint8List(), ...sig])));
  }

  /// Tickets heard nearby that are still good.
  List<String> get tickets {
    _tickets.removeWhere((_, t) => t.until <= _minute);
    return [for (final t in _tickets.values) t.ticket];
  }

  /// What was heard and has not gone to the relay from here.
  List<({String id, String to, String body})> errands(int most) {
    _up.expire(_minute);
    return [for (final p in _up.take(most)) (id: p.id, to: b64(p.dest), body: b64(p.body))];
  }

  void done(Iterable<String> ids) {
    ids.forEach(_up.remove);
    _note([for (final i in ids) if (_held.has(i)) i]);
  }

  /// Hands out what the relay gave us for someone nearby.
  void pass(String to, String body) {
    final dest = unb64(to), raw = unb64(body);
    if (dest.length != 8 || !fits(raw.length)) return;
    final p = _fresh(dest, raw);
    if (!_seen.containsKey(p.id)) _offer(p);
  }

  void _errand(_Packet p, String from) {
    if (_same(p.dest, _hereTo)) return onHere?.call(p.body);
    if (_same(p.dest, _roomTo)) return onRoom?.call(p.body);
    if (_same(p.dest, _ticketTo)) {
      if (p.body.length != 76) return;
      final until = ByteData.sublistView(p.body).getUint32(8);
      if (until <= _minute || until > _minute + 15 || _tickets.length >= 20 || _tickets.values.where((t) => t.from == from).length >= 5) return;
      _tickets[b64(p.body.sublist(0, 8))] = (ticket: b64(p.body), until: until, from: from);
    } else {
      _up.put(p, from);
    }
    onErrand?.call();
  }

  void _keep(_Packet p, String from) => _note([p.id, ..._held.put(p, from)]);

  void _expire() => _note(_held.expire(_minute));

  /// [again] is for a copy that is clearly better than the one before, which
  /// those who have it should get too.
  void _forward(_Packet p, int ttl, {String? except, bool first = false, bool again = false}) {
    final to = [for (final l in _links.values) if (l.id != except && (again || !l.has.contains(p.id))) l];
    // What is said in rooms cannot wait, and what is not kept cannot be asked for.
    final now = _same(p.dest, _roomTo);
    if (now || ttl <= 1 || to.length <= _few || !_held.has(p.id)) {
      for (final l in to) {
        _give(l, p, ttl, first: first || now);
      }
      return;
    }
    to.shuffle(_lot);
    var one = false;
    for (final l in to) {
      if (!l.modern || !one) {
        one |= l.modern;
        _give(l, p, ttl, first: first);
      } else {
        l.later[p.id] = again;
      }
    }
    _telling ??= Timer(_pause?.call() ?? Duration(milliseconds: 500 + _lot.nextInt(500)), () {
      _telling = null;
      _links.values.forEach(_tell);
    });
  }

  /// Names what we have to a neighbour who may not have it yet.
  void _tell(_Link l) {
    final ps = [for (final e in l.later.entries) if (e.value || !l.has.contains(e.key)) ?_held[e.key]];
    l.later.clear();
    for (var i = 0; i < ps.length; i += 40) {
      final b = BytesBuilder(copy: false);
      for (final p in ps.skip(i).take(40)) {
        l.offered.add(p.id);
        b
          ..add(unb64(p.id))
          ..addByte(p.ttl)
          ..add((ByteData(4)..setUint32(0, p.expiry)).buffer.asUint8List());
      }
      l.queue(_Kind.have, b.takeBytes());
    }
  }

  /// Not worth another round for a single hop more: in a crowd the same packet
  /// comes over many ways, each a little different.
  bool _better(({int ttl, int expiry})? before, int hops, int expiry) =>
      before == null || hops >= before.ttl + 2 || expiry >= before.expiry + 60;

  void _heardOf(_Link l, Uint8List d) {
    final ask = <String>[];
    var mine = _asked.values.where((a) => a.link == l.id).length;
    for (var i = 0; i + 14 <= d.length; i += 14) {
      final id = b64(d.sublist(i, i + 9)), ttl = min(d[i + 9], maxHops), expiry = ByteData.sublistView(d, i + 10, i + 14).getUint32(0);
      _has(l, id);
      if (ttl == 0 || expiry <= _minute || expiry > _minute + _hold.inMinutes + 60 || !_better(_seen[id], ttl, expiry)) continue;
      final was = _asked[id];
      if (was != null) {
        if (was.link != l.id && was.others.length < 5 && !was.others.contains(l.id)) was.others.add(l.id);
      } else if (_asked.length < 2000 && mine++ < _maxHeld) {
        _asked[id] = (link: l.id, others: [], ttl: ttl, expiry: expiry);
        ask.add(id);
      }
    }
    _want(l, ask);
  }

  void _want(_Link l, List<String> ids) {
    if (ids.isEmpty) return;
    l.heard = _clock();
    l.queue(_Kind.want, Uint8List.fromList([for (final i in ids) ...unb64(i)]), first: true);
    _asking ??= Timer.periodic(const Duration(seconds: 2), (_) => _askOthers());
  }

  /// Whoever said to have something may be gone, or may never have had it.
  void _askOthers() {
    final next = <String, List<String>>{};
    for (final e in _asked.entries.toList()) {
      final l = _links[e.value.link];
      if (l != null && _clock().difference(l.heard).inSeconds < 5) continue;
      final others = e.value.others.where(_links.containsKey).toList();
      if (others.isEmpty) {
        _asked.remove(e.key);
        continue;
      }
      final to = others.removeAt(0);
      _asked[e.key] = (link: to, others: others, ttl: e.value.ttl, expiry: e.value.expiry);
      (next[to] ??= []).add(e.key);
    }
    for (final e in next.entries) {
      _want(_links[e.key]!, e.value);
    }
    if (_asked.isEmpty) {
      _asking?.cancel();
      _asking = null;
    }
  }

  /// True when that is news.
  bool _has(_Link l, String id) {
    final fresh = l.has.add(id);
    if (l.has.length > 2000) l.has.remove(l.has.first);
    if (fresh && _own.contains(id)) onPassed?.call(id);
    return fresh;
  }

  void _give(_Link l, _Packet p, int ttl, {bool first = false}) {
    final fresh = l.has.add(p.id);
    if (l.has.length > 2000) l.has.remove(l.has.first);
    l.queue(_Kind.packet, p.encode(ttl), first: first, then: fresh && _own.contains(p.id) ? () => onPassed?.call(p.id) : null);
  }

  void _link(String id, bool up) {
    if (up) {
      final l = _links[id] = _Link(id, transport, _minute, _beforeAt == _minute ? _before : 0);
      _expire();
      // Say what we already carry, so the neighbour sends only what is new.
      l.queue(_Kind.digest, Uint8List.fromList([for (final k in _held.ids) ...unb64(k)]));
    } else if (_links.remove(id) case final l?) {
      final m = _minute, was = l.taken(m);
      _before = _beforeAt == m ? max(_before, was) : was;
      _beforeAt = m;
    }
    onChange?.call();
  }

  void _chunk(String id, Uint8List c) {
    final l = _links[id];
    final f = l?.assemble(c);
    if (l == null || f == null) return;
    switch (f.kind) {
      case _Kind.digest:
        // Said once, on meeting. Each time costs us all we carry.
        if (l.told || !l.accept(_minute)) return;
        l.told = true;
        l.modern = f.modern;
        for (var i = 0; i + 9 <= f.data.length && i < 9 * _maxHeld; i += 9) {
          l.has.add(b64(f.data.sublist(i, i + 9)));
        }
        _expire();
        final news = [for (final p in _held.packets) if (!l.has.contains(p.id) && p.ttl > 0) p];
        // It may have met others at the same time, who have the same to give.
        final name = l.modern && news.length > 3;
        for (final p in news) {
          name ? l.later[p.id] = false : _give(l, p, p.ttl);
        }
        if (name) _tell(l);
      case _Kind.have:
        if (l.acceptWord(_minute)) _heardOf(l, f.data);
      case _Kind.want:
        if (!l.acceptWord(_minute)) return;
        for (var i = 0; i + 9 <= f.data.length; i += 9) {
          final id = b64(f.data.sublist(i, i + 9)), p = _held[id];
          // Once, and only what we named to it.
          if (l.offered.remove(id) && p != null) _give(l, p, p.ttl);
        }
      case _Kind.packet:
        if (l.accept(_minute)) _packet(l, f.data);
    }
  }

  void _packet(_Link from, Uint8List raw) {
    final p = _Packet.decode(raw);
    if (p == null || p.expiry <= _minute || p.expiry > _minute + _hold.inMinutes + 60) return;
    from.heard = _clock();
    _asked.remove(p.id);
    _has(from, p.id);
    final before = _seen[p.id], hops = min(p.ttl, maxHops);
    // Hops and expiry are not part of the id. A copy sent out nearly spent must
    // not stop the real one, so a clearly better copy still goes on.
    if (!_better(before, hops, p.expiry)) return;
    // Better in one way must not make it worse in the other.
    final best = max(hops, before?.ttl ?? 0), until = max(p.expiry, before?.expiry ?? 0);
    _seen[p.id] = (ttl: best, expiry: until);
    if (_seen.length > 5000) _seen.remove(_seen.keys.first);
    if (before == null) _mine(p.dest) ? unawaited(deliver(b64(p.body))) : _errand(p, from.id);
    // Our own packets travel on like any other. A phone that kept one back
    // would be telling its neighbours whose it is.
    // With all its hops left, it goes on like that every other time. If it never
    // did, one that has them all could only come from whoever wrote it.
    final ttl = best == maxHops && _lot.nextBool() ? best : best - 1;
    if (ttl <= 0) return;
    final next = _Packet(ttl, until, p.dest, p.body);
    // One at its last hop goes no further than here, so to carry it around would
    // let whoever sent it know this phone again.
    if (ttl > 1) _keep(next, from.id);
    _forward(next, ttl, except: from.id, again: before != null);
  }
}

/// digest: ids of all we carry, on meeting. have: ids with hops and expiry of
/// what we could give. want: ids of what we would like of that.
enum _Kind { digest, packet, have, want }

/// Splits frames into radio-sized chunks and puts them back together.
/// First byte of a chunk: bit 0 = first, bit 1 = last, bit 2 = packet frame,
/// bit 3 = a digest from a phone that knows have and want, bit 4 = have, bit 5 = want.
class _Link {
  _Link(this.id, this._t, this._window, this._count);
  final String id;
  final MeshTransport _t;
  final _out = Queue<(_Kind, Uint8List, void Function()?)>(), _fast = Queue<(_Kind, Uint8List, void Function()?)>();
  bool _sending = false;
  BytesBuilder? _in;
  _Kind _kind = _Kind.digest;
  int _window, _count;
  bool told = false;
  bool modern = false; // knows have and want

  final has = <String>{}; // sent over this link already, in either direction
  final later = <String, bool>{}; // to be named soon, and whether it is a better copy
  final offered = <String>{};
  DateTime heard = DateTime(0); // the last packet, or when we asked for one
  int _words = 0, _wordsIn = 0;

  bool acceptWord(int minute) {
    if (minute != _wordsIn) _words = 0;
    _wordsIn = minute;
    return ++_words <= 300;
  }

  int taken(int minute) => minute == _window ? _count : 0;

  bool accept(int minute) {
    if (minute != _window) {
      _window = minute;
      _count = 0;
    }
    return ++_count <= MeshRouter._perMinute;
  }

  void queue(_Kind k, Uint8List d, {bool first = false, void Function()? then}) {
    if (_out.length + _fast.length > 500) return;
    // In the order they came: a voice in the wrong order is noise.
    (first ? _fast : _out).add((k, d, then));
    if (!_sending) unawaited(_drain());
  }

  Future<void> _drain() async {
    _sending = true;
    try {
      while (_out.isNotEmpty || _fast.isNotEmpty) {
        final (k, d, then) = (_fast.isEmpty ? _out : _fast).removeFirst();
        final n = _t.mtu(id) - 1;
        for (var i = 0; i == 0 || i < d.length; i += n) {
          final end = min(i + n, d.length);
          final flags = (i == 0 ? 1 : 0) | (end >= d.length ? 2 : 0) | const {_Kind.packet: 4, _Kind.digest: 8, _Kind.have: 16, _Kind.want: 32}[k]!;
          await _t.send(id, Uint8List.fromList([flags, ...d.sublist(i, end)]));
        }
        then?.call();
      }
    } catch (_) {
      _fast.clear();
      _out.clear(); // The link is gone. Held packets go out on the next one.
    } finally {
      _sending = false;
    }
  }

  bool _new = false;
  ({_Kind kind, Uint8List data, bool modern})? assemble(Uint8List c) {
    if (c.isEmpty) return null;
    if (c[0] & 1 != 0) {
      _in = BytesBuilder(copy: false);
      _new = c[0] & 8 != 0;
      _kind = c[0] & 4 != 0 ? _Kind.packet : c[0] & 16 != 0 ? _Kind.have : c[0] & 32 != 0 ? _Kind.want : _Kind.digest;
    }
    final b = _in;
    if (b == null) return null;
    b.add(c.sublist(1));
    if (b.length > MeshRouter.maxPacket) {
      _in = null;
      return null;
    }
    if (c[0] & 2 == 0) return null;
    _in = null;
    return (kind: _kind, data: b.takeBytes(), modern: _new);
  }
}
