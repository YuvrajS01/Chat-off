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

/// Store-and-forward flooding for short sealed messages.
///
/// Phones relay for each other without learning anything useful: the body is
/// sealed, the sender is inside the seal, and the destination is a daily hint
/// says nothing to anyone who does not know the device.
class MeshRouter {
  MeshRouter({required this.transport, required this.device, required this.deliver, DateTime Function()? clock, Random? lot})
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
  final _held = <String, _Packet>{};
  int _heldBytes = 0;

  /// Packets taken this minute from links that are gone, or a neighbour could
  /// start counting again by leaving and coming back.
  int _before = 0, _beforeAt = 0;

  void Function()? onChange;

  /// A neighbour now has one of our own messages.
  void Function(String id)? onPassed;

  /// There is something to pass on to the internet, or a ticket to use.
  void Function()? onErrand;

  final _own = <String>{}; // only ever kept here: neighbours must not be able to tell
  final _up = <String, _Packet>{}; // heard, and not yet passed on to the internet
  int _upBytes = 0;
  final _tickets = <String, ({String ticket, int until})>{};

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
    await transport.stop();
    _links.clear();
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

  static bool fits(int bytes) => bytes + 14 <= maxPacket;

  // Not a round number of hours, which would say that it was written just now.
  _Packet _fresh(Uint8List dest, Uint8List body) => _Packet(maxHops, _minute + _hold.inMinutes - _lot.nextInt(60), dest, body);

  void _offer(_Packet p, {bool first = false}) {
    _seen[p.id] = (ttl: maxHops, expiry: p.expiry);
    _keep(p);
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
    _up.removeWhere((_, p) {
      if (p.expiry > _minute) return false;
      _upBytes -= p.body.length;
      return true;
    });
    return [for (final p in _up.values.take(most)) (id: p.id, to: b64(p.dest), body: b64(p.body))];
  }

  void done(Iterable<String> ids) {
    for (final i in ids) {
      _upBytes -= _up.remove(i)?.body.length ?? 0;
    }
  }

  /// Hands out what the relay gave us for someone nearby.
  void pass(String to, String body) {
    final dest = unb64(to), raw = unb64(body);
    if (dest.length != 8 || !fits(raw.length)) return;
    final p = _fresh(dest, raw);
    if (!_seen.containsKey(p.id)) _offer(p);
  }

  void _errand(_Packet p) {
    if (_same(p.dest, _hereTo)) return onHere?.call(p.body);
    if (_same(p.dest, _roomTo)) return onRoom?.call(p.body);
    if (_same(p.dest, _ticketTo)) {
      if (p.body.length != 76) return;
      final until = ByteData.sublistView(p.body).getUint32(8);
      if (until <= _minute || until > _minute + 15 || _tickets.length >= 20) return;
      _tickets[b64(p.body.sublist(0, 8))] = (ticket: b64(p.body), until: until);
    } else {
      _up[p.id] = p;
      _upBytes += p.body.length;
      while (_up.length > _maxHeld || _upBytes > _maxHeldBytes) {
        _upBytes -= _up.remove(_up.keys.first)!.body.length;
      }
    }
    onErrand?.call();
  }

  void _keep(_Packet p) {
    _heldBytes -= _held.remove(p.id)?.body.length ?? 0;
    _held[p.id] = p;
    _heldBytes += p.body.length;
    // Not even our own are spared: what outlasts a flood would show whose it is.
    // They are offered again as long as the server has not taken them.
    while (_held.length > _maxHeld || _heldBytes > _maxHeldBytes) {
      _heldBytes -= _held.remove(_held.keys.first)!.body.length;
    }
  }

  void _expire() {
    final m = _minute;
    _held.removeWhere((_, p) {
      if (p.expiry > m) return false;
      _heldBytes -= p.body.length;
      return true;
    });
  }

  void _forward(_Packet p, int ttl, {String? except, bool first = false}) {
    for (final l in _links.values) {
      if (l.id != except) _give(l, p, ttl, first: first);
    }
  }

  void _give(_Link l, _Packet p, int ttl, {bool first = false}) {
    final fresh = l.gave.add(p.id);
    if (l.gave.length > 2000) l.gave.remove(l.gave.first);
    l.queue(_Kind.packet, p.encode(ttl), first: first, then: fresh && _own.contains(p.id) ? () => onPassed?.call(p.id) : null);
  }

