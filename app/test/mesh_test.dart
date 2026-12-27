import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/mesh.dart';

import 'harness.dart';

/// Phones in a room: each can reach only the ones it is linked to.
class Air {
  final nodes = <String, FakeRadio>{};
  int chunks = 0;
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

({MeshRouter r, List<String> got}) node(Air air, String name, {DateTime Function()? clock, Random? lot}) {
  final got = <String>[];
  return (
    r: MeshRouter(transport: FakeRadio(air, name), device: 'dev-$name', deliver: (b) async => got.add(b), clock: clock, lot: lot),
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
    await settle();
    expect({for (final p in s.heard) b64(p)}.length, inInclusiveRange(100, 120));
  });

  test('expired, oversized, flooding and malformed traffic is dropped', () async {
    final air = Air();
    var t = DateTime(2027);
    final a = node(air, 'a', clock: () => t), b = node(air, 'b', clock: () => t);
    expect(await a.r.send('dev-b', b64(randomBytes(20000))), isFalse);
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
      e.meshSend = r.send;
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
}
