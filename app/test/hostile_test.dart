import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sq;
import 'package:tacitly/core/calls.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/mesh.dart';
import 'package:tacitly/core/models.dart';

import 'harness.dart';

// What a modified app, a dishonest relay or a stranger could try.

/// Sends any content at all, as a modified app could.
Future<void> evil(Engine from, String to, Json m) async {
  await from.db.run('INSERT INTO jobs(uid,m) VALUES(?,?)', [to, jsonEncode({'i': newId(), ...m})]);
  unawaited(from.pump());
}

Json msg(String id, Map body, [Json more = const {}]) =>
    {'t': 'msg', 'id': id, 'ts': DateTime.now().millisecondsSinceEpoch, 'kind': 'text', 'body': body, ...more};

Future<void> nap([int ms = 600]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<Map> listOf(Engine asker, String uid) async => jsonDecode((await asker.relay!.request({'t': 'get_user', 'uid': uid}))['list'] as String) as Map;

class Radio extends MeshTransport {
  final sent = <Uint8List>[];
  @override
  int mtu(String l) => 20000;
  @override
  Future<void> send(String l, Uint8List c) async => sent.add(c);
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

class _NoCamera extends Calls {
  _NoCamera(super.engine);
  final opened = <bool>[];
  @override
  Future<bool> openMedia() async {
    opened.add(video);
    return false;
  }
}

/// In a call with [here], without any real connection.
class _InCall extends Calls {
  _InCall(super.engine, this.here);
  final Set<String> here;
  final lost = <String>{};
  @override
  bool isLost(String uid) => lost.contains(uid);
  @override
  bool isHere(String uid, String device) => here.contains(uid);
  @override
  bool joined(String uid) => here.contains(uid);
  @override
  Future<bool> openMedia() async => true;
}

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async => s = await TestServer.start());
  tearDown(() => s.stop());

  test('strange numbers, types and depths leave everything working', () async {
    final v = await join(s, 'V'), m = await join(s, 'M');
    await befriend(m, v);
    Object deep = 1;
    for (var i = 0; i < 1500; i++) {
      deep = [deep];
    }
    final key = {'k': deep, 'iv': 1, 'h': null};
    await evil(m, v.uid, msg(newId(), {'text': 'ttl'}, {'ttl': 9223372036854775807}));
    await evil(m, v.uid, msg(newId(), {'text': 'deep', 'x': deep}, {'reply': deep, 'ts': -5}));
    await evil(m, v.uid, msg(newId(), {'name': '../../x', 'mime': 5, 'size': 'big', 'w': 0, 'h': 0, 'voice': 1, 'secs': 'x', 'wave': ['a', 1e300], 'blob': 'a' * 32, 'key': key}, {'kind': 'file'}));
    await evil(m, v.uid, msg('${newId()}${'a' * 40000}', {'text': 'long id'}));
    await evil(m, v.uid, msg('x/${newId()}', {'text': 'path id'}));
    await evil(m, v.uid, {'t': 'group', 'g': {'id': 'g:${newId()}', 'name': 'G', 'ver': 1, 'members': [{'u': m.uid, 'a': 1}, {'u': v.uid}, {'u': 'abc'}]}});
    await evil(m, v.uid, msg(newId(), {'text': 'last'}));
    await eventually(() async => (await texts(v, m.uid)).contains('last'), 'arrives');
    await v.markRead(m.uid);
    expect((await texts(v, m.uid)).toSet(), {'ttl', 'deep', 'last'});
    final all = await v.messages(m.uid);
    expect(all.firstWhere((x) => x.text == 'ttl').ttl, 31536000);
    final f = all.firstWhere((x) => x.kind == 'file');
    expect((f.fileName, f.isImage, f.isVoice, f.body['secs'], f.body['w']), ('x', false, true, 0, 1));
    expect(await v.chats(), hasLength(1));
    expect(await v.search('deep'), hasLength(1));
    await v.exportBackup();
  });

  test('a relay cannot make us erase ourselves by calling us stale', () async {
    final h = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => h.close(force: true));
    final a = await join(s, 'A');
    final old = await a.relay!.request({'t': 'get_user', 'uid': a.uid});
    var asked = 0;
    h.listen((r) async {
      final ws = await WebSocketTransformer.upgrade(r);
      ws.add(jsonEncode({'t': 'challenge', 'nonce': 'x'}));
      ws.listen((d) {
        final f = jsonDecode(d as String) as Map;
        if (f['t'] == 'auth') ws.add(jsonEncode({'t': 'ready'}));
        if (f['t'] == 'put_list') ws.add(jsonEncode({'t': 'error', 'id': f['id'], 'err': 'stale'}));
        if (f['t'] == 'get_user') {
          asked++;
          ws.add(jsonEncode({...old, 'id': f['id']}));
        }
      });
    });
    a.server = Uri.parse('http://127.0.0.1:${h.port}');
    a.reconnect();
    await until(() => asked > 0 && a.problem == 'stale', 'refused');
    expect([a.phase, await a.db.get('entropy')], [Phase.ready, isNotNull]);
  });

  test('one person whose devices make no sense does not stop other messages', () async {
    final v = await join(s, 'V'), m = await join(s, 'M'), f = await join(s, 'F');
    await befriend(v, m);
    await befriend(v, f);
    final own = await listOf(v, m.uid), entry = (own['devices'] as List)[0] as Map;
    final key = await UserKey.fromEntropy(unb64((await m.db.get('entropy'))!));
    final lists = [
      {'v': 1, 'uid': m.uid, 'ver': 5, 'Devices': [entry]}, // the relay's reader ignores case
      {'v': 1, 'uid': m.uid, 'ver': 6, 'devices': [{...entry, 'c': 'AA'}]},
    ];
    for (final l in lists.map(jsonEncode)) {
      await m.relay!.request({'t': 'put_list', 'list': l, 'sig': key.sign('tacitly-list-v1|$l')});
      await m.db.run('UPDATE peers SET ver=ver+5 WHERE uid=?', [m.uid]);
      await evil(m, v.uid, {'t': 'profile', 'n': 'M'});
      await nap(300);
    }
    await v.db.run('DELETE FROM sessions WHERE device=?', [m.device]);
    // Forgotten by us and unusable at the relay: there is nobody to send to.
    await v.db.run("UPDATE peers SET list='',ver=0 WHERE uid=?", [m.uid]);
    final lost = await v.sendText(m.uid, 'to nobody');
    await v.sendText(f.uid, 'to a friend');
    await eventually(() async => (await texts(f, v.uid)).contains('to a friend'), 'friend');
    expect(await status(v, lost), 0, reason: 'not sent, and says so');
  });

  test('one full queue holds up only its owner', () async {
    final v = await join(s, 'V'), b = await join(s, 'B'), f = await join(s, 'F');
    await befriend(v, b);
    await befriend(v, f);
    await b.relay!.stop();
    await nap(200);
    final d = sq.sqlite3.open('${s.dir.path}/tacitly.db')..execute('PRAGMA busy_timeout=5000');
    d.execute("WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM c WHERE x<20000) INSERT INTO queue(device,body,created) SELECT ?, 'AAAA', unixepoch() FROM c", [b.device]);
    final id = await v.sendText(b.uid, 'to b');
    await v.sendText(f.uid, 'to a friend');
    await eventually(() async => (await texts(f, v.uid)).contains('to a friend'), 'friend');
    expect(await status(v, id), 0);
    d.execute('DELETE FROM queue');
    d.close();
    skew = const Duration(seconds: 60); // Past the first wait.
    addTearDown(() => skew = Duration.zero);
    unawaited(v.pump());
    b.reconnect();
    await eventually(() async => (await texts(b, v.uid)).contains('to b'), 'delivered later');
    await eventually(() async => await status(v, id) == 2, 'status');
  });

  test('joining a group does not open its past', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('G', [b.uid]);
    await a.sendText(g, 'before C');
    await a.updateGroup(g, add: [c.uid]);
    await eventually(() async => await c.group(g) != null, 'joined');
    await a.sendText(g, 'after C');
    await evil(c, a.uid, {'t': 'resync'});
    await nap(900);
    expect(await texts(c, g), ['after C']);
  });

  test('a device removed while offline is removed for real later', () async {
    final a = await join(s, 'A');
    final w = newUser();
    await w.e.open();
    final code = await w.e.startLinking(s.uri);
    await until(() => w.e.online, 'w online');
    await nap(200);
    await a.linkDevice(code);
    await until(() => w.e.phase == Phase.ready && w.e.online, 'linked');
    await s.down();
    await until(() => !a.online, 'offline');
    expect(await a.revokeDevice(w.e.device), isFalse);
    await s.up();
    a.poke();
    await until(() => a.online, 'online');
    await eventually(() async => ((await listOf(a, a.uid))['devices'] as List).length == 1, 'relay told');
    w.e.poke();
    await until(() => w.e.phase == Phase.signedOut, 'signed out');
  });

  test('words cannot be passed off as a reaction', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final id = await a.sendText(b.uid, 'hello');
    await eventually(() async => await status(a, id) == 2, 'delivered');
    // What a changed app could send.
    await b.react(id, 'I am admin');
    await b.sendText(a.uid, 'after');
    await eventually(() async => (await texts(a, b.uid)).contains('after'), 'the next message');
    expect((await a.message(id))!.reacts, isEmpty);
    await b.react(id, '👩‍👩‍👧');
    await eventually(() async => (await a.message(id))!.reacts[b.uid] == '👩‍👩‍👧', 'a real one');
  });

  test('nobody rings as someone else', () async {
    final v = await join(s, 'V'), m = await join(s, 'M'), mum = await join(s, 'Mum');
    await befriend(v, m);
    await befriend(v, mum);
    final got = <CallSignal>[];
    v.calls.listen(got.add);
    final c = Calls(v);
    addTearDown(c.dispose);
    Json ring(Json more) => {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'a': 'ring', 'c': newId(), 'v': 0, ...more};
    await evil(m, v.uid, ring({'g': mum.uid, 'people': [m.uid]}));
    await evil(m, v.uid, ring({'g': mum.uid, 'ts': 1000}));
    await nap();
    expect([got, c.phase, await v.messages(mum.uid)], [isEmpty, CallPhase.idle, isEmpty]);
    // Naming others in a call between two adds nobody, and a wrong clock still rings.
    await evil(m, v.uid, ring({'people': [m.uid, mum.uid], 'ts': 1000}));
    await until(() => c.phase == CallPhase.ringing, 'rings');
    expect([c.caller, c.chat, got.single.data['people']], [m.uid, m.uid, [m.uid]]);
  });

  test('only someone in the call can bring others into it', () async {
    final v = await join(s, 'V'), m = await join(s, 'M'), n = await join(s, 'N'), o = await join(s, 'O');
    await befriend(v, m);
    await befriend(m, n);
    final here = <String>{}, c = _InCall(v, here), got = <CallSignal>[], back = <CallSignal>[];
    addTearDown(c.dispose);
    v.calls.listen(got.add);
    m.calls.listen((x) => x.data['a'] == 'rung' ? null : back.add(x));
    final id = newId();
    Json call(String a, Json more) => {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'c': id, 'a': a, ...more};
    await evil(m, v.uid, call('ring', {'v': 1}));
    await until(() => c.phase == CallPhase.ringing, 'rings');
    c.phase = CallPhase.active;

    // Not connected to us, so not in the call.
    await evil(m, v.uid, call('add', {'u': n.uid, 'n': 'N'}));
    await nap();
    expect([back, c.people, v.callGuests], [isEmpty, [m.uid], isEmpty]);
    // Nobody we do not know can reach the call by themselves.
    await evil(n, v.uid, call('accept', {'x': 1}));
    await evil(n, v.uid, call('add', {'u': o.uid, 'n': 'O'}));
    await nap();
    expect(got.where((s) => s.uid == n.uid), isEmpty);

    here.add(m.uid);
    // Not a person, ourselves, and a name made to mislead.
    await evil(m, v.uid, call('add', {'u': 'x', 'n': 'N'}));
    await evil(m, v.uid, call('add', {'u': v.uid, 'n': 'N'}));
    await until(() => back.length == 1, 'refused');
    expect([back.last.data['ok'], c.people], [0, [m.uid]]);
    await evil(m, v.uid, call('add', {'u': n.uid, 'n': '\u202e\u200bN'}));
    await until(() => back.length == 2, 'agreed');
    expect([back.last.data['ok'], c.people, c.guests[n.uid]!.name, c.guests[n.uid]!.by], [1, [m.uid, n.uid], 'N', m.uid]);
    // One at a time, or the two would not know of each other.
    await evil(m, v.uid, call('add', {'u': o.uid, 'n': 'O'}));
    await until(() => back.length == 3, 'one at a time');
    expect([back.last.data['ok'], c.people.length], [0, 2]);

    // The guest may now send what a call needs, and only that.
    await evil(n, v.uid, call('restart', {}));
    await until(() => got.any((s) => s.uid == n.uid), 'let through');
    await evil(n, v.uid, {'t': 'pin', 'id': newId()});
    await evil(n, v.uid, call('ring', {'c': newId(), 'v': 1}));
    await nap();
    expect([(await v.peer(n.uid))?.isContact ?? false, await v.chat(n.uid), got.where((s) => s.uid == n.uid && s.data['a'] == 'ring')], [false, null, isEmpty]);
    // Another in the call cannot take back what is not theirs, but whoever brought them can.
    await evil(n, v.uid, call('unadd', {'u': n.uid}));
    await nap();
    expect(c.people, contains(n.uid));
    await evil(m, v.uid, call('unadd', {'u': n.uid}));
    await until(() => c.people.length == 1, 'taken back');
    expect(v.callGuests, isEmpty);
  });

  test('an older version is noticed when someone is brought in', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), n = await join(s, 'N');
    await befriend(a, b);
    await befriend(a, n);
    final c = _InCall(a, {b.uid}), atN = <CallSignal>[], atB = <CallSignal>[];
    addTearDown(c.dispose);
    n.calls.listen(atN.add);
    b.calls.listen(atB.add);
    await c.start(b.uid, withVideo: false);
    await until(() => atB.isNotEmpty, 'rings');
    final id = atB.first.data['c'];
    Json call(String x, [Json more = const {}]) => {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'c': id, 'a': x, ...more};
    c
      ..phase = CallPhase.active
      ..startedAt = DateTime.now();
    // Whoever is in the call says nothing, as 0.5.0 would.
    await c.add(n.uid);
    expect(c.error, contains('B may need to update'));
    expect([c.people, a.callGuests, atN], [[b.uid], isEmpty, isEmpty], reason: 'nobody was rung');
    // They agree, but the new person's version does not know how to join.
    c.error = null;
    final adding = c.add(n.uid);
    await until(() => atB.where((s) => s.data['a'] == 'add').length == 2, 'asked');
    expect(atN, isEmpty, reason: 'not before everyone agreed');
    await evil(b, a.uid, call('added', {'u': n.uid, 'ok': 1}));
    await adding;
    await until(() => atN.isNotEmpty, 'rings');
    expect([atN.single.data['with'], atN.single.data['g']], [[{'u': b.uid, 'n': 'B'}], null]);
    await evil(n, a.uid, call('accept'));
    await until(() => c.error != null, 'noticed');
    expect(c.error, 'N has to update Tacitly to join this call.');
    await until(() => atN.any((s) => s.data['a'] == 'end') && atB.any((s) => s.data['a'] == 'unadd' && s.data['u'] == n.uid), 'everyone knows');
    expect([c.people, c.phase], [[b.uid], CallPhase.active], reason: 'the call goes on');
  });

  test('a call ends at once when the connection is dead', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), n = await join(s, 'N');
    await befriend(a, b);
    final c = _InCall(a, {b.uid, n.uid});
    addTearDown(c.dispose);
    await c.start(b.uid, withVideo: false);
    c.phase = CallPhase.active;
    s.freeze(true);
    addTearDown(() => s.freeze(false));
    // Something on its way holds up everything behind it.
    unawaited(a.sendText(b.uid, 'hi'));
    await nap(200);
    unawaited(c.hangUp());
    await nap(100);
    expect(c.phase, CallPhase.idle);
    s.freeze(false);
  });

  test('someone who lost their connection can be brought back', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), n = await join(s, 'N');
    await befriend(a, b);
    await befriend(a, n);
    final c = _InCall(a, {b.uid}), atB = <CallSignal>[], atA = <CallSignal>[];
    addTearDown(c.dispose);
    b.calls.listen(atB.add);
    a.calls.listen(atA.add);
    await c.start(b.uid, withVideo: false);
    await until(() => atB.isNotEmpty, 'rings');
    final id = atB.first.data['c'];
    c
      ..phase = CallPhase.active
      ..startedAt = DateTime.now();
    Future<List<String>> missing() async => [for (final p in (await c.candidates()).missing) p.uid];
    expect(await missing(), isEmpty);
    await c.add(b.uid);
    expect(atB, hasLength(1), reason: 'nobody is rung who is here');
    c.lost.add(b.uid);
    expect(await missing(), [b.uid], reason: 'offered at once');
    await c.add(b.uid);
    await until(() => atB.length == 2, 'rings again');
    expect([atB.last.data['a'], atB.last.data['c'], c.people], ['ring', id, [b.uid]]);

    // The same as seen by a third person, when someone else brings them back.
    final o = _InCall(n, {a.uid, b.uid});
    addTearDown(o.dispose);
    Json call(String x, [Json more = const {}]) => {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'c': id, 'a': x, ...more};
    Iterable<int> said() => [for (final s in atA) if (s.data['a'] == 'added') s.data['ok'] as int];
    await evil(a, n.uid, call('ring', {'v': 0, 'with': [{'u': b.uid, 'n': 'B'}]}));
    await until(() => o.phase == CallPhase.ringing, 'the third is there');
    o
      ..phase = CallPhase.active
      ..startedAt = DateTime.now();
    await evil(a, n.uid, call('add', {'u': b.uid, 'n': 'B'}));
    await until(() => said().length == 1, 'answered');
    expect([said(), o.guests[b.uid]!.first], [[1], true], reason: 'they still hear them, so nothing changes');
    o.lost.add(b.uid);
    await evil(a, n.uid, call('add', {'u': b.uid, 'n': 'B'}));
    await until(() => said().length == 2, 'answered again');
    expect([said(), o.guests[b.uid]!.first], [[1, 1], false], reason: 'expected anew');
    // What they sent before they came back must not throw them out.
    await evil(b, n.uid, call('end'));
    await nap();
    expect(o.people, unorderedEquals([a.uid, b.uid]));
  });

  test('a ring says who is there, and a stranger cannot use that', () async {
    final v = await join(s, 'V'), m = await join(s, 'M'), n = await join(s, 'N'), x = await join(s, 'X');
    await befriend(v, m);
    final c = _InCall(v, {}), got = <CallSignal>[];
    addTearDown(c.dispose);
    v.calls.listen(got.add);
    Json ring(List people) => {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'c': newId(), 'a': 'ring', 'v': 0, 'with': people};
    await evil(x, v.uid, ring([{'u': n.uid, 'n': 'N'}]));
    await nap();
    expect([got, c.phase, v.callGuests], [isEmpty, CallPhase.idle, isEmpty]);
    // Junk, ourselves, the caller, twice the same and too many.
    await evil(m, v.uid, ring([5, {'u': 'x'}, {'u': v.uid, 'n': 'V'}, {'u': m.uid, 'n': 'M'}, {'u': n.uid, 'n': 7}, {'u': n.uid, 'n': 'N'}, {'u': x.uid, 'n': 'X'}, {'u': (await join(s, 'Z')).uid, 'n': 'Z'}]));
    await until(() => c.phase == CallPhase.ringing, 'rings');
    expect([c.people, c.guests.keys.toList(), c.guests[n.uid]!.name], [[m.uid, n.uid, x.uid], [n.uid, x.uid], 'N']);
    // It ends, and with it what they were allowed.
    await c.decline();
    expect([c.guests, v.callGuests], [isEmpty, isEmpty]);
  });

  test('messages stay at the relay while our storage is failing', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    for (final t in ['msgs', 'kv']) {
      await b.db.run("CREATE TRIGGER t$t BEFORE INSERT ON $t BEGIN SELECT RAISE(ABORT,'disk full'); END");
    }
    final id = await a.sendText(b.uid, 'kept');
    await until(() => b.problem == 'storage', 'noticed');
    for (final t in ['msgs', 'kv']) {
      await b.db.run('DROP TRIGGER t$t');
    }
    b.reconnect();
    await eventually(() async => (await texts(b, a.uid)).contains('kept'), 'arrives after all');
    await eventually(() async => await status(a, id) == 2, 'delivered');
  });

  test('a message the database chokes on does not block the next', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await b.db.run("CREATE TRIGGER t BEFORE INSERT ON msgs WHEN NEW.body LIKE '%bad%' BEGIN SELECT RAISE(ABORT,'no'); END");
    await a.sendText(b.uid, 'bad');
    await a.sendText(b.uid, 'good');
    await eventually(() async => (await texts(b, a.uid)).contains('good'), 'next');
  });

  test('an id used twice hides nobody', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), m = await join(s, 'M');
    await befriend(a, b);
    await befriend(a, m);
    await befriend(m, b);
    final g = await a.createGroup('G', [b.uid, m.uid]);
    await eventually(() async => await b.group(g) != null, 'group');
    final id = newId();
    await evil(m, b.uid, msg(id, {'text': 'first'}));
    await eventually(() async => (await texts(b, m.uid)).isNotEmpty, 'first');
    await evil(a, b.uid, msg(id, {'text': 'real'}, {'g': g}));
    await eventually(() async => (await texts(b, g)).contains('real'), 'both kept');
    // And its author can still take it back.
    await evil(a, b.uid, {'t': 'del', 'id': id});
    await eventually(() async => (await texts(b, g)).isEmpty, 'deleted');
    expect(await texts(b, m.uid), ['first']);
  });

  test('strangers learn nothing from garbage and cannot make us download', () async {
    final v = await join(s, 'V'), m = await join(s, 'M');
    await v.resetInvite();
    final me = ((await listOf(m, m.uid))['devices'] as List)[0] as Map, it = ((await listOf(m, v.uid))['devices'] as List)[0] as Map;
    final junk = b64(await Seal.seal(it['s'] as String, utf8.encode(jsonEncode({'u': m.uid, 'd': me['id'], 'c': me['c'], 'y': 1, 'b': 'AAAA'}))));
    await m.relay!.request({'t': 'send', 'to': [{'d': v.device, 'b': junk}]});
    final e = FileCipher.encrypt(Uint8List(2 << 20));
    final blob = await m.relay!.upload(e.data), id = newId();
    await evil(m, v.uid, msg(id, {'name': 'x', 'mime': 'image/png', 'size': 1, 'key': e.key, 'blob': blob}, {'kind': 'file'}));
    await eventually(() async => (await v.messages(m.uid)).isNotEmpty, 'request');
    await nap();
    expect((await v.peer(m.uid))!.state, 'in');
    expect(await v.files.read(id), isNull);
    expect(await v.db.one("SELECT 1 AS x FROM jobs WHERE uid=?", [m.uid]), isNull);
    expect(await m.db.one("SELECT 1 AS x FROM seen WHERE id LIKE '${v.device}%'"), isNull, reason: 'no answer at all');
    // Asked for by hand, it stops at the size it claimed to have.
    await expectLater(v.fetchFile((await v.message(id))!), throwsA(anything));
  });

  test('a message for one person cannot be passed on as if meant for another', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), m = await join(s, 'M');
    await befriend(a, b);
    await befriend(a, m);
    // M signs a list that contains B's device.
    final l = jsonEncode({'v': 1, 'uid': m.uid, 'ver': 9, 'devices': (await listOf(a, b.uid))['devices']});
    final sig = (await UserKey.fromEntropy(unb64((await m.db.get('entropy'))!))).sign('tacitly-list-v1|$l');
    await a.db.run('UPDATE peers SET list=?,ver=9 WHERE uid=?', [jsonEncode({'l': l, 's': sig}), m.uid]);
    await a.sendText(m.uid, 'meant for M');
    await a.sendText(b.uid, 'meant for B');
    await eventually(() async => (await texts(b, a.uid)).isNotEmpty, 'second');
    expect(await texts(b, a.uid), ['meant for B']);
  });

  test('coming back after the relay forgot us still reaches contacts', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final entropy = unb64((await a.db.get('entropy'))!), backup = await a.exportBackup();
    await b.db.run('UPDATE peers SET ver=5 WHERE uid=?', [a.uid]);
    await a.relay!.stop();
    final d = sq.sqlite3.open('${s.dir.path}/tacitly.db')..execute('PRAGMA busy_timeout=5000');
    for (final t in ['users', 'devices']) {
      d.execute('DELETE FROM $t WHERE uid=?', [a.uid]);
    }
    d.close();
    final n = newUser();
    await n.e.open();
    await n.e.createAccount(displayName: 'A', srv: s.uri, entropy: entropy, backup: backup);
    await until(() => n.e.online, 'online');
    await n.e.sendText(b.uid, 'I am back');
    await eventually(() async => (await texts(b, a.uid)).contains('I am back'), 'arrives');
  });

  test('a new invite link replaces the one on linked devices too', () async {
    final a = await join(s, 'A');
    final w = newUser();
    await w.e.open();
    final code = await w.e.startLinking(s.uri);
    await until(() => w.e.online, 'online');
    await nap(200);
    await a.linkDevice(code);
    await until(() => w.e.phase == Phase.ready && w.e.online, 'linked');
    await a.resetInvite();
    await eventually(() async => (await w.e.invite()).token == (await a.invite()).token, 'same link');
  });

  test('unblocking a stranger does not make them a contact', () async {
    final v = await join(s, 'V'), m = await join(s, 'M');
    await v.resetInvite();
    await evil(m, v.uid, msg(newId(), {'text': 'hi'}));
    await eventually(() async => (await v.peer(m.uid))?.state == 'in', 'request');
    await v.block(m.uid);
    await v.block(m.uid, on: false);
    expect((await v.peer(m.uid))!.state, 'in');
  });

  test('nearby phones cannot tell whose packet it is, or push one out', () async {
    Uint8List packet(int hops, String to, Uint8List body) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final h = ByteData(6)
        ..setUint8(0, 1)
        ..setUint8(1, hops)
        ..setUint32(2, now ~/ 60000 + 300);
      return Uint8List.fromList([7, ...h.buffer.asUint8List(), ...MeshRouter.hint(to, now ~/ 86400000), ...body]);
    }

    final listed = <int>[];
    for (final to in ['ME', 'OTHER']) {
      final t = Radio(), got = <String>[];
      final r = MeshRouter(transport: t, device: 'ME', deliver: (b) async => got.add(b));
      t.onLink!('p', true);
      t.onChunk!('p', packet(7, to, randomBytes(100)));
      t.onLink!('p', false);
      await nap(20);
      expect(got.length, to == 'ME' ? 1 : 0);
      t.sent.clear();
      t.onLink!('p', true);
      await nap(20);
      listed.add(t.sent.first.length);

      t.onLink!('q', true);
      final body = randomBytes(100);
      t.onChunk!('p', packet(1, to, body));
      await nap(20);
      t.sent.clear();
      for (var i = 0; i < 3; i++) {
        t.onChunk!('p', packet(7, to, body));
      }
      await nap(20);
      expect(t.sent, hasLength(1), reason: 'the real packet goes on, once');
      expect(got.length, to == 'ME' ? 2 : 0, reason: 'delivered once');
      await r.stop();
    }
    expect(listed[0], listed[1]);
  });

  test('nobody can turn our camera on by calling back', () async {
    final x = await join(s, 'X'), y = await join(s, 'Y');
    await befriend(x, y);
    // When both call at once, the one with the later name picks up by itself.
    final (v, m) = x.uid.compareTo(y.uid) > 0 ? (x, y) : (y, x);
    final c = _NoCamera(v);
    addTearDown(c.dispose);
    c
      ..phase = CallPhase.calling
      ..chat = m.uid;
    await evil(m, v.uid, {'t': 'call', 'ts': DateTime.now().millisecondsSinceEpoch, 'a': 'ring', 'c': newId(), 'v': 1, 'people': [m.uid]});
    await until(() => c.opened.isNotEmpty, 'picked up');
    expect(c.opened, [false], reason: 'sound only');
  });

  test('someone taken out of a group cannot rewrite what they said there', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final g = await a.createGroup('G', [b.uid]);
    await eventually(() async => await b.group(g) != null, 'joined');
    await b.sendText(g, 'hello');
    await eventually(() async => (await texts(a, g)).contains('hello'), 'arrives');
    final id = (await a.messages(g)).firstWhere((m) => m.text == 'hello').id;
    await evil(b, a.uid, {'t': 'edit', 'id': id, 'text': 'hello again'});
    await eventually(() async => (await a.message(id))!.text == 'hello again', 'members may');
    await a.updateGroup(g, remove: [b.uid]);
    await evil(b, a.uid, {'t': 'edit', 'id': id, 'text': 'buy this'});
    await nap();
    expect((await a.message(id))!.text, 'hello again');
    await evil(b, a.uid, {'t': 'del', 'id': id});
    await eventually(() async => (await a.message(id))!.kind == 'deleted', 'but may take it back');
  });

  test('asking for everything again and again is answered once', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await evil(b, a.uid, {'t': 'resync'});
    await eventually(() async => await a.db.get('rsin:${b.device}') != null, 'first');
    // As if it never arrived.
    await a.sendText(b.uid, 'one');
    await eventually(() async => (await texts(b, a.uid)).contains('one'), 'arrives');
    await a.db.run('DELETE FROM receipts');
    await b.db.run('DELETE FROM msgs');
    for (var i = 0; i < 5; i++) {
      await evil(b, a.uid, {'t': 'resync'});
    }
    await nap(900);
    expect(await texts(b, a.uid), isEmpty);
  });

  test('a stranger cannot open a chat without asking', () async {
    final v = await join(s, 'V'), m = await join(s, 'M');
    await evil(m, v.uid, {'t': 'profile', 'n': 'Mum'});
    await evil(m, v.uid, {'t': 'timer', 's': 60});
    await evil(m, v.uid, {'t': 'pin', 'id': ''});
    await nap();
    expect(await v.chats(), isEmpty);
  });

  test('one person can only make us download so much by ourselves', () async {
    final v = await join(s, 'V'), m = await join(s, 'M');
    await befriend(v, m);
    final e = FileCipher.encrypt(Uint8List(1000));
    final blob = await m.relay!.upload(e.data), ids = [for (var i = 0; i < 24; i++) newId()];
    for (final id in ids) {
      await evil(m, v.uid, msg(id, {'name': 'x', 'mime': 'image/png', 'size': 10 << 20, 'key': e.key, 'blob': blob}, {'kind': 'file'}));
    }
    await eventually(() async => await v.message(ids.last) != null && await v.files.read(ids[19]) != null, 'the first ones');
    await nap();
    expect((v.files as MemFiles).m.length, 20);
    expect(await v.fetchFile((await v.message(ids.last))!), hasLength(1000), reason: 'when looked at');
  });
}