  void _link(String id, bool up) {
    if (up) {
      final l = _links[id] = _Link(id, transport, _minute, _beforeAt == _minute ? _before : 0);
      _expire();
      // Say what we already carry, so the neighbour sends only what is new.
      l.queue(_Kind.digest, Uint8List.fromList([for (final k in _held.keys) ...unb64(k)]));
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
        final has = <String>{for (var i = 0; i + 9 <= f.data.length; i += 9) b64(f.data.sublist(i, i + 9))};
        _expire();
        for (final p in _held.values.toList()) {
          if (!has.contains(p.id) && !l.gave.contains(p.id) && p.ttl > 0) _give(l, p, p.ttl);
        }
      case _Kind.packet:
        if (l.accept(_minute)) _packet(l, f.data);
    }
  }

  void _packet(_Link from, Uint8List raw) {
    final p = _Packet.decode(raw);
    if (p == null || p.expiry <= _minute || p.expiry > _minute + _hold.inMinutes + 60) return;
    final before = _seen[p.id], hops = min(p.ttl, maxHops);
    // Hops and expiry are not part of the id. A copy sent out nearly spent must
    // not stop the real one, so a clearly better copy still goes on.
    if (before != null && hops <= before.ttl && p.expiry < before.expiry + 60) return;
    // Better in one way must not make it worse in the other.
    final best = max(hops, before?.ttl ?? 0), until = max(p.expiry, before?.expiry ?? 0);
    _seen[p.id] = (ttl: best, expiry: until);
    if (_seen.length > 5000) _seen.remove(_seen.keys.first);
    if (before == null) _mine(p.dest) ? unawaited(deliver(b64(p.body))) : _errand(p);
    // Our own packets travel on like any other. A phone that kept one back
    // would be telling its neighbours whose it is.
    // With all its hops left, it goes on like that every other time. If it never
    // did, one that has them all could only come from whoever wrote it.
    final ttl = best == maxHops && _lot.nextBool() ? best : best - 1;
    if (ttl <= 0) return;
    final next = _Packet(ttl, until, p.dest, p.body);
    // One at its last hop goes no further than here, so to carry it around would
    // let whoever sent it know this phone again.
    if (ttl > 1) _keep(next);
    _forward(next, ttl, except: from.id);
  }
}

enum _Kind { digest, packet }

/// Splits frames into radio-sized chunks and puts them back together.
/// First byte of a chunk: bit 0 = first, bit 1 = last, bit 2 = packet frame.
class _Link {
  _Link(this.id, this._t, this._window, this._count);
  final String id;
  final MeshTransport _t;
  final _out = Queue<(_Kind, Uint8List, void Function()?)>();
  bool _sending = false;
  BytesBuilder? _in;
  _Kind _kind = _Kind.digest;
  int _window, _count;
  bool told = false;
  final gave = <String>{}; // sent over this link already

  int taken(int minute) => minute == _window ? _count : 0;

  bool accept(int minute) {
    if (minute != _window) {
      _window = minute;
      _count = 0;
    }
    return ++_count <= MeshRouter._perMinute;
  }

  void queue(_Kind k, Uint8List d, {bool first = false, void Function()? then}) {
    if (_out.length > 500) return;
    first ? _out.addFirst((k, d, then)) : _out.add((k, d, then));
    if (!_sending) unawaited(_drain());
  }

  Future<void> _drain() async {
    _sending = true;
    try {
      while (_out.isNotEmpty) {
        final (k, d, then) = _out.removeFirst();
        final n = _t.mtu(id) - 1;
        for (var i = 0; i == 0 || i < d.length; i += n) {
          final end = min(i + n, d.length);
          final flags = (i == 0 ? 1 : 0) | (end >= d.length ? 2 : 0) | (k == _Kind.packet ? 4 : 0);
          await _t.send(id, Uint8List.fromList([flags, ...d.sublist(i, end)]));
        }
        then?.call();
      }
    } catch (_) {
      _out.clear(); // The link is gone. Held packets go out on the next one.
    } finally {
      _sending = false;
    }
  }

  ({_Kind kind, Uint8List data})? assemble(Uint8List c) {
    if (c.isEmpty) return null;
    if (c[0] & 1 != 0) {
      _in = BytesBuilder(copy: false);
      _kind = c[0] & 4 != 0 ? _Kind.packet : _Kind.digest;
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
    return (kind: _kind, data: b.takeBytes());
  }
}
