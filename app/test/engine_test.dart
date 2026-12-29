import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/mesh.dart';
import 'package:tacitly/core/models.dart';

import 'harness.dart';

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async {
    skew = Duration.zero;
    s = await TestServer.start();
  });
  tearDown(() => s.stop());

  test('invite, text, receipts, reply, edit, react, delete', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    expect((await b.peer(a.uid))!.name, 'Asha');

    final id = await a.sendText(b.uid, 'hello there');
    await eventually(() async => await status(a, id) == 2, 'delivered');
    expect(await texts(b, a.uid), ['hello there']);
    expect((await b.chats()).single.unread, 1);
    await b.markRead(a.uid);
    await eventually(() async => await status(a, id) == 3, 'read');

    final r = await b.sendText(a.uid, 'hi', reply: id);
    await eventually(() async => (await a.message(r))?.reply == id, 'reply');
    await a.edit(id, 'hello again');
    await eventually(() async => (await b.message(id))!.edited, 'edit');
    expect((await b.message(id))!.text, 'hello again');
    await b.react(id, '👍');
    await eventually(() async => (await a.message(id))!.reacts[b.uid] == '👍', 'reaction');
    await b.react(id, '👍');
    await eventually(() async => (await a.message(id))!.reacts.isEmpty, 'reaction removed');
    // Ben cannot edit or delete what Asha wrote.
    await b.deleteForEveryone(id);
    await a.deleteForEveryone(id);
    await eventually(() async => (await b.message(id))!.kind == 'deleted', 'deleted');
    expect(a.safetyCodeWith(b.uid), b.safetyCodeWith(a.uid));
  });

  test('messages wait for people who are offline, in order', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await b.relay!.stop();
    for (var i = 0; i < 30; i++) {
      await a.sendText(b.uid, '$i');
    }
    await eventually(() async => (await a.db.all('SELECT * FROM jobs')).isEmpty, 'queued on relay');
    b.relay!.start();
    await eventually(() async => (await texts(b, a.uid)).length == 30, 'all arrive');
    expect(await texts(b, a.uid), [for (var i = 0; i < 30; i++) '$i']);
  });

  test('messages written with the relay down are sent when it returns', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await s.down();
    await until(() => !a.online && !b.online, 'offline');
    final id = await a.sendText(b.uid, 'later');
    expect(await status(a, id), 0);
    await s.up();
    a.poke();
    b.poke();
    await eventually(() async => await status(a, id) == 2, 'delivered after outage', seconds: 20);
  });

  test('relay stores no plaintext, names or sender', () async {
    final a = await join(s, 'Zebediah'), b = await join(s, 'Quentin');
    await befriend(a, b);
    await b.relay!.stop();
    await a.sendText(b.uid, 'attack at dawn');
    final g = await a.createGroup('Knitting circle', [b.uid]);
    await a.sendText(g, 'purl');
    await eventually(() async => (await a.db.all('SELECT * FROM jobs')).isEmpty, 'sent');
    final d = await s.dump();
    for (final w in ['attack at dawn', 'Zebediah', 'Quentin', 'Knitting', g, g.substring(2)]) {
      expect(d.contains(w), isFalse, reason: w);
    }
    expect(d.contains(a.uid), isTrue, reason: 'sanity: the dump does include public keys');
  });

  test('strangers become requests, and blocking works', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    final old = await b.invite();
    await b.resetInvite();
    await a.addContact(old);
    await a.sendText(b.uid, 'psst');
    await eventually(() async => (await texts(b, a.uid)).isNotEmpty, 'request arrives');
    expect((await b.peers('in')).single.name, 'A');
    expect((await a.peer(b.uid))!.state, 'out');
    expect((await a.messages(b.uid)).first.status, lessThan(2), reason: 'no receipt before accepting');
    await b.accept(a.uid);
    await eventually(() async => (await a.peer(b.uid))!.state == 'contact', 'accepted');
    await b.block(a.uid);
    await a.sendText(b.uid, 'still there?');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(await texts(b, a.uid), ['psst']);
  });

  test('groups: messages, admin rules, removal, leaving', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('Trio', [b.uid, c.uid]);
    await eventually(() async => await b.group(g) != null && await c.group(g) != null, 'group arrives');
    // B and C never added each other, yet can talk here.
    final id = await b.sendText(g, 'hey all');
    await eventually(() async => (await texts(c, g)).contains('hey all') && (await texts(a, g)).contains('hey all'), 'fan-out');
    await eventually(() async => await status(b, id) == 2, 'delivered to all');

    expect(() => b.updateGroup(g, title: 'Mine now'), throwsFormatException);
    await a.updateGroup(g, title: 'Duo', remove: [c.uid]);
    await eventually(() async => (await b.group(g))!.members.length == 2 && !(await c.group(g))!.has(c.uid), 'removed');
    await b.sendText(g, 'without c');
    await eventually(() async => (await texts(a, g)).contains('without c'), 'after removal');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await texts(c, g), ['hey all']);
    // A removed member who keeps talking is ignored.
    await c.db.run('UPDATE chats SET state=? WHERE id=?', [jsonEncode((await b.group(g))!.toJson()), g]);
    await c.sendText(g, 'let me in');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(await texts(a, g), isNot(contains('let me in')));

    await a.leaveGroup(g);
    await eventually(() async => (await b.group(g))!.isAdmin(b.uid), 'admin passes on');
  });

  test('disappearing messages vanish on both sides after reading', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.setTimer(b.uid, 60);
    await eventually(() async => (await b.chat(a.uid))!.timer == 60, 'timer shared');
    final id = await a.sendText(b.uid, 'poof');
    await eventually(() async => await status(a, id) == 2, 'delivered');
    skew = const Duration(minutes: 2);
    await a.sweep();
    await b.sweep();
    expect(await a.message(id), isNull);
    expect(await b.message(id), isNotNull, reason: 'not read yet');
    await b.markRead(a.uid);
    skew = const Duration(minutes: 4);
    await b.sweep();
    expect(await b.message(id), isNull);
  });

  test('files travel encrypted and expire from the sender when deleted', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final data = Uint8List.fromList(utf8.encode('PLAINTEXT-MARKER' * 5000));
    final id = await a.sendFile(b.uid, data, fileName: 'notes.txt', mime: 'text/plain');
    await eventually(() async => await b.files.read(id) != null, 'downloaded');
    expect(await b.fetchFile((await b.message(id))!), data);
    expect((await s.dump()).contains('PLAINTEXT-MARKER'), isFalse);
    await a.deleteForEveryone(id);
    await eventually(() async => await b.files.read(id) == null, 'file removed');
  });

  test('garbage and replays change nothing', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    a.mesh = MeshRouter(transport: NoRadio(), device: a.device, deliver: (_) async {});
    await a.relay!.stop();
    await a.sendText(b.uid, 'by mesh');
    Future<List<String>> sent() async => [for (final r in await a.db.all('SELECT body FROM air WHERE at>0')) r['body'] as String];
    await eventually(() async => (await sent()).isNotEmpty, 'handed to mesh');
    final first = (await sent()).first;
    for (final x in [first, first, 'AAAA', '!!', b64(randomBytes(200))]) {
      await b.receive(x, mesh: true);
    }
    expect((await texts(b, a.uid)).where((t) => t == 'by mesh').length, 1);
    a.mesh = null;
    a.relay!.start();
    await eventually(() async => (await a.db.all('SELECT * FROM jobs')).isEmpty, 'also relayed');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect((await texts(b, a.uid)).where((t) => t == 'by mesh').length, 1);
  });

  test('two people adding each other at once end up connected', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    final ia = await a.invite(), ib = await b.invite();
    await Future.wait([a.addContact(ib), b.addContact(ia)]);
    await Future.wait([for (var i = 0; i < 5; i++) ...[a.sendText(b.uid, 'a$i'), b.sendText(a.uid, 'b$i')]]);
    await eventually(() async => (await texts(a, b.uid)).length == 10 && (await texts(b, a.uid)).length == 10, 'all ten');
  });

  test('invite links survive a round trip', () async {
    final Engine a = await join(s, 'Ünï');
    final i = Invite.parse((await a.invite()).link)!;
    expect((i.uid, i.name, i.server), (a.uid, 'Ünï', '${s.uri}'));
    expect(Invite.parse('https://example.com/'), isNull);
  });

  test('a server that takes its time holds nobody up', () async {
    final own = await TestServer.start();
    addTearDown(own.stop);
    final a = await join(own, 'Asha'), b = await join(own, 'Ben');
    await befriend(a, b);
    await b.sendText(a.uid, 'Before');
    await eventually(() async => (await texts(a, b.uid)).contains('Before'), 'arrives');
    own.freeze(true);
    addTearDown(() => own.freeze(false));
    await a.sendText(b.uid, 'One');
    await Future<void>.delayed(const Duration(milliseconds: 200)); // On its way now.
    final w = Stopwatch()..start();
    await a.sendText(b.uid, 'Two');
    await a.markRead(b.uid);
    // Called off while it is on its way, or while it waits.
    final gone = await a.sendText(b.uid, 'Three');
    await a.deleteForEveryone(gone);
    expect(w.elapsedMilliseconds, lessThan(1500));
    own.freeze(false);
    await eventually(() async => (await texts(b, a.uid)).contains('Two'), 'all', seconds: 30);
    await eventually(() async => await a.db.one('SELECT 1 AS x FROM jobs') == null, 'nothing left', seconds: 30);
    expect(await texts(b, a.uid), ['Before', 'One', 'Two']);
  });

  test('much that arrives at once is stored for good before the server forgets it', () async {
    final own = await TestServer.start(), file = File('${own.dir.path}/client.db');
    addTearDown(own.stop);
    final db = Db(NativeDatabase(file)), a = Engine(db: db, files: MemFiles(), phrase: phrase), b = await join(own, 'Ben');
    addTearDown(a.close);
    await a.open();
    await a.createAccount(displayName: 'Asha', srv: own.uri);
    await until(() => a.online && a.problem == null, 'online');
    await eventually(() async => await a.db.get('fallback_at') != null, 'keys');
    await befriend(a, b);
    await a.relay!.stop();
    for (var i = 0; i < 45; i++) {
      await b.sendText(a.uid, '$i');
    }
    await eventually(() async => await b.db.one('SELECT 1 AS x FROM jobs') == null, 'sent', seconds: 30);
    a.reconnect();
    await eventually(() async => (await texts(a, b.uid)).length == 45, 'all', seconds: 30);
    expect(await texts(a, b.uid), [for (var i = 0; i < 45; i++) '$i']);
    // And from then on every change is safe at once again.
    await eventually(() async => (await db.one('PRAGMA synchronous'))!.values.single == 2, 'safe');
    await a.sendText(b.uid, 'Back');
    await eventually(() async => (await texts(b, a.uid)).contains('Back'), 'answer');
    await eventually(() async => (await db.one('PRAGMA synchronous'))!.values.single == 2, 'safe');
  });
}
