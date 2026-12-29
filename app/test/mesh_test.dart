import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/direct.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/mesh.dart';
import 'package:tacitly/core/models.dart';
import 'package:tacitly/core/relay.dart';
import 'package:tacitly/core/room.dart';
import 'package:tacitly/platform/lan.dart';

import 'harness.dart';

/// Phones in a room: each can reach only the ones it is linked to.
class Air {
  final nodes = <String, FakeRadio>{};
  int chunks = 0, bytes = 0;
  void join(String a, String b) {
    nodes[a]!.peers.add(b);
    nodes[b]!.peers.add(a);
    nodes[a]!.onLink!(b, true);
    nodes[b]!.onLink!(a, true);
  }

  void part(String a, String b) {
    nodes[a]!.peers.remove(b);
    nodes[b]!.peers.remove(a);
    nodes[a]!.onLink!(b, false);
    nodes[b]!.onLink!(a, false);
  }
}

class FakeRadio extends MeshTransport {
  FakeRadio(this.air, this.me) {
    air.nodes[me] = this;
  }
  final Air air;
  final String me;
  final peers = <String>{};
  @override
  int mtu(String link) => 100;
  @override
  Future<void> send(String link, Uint8List c) async {
    if (!peers.contains(link)) throw StateError('gone');
    if (c.length > 100) throw StateError('chunk too big');
    air.chunks++;
    air.bytes += c.length;
    await Future<void>.delayed(Duration.zero);
    air.nodes[link]!.onChunk!(me, c);
  }

  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

/// Always says no, so that every phone takes a hop off.
class _No implements Random {
  @override
  bool nextBool() => false;
  @override
  int nextInt(int max) => 0;
  @override
  double nextDouble() => 0;
}

({MeshRouter r, List<String> got}) node(Air air, String name, {DateTime Function()? clock, Random? lot, Duration? pause}) {
  final got = <String>[];
  return (
    r: MeshRouter(transport: FakeRadio(air, name), device: 'dev-$name', deliver: (b) async => got.add(b), clock: clock, lot: lot, pause: () => pause ?? const Duration(milliseconds: 30)),
    got: got,
  );
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  setUpAll(initCrypto);

  test('crosses several hops, once, and stops at the hop limit', () async {
    final air = Air();
    final n = [for (var i = 0; i < 10; i++) node(air, 'n$i', lot: _No())];
    for (var i = 0; i < 9; i++) {
      air.join('n$i', 'n${i + 1}');
    }
    final body = b64(randomBytes(900));
    await n[0].r.send('dev-n5', body);
    await n[0].r.send('dev-n9', body);
    await settle();
    expect(n[5].got, [body]);
    expect(n[9].got, isEmpty, reason: 'nine hops is past the limit');
    for (final i in [1, 2, 3, 4, 6, 7, 8]) {
      expect(n[i].got, isEmpty);
    }
  });

  test('a full mesh does not storm', () async {
    final air = Air();
    final n = [for (var i = 0; i < 8; i++) node(air, 'n$i')];
    for (var i = 0; i < 8; i++) {
      for (var j = i + 1; j < 8; j++) {
        air.join('n$i', 'n$j');
      }
    }
    await settle();
    air.chunks = 0;
    await n[0].r.send('dev-n7', b64(randomBytes(80)));
    await settle();
    expect(n[7].got.length, 1);
    expect(air.chunks, lessThanOrEqualTo(8 * 7 * 2));
  });

  test('a phone carries messages between people who never meet', () async {
    final air = Air();
    final a = node(air, 'a'), m = node(air, 'm'), b = node(air, 'b');
    await a.r.send('dev-b', b64(randomBytes(300)));
    air.join('a', 'm');
    await settle();
    air.part('a', 'm');
    air.join('m', 'b');
    await settle();
    expect(b.got.length, 1);
    air.part('m', 'b');
    air.join('m', 'b');
    await settle();
    expect(b.got.length, 1, reason: 'no repeat on reconnect');
    expect(m.got, isEmpty);
  });

  /// A neighbour that speaks for itself: hears what is sent, and sends anything.
  ({List<Uint8List> heard, void Function(Uint8List) say, void Function(bool) link}) spy(Air air, String to) {
    final heard = <Uint8List>[], radio = FakeRadio(air, 'spy');
    var part = <int>[];
    radio.onChunk = (_, c) {
      if (c[0] & 1 != 0) part = [];
      part.addAll(c.sublist(1));
      if (c[0] & 2 != 0 && c[0] & 4 != 0) heard.add(Uint8List.fromList(part));
    };
    radio.onLink = (_, _) {};
    return (
      heard: heard,
      say: (p) => air.nodes[to]!.onChunk!('spy', Uint8List.fromList([7, ...p])),
      link: (on) {
        on ? air.join(to, 'spy') : air.part(to, 'spy');
        if (on) air.nodes[to]!.onChunk!('spy', Uint8List.fromList([3]));
      },
    );
  }

  Uint8List packet(int hops, int minutes, [int fill = 1]) => Uint8List.fromList([1, hops, ...(ByteData(4)..setUint32(0, DateTime.now().millisecondsSinceEpoch ~/ 60000 + minutes)).buffer.asUint8List(), ...List.filled(8, 9), ...List.generate(60, (i) => fill >> (8 * (i % 4)) & 255)]);

  test('the hops of a message do not say who wrote it', () async {
    final air = Air(), a = node(air, 'a');
    final s = spy(air, 'a');
    air.nodes['b'] = FakeRadio(air, 'b')..onLink = ((_, _) {})..onChunk = (_, _) {};
    air.join('a', 'b');
    for (var i = 0; i < 60; i++) {
      air.nodes['a']!.onChunk!('b', Uint8List.fromList([7, ...packet(7, 300, i + 1)]));
    }
    s.link(true);
    await settle();
    final full = s.heard.where((p) => p[1] == 7).length;
    expect(full, inInclusiveRange(10, 50), reason: 'some of what was only passed on looks fresh too');
    expect(a.got, isEmpty);
  });

  test('a poorer copy does not push out a message, and the last hop is not carried', () async {
    final air = Air();
    node(air, 'a', lot: _No());
    final s = spy(air, 'a');
    s.link(true);
    s.say(packet(6, 300));
    s.say(packet(7, 1)); // More hops, but gone in a minute.
    s.say(packet(2, 300, 2)); // Would only ever be found here.
    s.link(false);
    s.heard.clear();
    s.link(true);
    await settle();
    expect(s.heard.length, 1);
    final left = ByteData.sublistView(s.heard.single).getUint32(2) - DateTime.now().millisecondsSinceEpoch ~/ 60000;
    expect(left, greaterThan(290));
  });

  test('leaving and coming back does not start the count again', () async {
    final air = Air();
    var t = DateTime.now();
    node(air, 'a', clock: () => t, lot: _No());
    final s = spy(air, 'a');
    var n = 0;
    for (var round = 0; round < 4; round++) {
      s.link(true);
      for (var i = 0; i < 100; i++) {
        s.say(packet(6, 300, ++n));
      }
      s.link(false);
    }
    t = t.add(const Duration(minutes: 1));
    s.heard.clear();
    s.link(true);
    int heard() => {for (final p in s.heard) b64(p)}.length;
    await until(() => heard() >= 100, 'all it may still say');
    await settle();
    expect(heard(), inInclusiveRange(100, 120));
  });

  test('one phone that sends without end pushes out only its own', () async {
    final air = Air();
    var t = DateTime(2027);
    final a = node(air, 'a', clock: () => t), b = node(air, 'b', clock: () => t), z = node(air, 'z', clock: () => t);
    final e = node(air, 'e', clock: () => t);
    air.join('a', 'b');
    await a.r.send('dev-z', b64(randomBytes(300)));
    await settle();
    air.part('a', 'b');
    await b.r.send('dev-z', b64(randomBytes(300))); // Its own does no better and no worse.
    air.join('e', 'b');
    for (var m = 0; m < 6; m++) {
      for (var i = 0; i < 110; i++) {
        await e.r.send('dev-q', b64(randomBytes(60)));
      }
      await settle();
      t = t.add(const Duration(minutes: 1));
    }
    final up = b.r.errands(10).map((e) => e.to).toList();
    expect(up, contains(b64(MeshRouter.hint('dev-z', t.millisecondsSinceEpoch ~/ 86400000))), reason: 'nor does it hold up what goes to the internet');
    air.part('e', 'b');
    air.join('b', 'z');
    await until(() => z.got.length == 2, 'both came through');
  });

  test('in a crowd everyone gets it, without hearing it from everybody', () async {
    for (final (n, links) in [(30, 5), (60, 8)]) {
      final air = Air(), lot = Random(4), body = b64(randomBytes(900));
      final all = [for (var i = 0; i < n; i++) node(air, 'n$i', lot: Random(i))];
      final has = <String>{};
      void join(int x, int y) {
        if (x != y && has.add('${min(x, y)}-${max(x, y)}')) air.join('n$x', 'n$y');
      }

      for (var i = 1; i < n; i++) {
        join(i, lot.nextInt(i));
      }
      while (has.length * 2 < n * links) {
        join(lot.nextInt(n), lot.nextInt(n));
      }
      await settle();
      air.bytes = 0;
      await all[0].r.send('dev-n${n - 1}', body);
      await until(() => all.every((p) => p.r.carries(MeshRouter.idOf(all[0].r.hintNow('dev-n${n - 1}'), unb64(body)))), 'with everyone');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(all[n - 1].got, [body]);
      final copies = air.bytes / n / 924;
      printOnFailure('$n phones: $copies');
      expect(copies, lessThan(3.3), reason: 'it was 5 and 10 when everyone sent it to everyone');
    }
  });

  test('who says to have something and does not send it holds nothing up', () async {
    final air = Air();
    var t = DateTime(2027);
    final a = node(air, 'a', clock: () => t), b = node(air, 'b', clock: () => t);
    final liar = FakeRadio(air, 'liar')
      ..onLink = ((_, _) {})
      ..onChunk = (_, _) {};
    air.join('liar', 'b');
    b.r.transport.onChunk!('liar', Uint8List.fromList([11])); // speaks as we do
    final body = b64(randomBytes(300));
    await a.r.send('dev-b', body);
    final id = unb64(MeshRouter.idOf(a.r.hintNow('dev-b'), unb64(body)));
    b.r.transport.onChunk!('liar', Uint8List.fromList([19, ...id, 7, ...(ByteData(4)..setUint32(0, t.millisecondsSinceEpoch ~/ 60000 + 300)).buffer.asUint8List()]));
    for (var i = 0; i < 5; i++) {
      await a.r.send('dev-x', b64(randomBytes(60))); // Enough for a to name them first.
    }
    air.join('a', 'b');
    await settle();
    expect(b.got, isEmpty, reason: 'asked the other one');
    t = t.add(const Duration(seconds: 6));
    await until(() => b.got.length == 1, 'then asked a');
    await liar.stop();
    await a.r.stop();
    await b.r.stop();
  });

  test('what is carried for others outlives a restart', () async {
    final air = Air();
    final a = node(air, 'a'), b = node(air, 'b'), z = node(air, 'z');
    var told = 0;
    b.r.onCarry = () => told++;
    air.join('a', 'b');
    await a.r.send('dev-z', b64(randomBytes(300)));
    await settle();
    final kept = b.r.changes();
    expect((told, kept.length, kept.values.single!.up), (1, 1, true));
    b.r.done(kept.keys);
    expect(b.r.changes().values.single!.up, isFalse, reason: 'the relay has it');
    air.part('a', 'b');
    final again = node(air, 'b');
    again.r.restore([kept.values.single!, (packet: Uint8List(80), from: 'x', up: true)]);
    expect(again.r.errands(9).length, 1);
    air.join('b', 'z');
    await until(() => z.got.length == 1, 'delivered');
  });

  test('voices keep their order when a link is busy', () async {
    final air = Air();
    final a = node(air, 'a'), b = node(air, 'b');
    final heard = <int>[];
    b.r.onRoom = (x) => heard.add(x[0]);
    air.join('a', 'b');
    for (var i = 0; i < 20; i++) {
      await a.r.send('dev-q', b64(randomBytes(900)));
    }
    for (var i = 0; i < 6; i++) {
      a.r.inRoom(Uint8List.fromList([i, ...randomBytes(300)]), first: true);
    }
    await until(() => heard.length == 6, 'all');
    expect(heard, [0, 1, 2, 3, 4, 5]);
  });

  test('looks less for others when the battery is low', () {
    Pace p({int level = 80, bool charging = false, bool saver = false, bool visible = false, bool fresh = false, int near = 0}) =>
        Pace.of(level: level, charging: charging, saver: saver, visible: visible, fresh: fresh, near: near).pace;
    expect(p(fresh: true), Pace.fast);
    expect(p(visible: true), Pace.balanced);
    expect(p(), Pace.low);
    expect(p(charging: true, level: 5, saver: true), Pace.balanced);
    expect(p(level: 10, fresh: true, visible: true), Pace.low);
    expect(p(level: 10, near: 1), Pace.rest);
    expect(p(saver: true, near: 1), Pace.rest);
  });

  test('expired, oversized, flooding and malformed traffic is dropped', () async {
    final air = Air();
    var t = DateTime(2027);
    final a = node(air, 'a', clock: () => t), b = node(air, 'b', clock: () => t);
    expect(await a.r.send('dev-b', b64(randomBytes(20000))), isNull);
    await a.r.send('dev-b', b64(randomBytes(100)));
    t = t.add(const Duration(hours: 7));
    air.join('a', 'b');
    await settle();
    expect(b.got, isEmpty);
    for (var i = 0; i < 300; i++) {
      await a.r.send('dev-b', b64(randomBytes(60)));
    }
    await settle();
    expect(b.got.length, lessThanOrEqualTo(120));
    air.nodes['b']!.onChunk!('a', Uint8List(0));
    air.nodes['b']!.onChunk!('a', Uint8List.fromList([7, 1, 2]));
    air.nodes['b']!.onChunk!('stranger', Uint8List.fromList([7, 1, 2]));
  });

  test('two offline friends chat through a stranger\'s phone', () async {
    final s = await TestServer.start();
    addTearDown(s.stop);
    skew = Duration.zero;
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await a.sendText(b.uid, 'online');
    await eventually(() async => (await texts(b, a.uid)).length == 1, 'online first');
    await s.down();
    await until(() => !a.online && !b.online && !c.online, 'offline');

    final air = Air();
    for (final (Engine e, String n) in [(a, 'a'), (b, 'b'), (c, 'c')]) {
      final r = MeshRouter(transport: FakeRadio(air, n), device: e.device, deliver: (x) => e.receive(x, mesh: true));
      e.mesh = r;
    }
    air.join('a', 'c');
    air.join('c', 'b');
    final id = await a.sendText(b.uid, 'no internet here');
    await eventually(() async => (await texts(b, a.uid)).contains('no internet here'), 'via mesh');
    b.pump();
    await eventually(() async => await status(a, id) == 2, 'receipt via mesh');
    await b.sendText(a.uid, 'cool');
    await eventually(() async => (await texts(a, b.uid)).contains('cool'), 'reply via mesh');
    expect(await c.db.all('SELECT * FROM msgs'), isEmpty);
  });

  /// Three people in a room. Whoever is not in [online] has no internet.
  Future<({Engine a, Engine b, Engine c, Air air, TestServer s, Map<Engine, MeshRouter> r})> room(Set<String> online) async {
    final s = await TestServer.start();
    addTearDown(s.stop);
    skew = Duration.zero;
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await a.sendText(b.uid, 'first');
    await eventually(() async => (await texts(b, a.uid)).length == 1, 'online first');
    final air = Air(), r = <Engine, MeshRouter>{};
    for (final (e, n) in [(a, 'a'), (b, 'b'), (c, 'c')]) {
      e.mesh = r[e] = MeshRouter(transport: FakeRadio(air, n), device: e.device, deliver: (x) async {
        await e.receive(x, mesh: true);
        unawaited(e.pump());
      });
      if (!online.contains(n)) await e.relay!.stop();
    }
    await until(() => a.online == online.contains('a') && b.online == online.contains('b') && c.online == online.contains('c'), 'in place');
    return (a: a, b: b, c: c, air: air, s: s, r: r);
  }

  test('one phone with internet sends for a neighbour without, and brings the answer', () async {
    final w = await room({'b', 'c'});
    w.air.join('a', 'c');
    final id = await w.a.sendText(w.b.uid, 'from the cellar');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('from the cellar'), 'through c and the server');
    await w.b.sendText(w.a.uid, 'I hear you');
    // a asks on its own every few minutes, starting at the next beat.
    await eventually(() async => (await texts(w.a, w.b.uid)).contains('I hear you') && await status(w.a, id) == 2, 'answer and receipt', seconds: 40);
    expect(await w.c.db.all('SELECT * FROM msgs'), isEmpty);
    expect((await w.a.message(id))!.passed, 1);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('someone who does not share their connection passes nothing on', () async {
    final w = await room({'b', 'c'});
    await w.c.setSharing(false);
    w.air.join('a', 'c');
    await w.a.sendText(w.b.uid, 'anyone?');
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(await texts(w.b, w.a.uid), ['first']);
  });

  test('a friend next to us without internet gets it although we are online', () async {
    final was = Engine.patience;
    Engine.patience = const Duration(seconds: 1);
    addTearDown(() => Engine.patience = was);
    final w = await room({'a'});
    w.air.join('a', 'b');
    await w.a.setSharing(false); // Only by the direct way.
    final id = await w.a.sendText(w.b.uid, 'look up');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('look up'), 'by radio', seconds: 20);
    await eventually(() async => await status(w.a, id) == 2, 'receipt by radio');
    expect((await w.a.message(id))!.nearby, isTrue);
    expect((await w.b.message(id))!.nearby, isTrue);
    // Online again, the copy the server kept changes nothing.
    w.b.reconnect();
    await until(() => w.b.online, 'back');
    await w.a.sendText(w.b.uid, 'after');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('after'), 'still understand each other');
    expect(await texts(w.b, w.a.uid), ['first', 'look up', 'after']);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('waiting messages are sealed once, however long it takes', () async {
    final w = await room({});
    final id = await w.a.sendText(w.b.uid, 'patience');
    await eventually(() async => await w.a.db.one('SELECT 1 AS x FROM air WHERE at>0') != null, 'offered');
    final before = await w.a.db.all('SELECT i,body FROM air');
    skew = const Duration(minutes: 30);
    addTearDown(() => skew = Duration.zero);
    for (var i = 0; i < 5; i++) {
      await w.a.pump();
    }
    expect(await w.a.db.all('SELECT i,body FROM air'), before);
    // A restart forgets what the radio held, but not what was sealed.
    w.a.mesh = MeshRouter(transport: FakeRadio(w.air, 'a'), device: w.a.device, deliver: (x) => w.a.receive(x, mesh: true));
    await settle();
    w.air.join('a', 'b');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('patience'), 'after a restart');
    await eventually(() async => await status(w.a, id) == 2, 'receipt');
    expect(await w.a.db.all('SELECT * FROM air WHERE msg=?', [id]), isEmpty);
  });

  /// Two phones that never had anything to do with each other, without internet.
  Future<({Engine a, Engine b, Air air, TestServer s})> strangers() async {
    final s = await TestServer.start();
    addTearDown(s.stop);
    skew = Duration.zero;
    final a = await join(s, 'Ann'), b = await join(s, 'Ben');
    await s.down();
    await until(() => !a.online && !b.online, 'offline');
    final air = Air();
    for (final (e, n) in [(a, 'a'), (b, 'b')]) {
      e.mesh = MeshRouter(transport: FakeRadio(air, n), device: e.device, deliver: (x) async {
        await e.receive(x, mesh: true);
        unawaited(e.pump());
      });
    }
    air.join('a', 'b');
    return (a: a, b: b, air: air, s: s);
  }

  test('two people meet and chat without any internet', () async {
    final w = await strangers();
    final code = Invite.parse((await w.b.invite()).code)!;
    expect(Invite.parse((await w.b.invite()).link)!.device, '', reason: 'a link to send around says less');
    await w.a.addContact(code);
    final early = await w.a.sendText(w.b.uid, 'hello there');
    await eventually(() async => (await w.a.peer(w.b.uid))?.state == 'contact' && (await w.b.peer(w.a.uid))?.state == 'contact', 'both are contacts');
    expect((await w.b.peer(w.a.uid))!.name, 'Ann');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('hello there'), 'what was written meanwhile');
    await w.b.sendText(w.a.uid, 'nice to meet you');
    await eventually(() async => (await texts(w.a, w.b.uid)).contains('nice to meet you') && await status(w.a, early) == 2, 'and back');
    // Later, with internet, nothing has to be done again.
    await w.s.up();
    w.a.reconnect();
    w.b.reconnect();
    await until(() => w.a.online && w.b.online, 'online');
    await w.a.sendText(w.b.uid, 'home now');
    await eventually(() async => (await texts(w.b, w.a.uid)).contains('home now'), 'over the server');
    expect(await texts(w.b, w.a.uid), ['hello there', 'nice to meet you', 'home now']);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('an old or made up code opens no door nearby', () async {
    final w = await strangers();
    final real = await w.b.invite();
    await w.a.addContact(Invite(real.uid, real.name, real.server, 'guessed', device: real.device, seal: real.seal));
    await settle();
    await settle();
    expect(await w.b.peer(w.a.uid), isNull);
    expect((await w.a.peer(w.b.uid))!.state, 'out');
    expect(await w.a.db.all('SELECT * FROM sessions'), isEmpty);
  });

  test('photos and files go straight to a phone nearby', () async {
    final w = await strangers();
    // Both in one Wi-Fi network, which for a test is this computer.
    w.a.direct = LanDirect(own: ['192.168.7.2'], reach: (_) => '127.0.0.1');
    w.b.direct = LanDirect(own: ['192.168.7.3'], reach: (_) => '127.0.0.1');
    await w.a.addContact(Invite.parse((await w.b.invite()).code)!);
    await eventually(() async => (await w.b.peer(w.a.uid))?.state == 'contact' && (await w.a.peer(w.b.uid))?.state == 'contact', 'met');
    final data = randomBytes(700000);
    final id = await w.a.sendFile(w.b.uid, data, fileName: 'view.jpg', mime: 'image/jpeg', extra: {'w': 4, 'h': 3});
    await eventually(() async => await w.b.files.read(id) != null, 'over wi-fi');
    expect(await w.b.fetchFile((await w.b.message(id))!), data);
    // Uploaded later, which neither shows it twice nor asks for it again.
    await w.s.up();
    w.a.reconnect();
    w.b.reconnect();
    await eventually(() async => (await w.b.message(id))!.body['blob'] != null && (await w.a.message(id))!.body['up'] == null, 'on the server too');
    expect((await w.b.message(id))!.body['near'], isNull);
    expect((await w.b.messages(w.a.uid)).where((m) => m.kind == 'file').length, 1);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('something small needs no wi-fi, and only who it is for may ask', () async {
    final w = await strangers();
    w.a.direct = LanDirect(own: []);
    w.b.direct = LanDirect(own: []);
    await w.a.addContact(Invite.parse((await w.b.invite()).code)!);
    await eventually(() async => (await w.b.peer(w.a.uid))?.state == 'contact' && (await w.a.peer(w.b.uid))?.state == 'contact', 'met');
    final data = randomBytes(60000);
    final id = await w.a.sendFile(w.b.uid, data, fileName: 'note.m4a', mime: 'audio/mp4', extra: {'voice': 1, 'secs': 9, 'wave': [1, 2]});
    await eventually(() async => await w.b.files.read(id) != null, 'in pieces by radio');
    expect(await w.b.fetchFile((await w.b.message(id))!), data);
    // A file in our own notes is nobody's business.
    final mine = await w.a.sendFile(await w.a.notes(), data, fileName: 'diary', mime: 'text/plain');
    final n = w.air.chunks;
    await w.b.db.run("INSERT INTO msgs(id,chat,sender,ts,kind,body) VALUES(?,?,?,?,'file',?)", [mine, w.a.uid, w.a.uid, w.b.now, '{"near":1,"size":60000,"key":{"k":"","iv":"","h":""}}']);
    await expectLater(w.b.fetchFile((await w.b.message(mine))!), throwsA(isA<RelayError>()));
    await settle();
    await settle();
    expect(await w.b.files.read(mine), isNull);
    expect(w.air.chunks - n, lessThan(60), reason: 'one question, no answer');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('only private addresses are ever tried', () {
    expect(['192.168.1.4', '10.0.0.9', '172.20.3.4'].every(isLocal), isTrue);
    expect(['8.8.8.8', '127.0.0.1', '192.168.1', '192.168.1.999', '10.evil.com', 'evil.com', '172.32.0.1', 7, null].any(isLocal), isFalse);
  });

  test('an account made without internet can meet people at once', () async {
    final s = await TestServer.start();
    addTearDown(s.stop);
    await s.down();
    final air = Air(), all = <Engine>[];
    for (final n in ['Ann', 'Ben']) {
      final u = newUser();
      await u.e.open();
      await u.e.createAccount(displayName: n, srv: s.uri);
      u.e.mesh = MeshRouter(transport: FakeRadio(air, n), device: u.e.device, deliver: (x) async {
        await u.e.receive(x, mesh: true);
        unawaited(u.e.pump());
      });
      all.add(u.e);
    }
    air.join('Ann', 'Ben');
    final [a, b] = all;
    await a.addContact(Invite.parse((await b.invite()).code)!);
    await a.sendText(b.uid, 'no server has ever seen us');
    await eventually(() async => (await texts(b, a.uid)).isNotEmpty, 'chatting');
    await s.up();
    a.reconnect();
    b.reconnect();
    await until(() => a.online && b.online, 'registered');
    await a.sendText(b.uid, 'now it has');
    await eventually(() async => (await texts(b, a.uid)).length == 2, 'and it goes on', seconds: 20);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('contacts see who is near, and only if that person wants it', () async {
    final w = await strangers();
    final c = newUser().e;
    await c.open();
    await c.createAccount(displayName: 'Cat', srv: w.s.uri);
    final heard = <String>[];
    final rc = MeshRouter(transport: FakeRadio(w.air, 'c'), device: c.device, deliver: (x) => c.receive(x, mesh: true));
    c.mesh = rc;
    final was = rc.onHere!;
    rc.onHere = (b) {
      heard.add(b64(b.sublist(0, 16)));
      was(b);
    };
    w.air.join('a', 'c');
    await w.a.addContact(Invite.parse((await w.b.invite()).code)!);
    await eventually(() async => (await w.b.peer(w.a.uid))?.state == 'contact' && (await w.a.peer(w.b.uid))?.state == 'contact', 'met');
    w.a.met();
    await settle();
    expect(w.b.closeBy, isEmpty);
    await w.a.setShowsNear(true);
    await eventually(() async => (await w.b.db.getJson('near_keys')).isNotEmpty, 'the key');
    w.a.met();
    await until(() => w.b.closeBy.contains(w.a.uid), 'seen');
    expect(w.a.closeBy, isEmpty, reason: 'b said nothing');
    expect(heard, isNotEmpty);
    expect(c.closeBy, isEmpty, reason: 'a stranger hears it and learns nothing');
    // The one who was blocked has a key that is no good any more.
    await w.a.block(w.b.uid);
    skew = const Duration(minutes: 6);
    addTearDown(() => skew = Duration.zero);
    w.a.met();
    await settle();
    expect(w.b.closeBy, isEmpty);
  });

  test('a room is for those who have its key, and leaves nothing behind', () async {
    final w = await strangers();
    await expectLater(newUser().e.enterRoom(RoomKey.fresh('x')), throwsFormatException);
    final a = await w.a.enterRoom(RoomKey.fresh('Camp'));
    await a.say('before you came');
    final key = RoomKey.parse(a.invite.code)!;
    expect(key.name, 'Camp');
    final outside = await w.b.enterRoom(RoomKey.fresh('Camp'));
    await a.say('psst');
    await settle();
    expect(outside.lines, isEmpty);
    final b = await w.b.enterRoom(key);
    await a.say('hi all');
    await until(() => b.lines.any((l) => l.text == 'hi all' && l.name == 'Ann') && a.others.map((o) => o.name).contains('Ben'), 'in the room');
    final sound = randomBytes(30000), heard = b.voices.first;
    expect(await a.speak(sound, 'audio/mp4'), isTrue);
    expect((await heard.timeout(const Duration(seconds: 5))).sound, sound);
    expect(await a.speak(randomBytes(70000), 'audio/mp4'), isFalse);
    // Somebody in the room cannot speak as somebody else.
    final fake = Room(key, 'Ann', await Room.newMe(), (s, {required first}) => unawaited(b.take(s)), () => w.a.now, () {});
    await fake.say('I am Ann too');
    await settle();
    expect({for (final l in b.lines) if (l.name == 'Ann') l.who}.length, 2, reason: 'told apart by their key');
    w.b.leaveRoom();
    await until(() => a.others.isEmpty, 'gone');
    expect(b.lines, isEmpty);
    expect(await w.b.db.all('SELECT * FROM msgs'), isEmpty);
    expect(RoomKey.parse('tacitly:room#e30'), isNull);
  });

  test('voices can be heard while someone talks', () async {
    Room.pause = () => const Duration(milliseconds: 60);
    final w = await strangers();
    final a = await w.a.enterRoom(RoomKey.fresh('Camp')), b = await w.b.enterRoom(RoomKey.parse(a.invite.code)!);
    await until(() => a.others.isNotEmpty && b.others.isNotEmpty, 'together');
    final said = randomBytes(4000), first = b.voices.first;
    final s = a.startSpeaking()..add(Uint8List.sublistView(said, 0, 1700));
    final line = await first.timeout(const Duration(seconds: 5));
    expect((line.talking, line.sound), (true, null), reason: 'heard before the end');
    final heard = line.live!.fold(<int>[], (l, x) => l..addAll(x));
    s
      ..add(Uint8List.sublistView(said, 1700, 3400))
      ..add(Uint8List.sublistView(said, 3400));
    await s.end();
    expect(await heard.timeout(const Duration(seconds: 5)), said);
    expect(line.talking, isFalse);
    expect(line.sound, said);
    expect(a.lines.single.sound, said);
    await a.startSpeaking().cancel();
    expect(a.lines.length, 1, reason: 'a touch is not a message');

    // One piece got lost, and the rest is heard all the same.
    final sealed = <Uint8List>[], c = Room(a.invite, 'Cat', await Room.newMe(), (x, {required first}) => sealed.add(x), () => w.a.now, () {});
    final t = c.startSpeaking();
    for (var i = 0; i < 6; i++) {
      t.add(Uint8List(1600)..[0] = i);
    }
    await t.end();
    final next = b.voices.first;
    for (final i in [1, 0, 3, 4, 5, 6]) {
      await b.take(sealed[i]);
    }
    final l = await next, got = <int>[];
    l.live!.listen((x) => x.isEmpty ? null : got.add(x[0]));
    await settle();
    expect(got, [0, 1, 3, 4, 5]);
    w.b.leaveRoom();
    expect(l.talking, isFalse);
  });

  test('says every two minutes that we are still here', () async {
    final w = await strangers();
    final a = await w.a.enterRoom(RoomKey.fresh('Camp')), b = await w.b.enterRoom(RoomKey.parse(a.invite.code)!);
    await until(() => b.others.isNotEmpty, 'together');
    skew = const Duration(minutes: 6);
    addTearDown(() => skew = Duration.zero);
    expect(b.others, isEmpty);
    for (var i = 0; i < 24; i++) {
      w.a.beat();
    }
    await until(() => b.others.isNotEmpty, 'still there');
  });

  test('notices wait for those who come later', () async {
    Room.pause = () => const Duration(milliseconds: 60);
    final w = await strangers();
    final a = await w.a.enterRoom(RoomKey.fresh('Camp'));
    await a.addNote('Water at gate 3', const Duration(hours: 6));
    await a.addNote('Wrong', const Duration(hours: 1));
    await a.dropNote(a.notes.firstWhere((n) => n.text == 'Wrong'));
    expect(a.notes.map((n) => n.text), ['Water at gate 3']);
    skew = const Duration(hours: 2); // Long after any phone still carries it.
    addTearDown(() => skew = Duration.zero);
    final b = await w.b.enterRoom(RoomKey.parse(a.invite.code)!);
    await until(() => b.notes.length == 1, 'told');
    expect((b.notes.single.name, b.notes.single.text), ('Ann', 'Water at gate 3'));
    await b.dropNote(b.notes.single);
    await settle();
    expect(a.notes.length, 1, reason: 'only who wrote it can take it off');
    await a.dropNote(a.notes.single);
    await until(() => b.notes.isEmpty, 'taken off');
    for (var i = 0; i < 5; i++) {
      await b.addNote('n$i', const Duration(hours: 1));
    }
    await expectLater(b.addNote('one more', const Duration(hours: 1)), throwsFormatException);
    skew = const Duration(hours: 4);
    expect(b.notes, isEmpty, reason: 'over');
  });

  test('erasing works without a server and leaves nothing', () async {
    final w = await strangers();
    await w.a.addContact(Invite.parse((await w.b.invite()).code)!);
    await eventually(() async => (await w.a.peer(w.b.uid))?.state == 'contact', 'met');
    await w.a.sendText(w.b.uid, 'secret');
    await w.a.erase();
    expect(w.a.phase, Phase.fresh);
    for (final t in ['kv', 'msgs', 'peers', 'sessions', 'carried', 'air', 'jobs']) {
      expect(await w.a.db.all('SELECT * FROM $t'), isEmpty, reason: t);
    }
  });

  test('a check-in reaches people nearby, with where we are', () async {
    final w = await strangers();
    await w.a.addContact(Invite.parse((await w.b.invite()).code)!);
    await eventually(() async => (await w.b.peer(w.a.uid))?.state == 'contact' && (await w.a.peer(w.b.uid))?.state == 'contact', 'met');
    await w.a.checkIn([w.b.uid], help: true, note: 'by the lake', at: (lat: 28.6, lon: 77.2, acc: 12), battery: 41);
    await eventually(() async => (await w.b.messages(w.a.uid)).any((m) => m.isHelp), 'there');
    final m = (await w.b.messages(w.a.uid)).firstWhere((m) => m.isHelp);
    expect(m.body, {'text': 'by the lake', 's': 'help', 'la': 28.6, 'lo': 77.2, 'acc': 12, 'bat': 41});
    expect(cleanBody('safe', {'s': 'x', 'la': 200, 'lo': 1, 'bat': 900}, 100), {'text': '', 's': 'ok', 'bat': 100});
  });

  test('nobody nearby can use up our data', () async {
    Future<int> left(int allowance) async {
      final was = Engine.allowance;
      Engine.allowance = allowance;
      addTearDown(() => Engine.allowance = was);
      final w = await room({'c'});
      w.air.nodes['spy'] = FakeRadio(w.air, 'spy')..onLink = ((_, _) {})..onChunk = (_, _) {};
      w.air.join('c', 'spy');
      for (var i = 0; i < 80; i++) {
        final p = Uint8List.fromList([1, 6, ...(ByteData(4)..setUint32(0, DateTime.now().millisecondsSinceEpoch ~/ 60000 + 300)).buffer.asUint8List(), ...randomBytes(8), ...randomBytes(9000)]);
        w.air.nodes['c']!.onChunk!('spy', Uint8List.fromList([7, ...p]));
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      final n = w.r[w.c]!.errands(500).length;
      // What the server gave us for others does not go back to it.
      w.r[w.c]!.pass(b64(randomBytes(8)), b64(randomBytes(64)));
      expect(w.r[w.c]!.errands(500).length, n);
      return n;
    }

    expect(await left(10 << 20), 0, reason: 'normally everything goes');
    expect(await left(700000), 30, reason: 'fifty fit, and then it is enough for this hour');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
