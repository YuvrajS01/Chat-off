import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/engine.dart';

import 'harness.dart';

// Questions that are answered before the answers of others can be read.

void main() {
  late TestServer s;
  setUpAll(() async {
    await initCrypto();
    s = await TestServer.start();
  });
  tearDownAll(() => s.stop());
  setUp(() => skew = Duration.zero);

  Future<Map<String, String?>> given(Engine e, String id) async => (await e.message(id))?.given ?? const {};
  Future<List<Map<String, dynamic>>> kept(Engine e) => e.db.all('SELECT * FROM answers');
  Future<void> nap() => Future<void>.delayed(const Duration(milliseconds: 500));

  /// Sends whatever a changed app might.
  Future<void> forge(Engine from, String to, Map<String, Object?> m) async {
    await from.db.run('INSERT INTO jobs(uid,device,m,wake) VALUES(?,?,?,?)', [to, '', jsonEncode({'i': newId(), ...m}), '']);
    await from.pump();
  }

  test('nobody reads an answer before giving their own', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.askFirst(b.uid, 'Where shall we go?');
    await eventually(() async => (await b.message(id))?.kind == 'ask', 'asked');
    await a.answer(id, 'The sea');
    await eventually(() async => (await given(b, id)).containsKey(a.uid), 'told that there is one');
    await nap();
    expect(await given(b, id), {a.uid: null});
    expect(jsonEncode(await kept(b)), isNot(contains('sea')), reason: 'it was not even sent');

    final news = <String>[];
    b.incoming.listen((m) => news.add(m.id));
    await b.answer(id, 'The hills');
    await eventually(() async => (await given(b, id))[a.uid] == 'The sea' && (await given(a, id))[b.uid] == 'The hills', 'both can read');
    expect(news, [id]);

    // It was final.
    await a.answer(id, 'The hills too');
    await nap();
    expect((await given(b, id))[a.uid], 'The sea');
    // Taking the question back takes the answers with it, everywhere.
    await a.deleteForEveryone(id);
    await eventually(() async => (await kept(a)).isEmpty && (await kept(b)).isEmpty, 'gone');
  });

  test('an answer cannot be changed after reading ours, or borrowed', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.askFirst(b.uid, 'Well?');
    await eventually(() async => await b.message(id) != null, 'asked');
    await a.answer(id, 'Yes');
    await eventually(() async => (await given(b, id)).containsKey(a.uid), 'promised');
    // Repeating what we promised gets them our answer, and settles theirs on
    // something they do not know the words to.
    final ours = (await kept(b)).single['hash'];
    await forge(b, a.uid, {'t': 'ans', 'id': id, 'h': ours});
    await eventually(() async => (await given(a, id)).containsKey(b.uid), 'counted');
    final sent = (await a.db.one('SELECT salt FROM answers WHERE uid=?', [a.uid]))!['salt'];
    await forge(b, a.uid, {'t': 'open', 'id': id, 's': sent, 'text': 'Yes'});
    await forge(b, a.uid, {'t': 'ans', 'id': id, 'h': b64(sha256(utf8.encode('x')))});
    await forge(b, a.uid, {'t': 'open', 'id': id, 's': 'x', 'text': 'Changed my mind'});
    await forge(b, a.uid, {'t': 'open', 'id': id, 's': 5, 'text': ['x']});
    await nap();
    expect((await given(a, id))[b.uid], isNull);
    expect((await kept(a)).length, 2);
  });

  test('in a group each person opens it for themselves, and strangers cannot join in', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Cy'), d = await join(s, 'Dee');
    for (final x in [b, c, d]) {
      await befriend(a, x);
    }
    final g = await a.createGroup('Trip', [b.uid, c.uid]);
    await eventually(() async => await b.group(g) != null && await c.group(g) != null, 'group');
    final id = await a.askFirst(g, 'Best film?');
    await eventually(() async => await b.message(id) != null && await c.message(id) != null, 'asked');
    await a.answer(id, 'Heat');
    await b.answer(id, 'Up');
    await eventually(() async => (await given(a, id))[b.uid] == 'Up' && (await given(b, id))[a.uid] == 'Heat' && (await given(c, id)).length == 2, 'two know');
    await nap();
    expect((await given(c, id)).values, [null, null]);
    await forge(d, a.uid, {'t': 'ans', 'id': id, 'h': b64(sha256(utf8.encode('x')))});
    await nap();
    expect((await given(a, id)).keys, isNot(contains(d.uid)));
    expect(await kept(d), isEmpty);
    await c.answer(id, 'Alien');
    await eventually(() async => (await given(c, id)).values.every((v) => v != null) && (await given(a, id))[c.uid] == 'Alien' && (await given(b, id))[c.uid] == 'Alien', 'all know');
  });

  test('a promise that got here too early is made up for', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.askFirst(b.uid, 'Well?');
    await eventually(() async => await b.message(id) != null, 'asked');
    await a.answer(id, 'Yes');
    await eventually(() async => (await kept(b)).length == 1, 'promised');
    await b.db.run('DELETE FROM answers');
    await b.answer(id, 'No');
    await eventually(() async => (await given(b, id))[a.uid] == 'Yes' && (await given(a, id))[b.uid] == 'No', 'both can read');
  });
}
