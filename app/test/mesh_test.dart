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

({MeshRouter r, List<String> got}) node(Air air, String name, {DateTime Function()? clock}) {
  final got = <String>[];
  return (
    r: MeshRouter(transport: FakeRadio(air, name), device: 'dev-$name', deliver: (b) async => got.add(b), clock: clock),
    got: got,
  );
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  setUpAll(initCrypto);

  test('crosses several hops, once, and stops at the hop limit', () async {
    final air = Air();
    final n = [for (var i = 0; i < 10; i++) node(air, 'n$i')];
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
