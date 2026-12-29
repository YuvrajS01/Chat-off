import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/models.dart';
import 'package:tacitly/ui/onboarding.dart' show parseRelay;

import 'harness.dart';

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async => s = await TestServer.start());
  tearDown(() => s.stop());

  test('no number is made by a shift a browser cannot do', () {
    // JavaScript shifts 32 bits only: there, 1 << 50 is 0.
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in RegExp(r'(\d+) << (\d+)').allMatches(f.readAsStringSync())) {
        expect(int.parse(m[1]!).bitLength + int.parse(m[2]!), lessThanOrEqualTo(32), reason: '${f.path}: ${m[0]}');
      }
    }
  });

  test('a nickname is ours alone, and survives their own renaming', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Rahul'), c = await join(s, 'Chitra');
    await befriend(a, b);
    await befriend(a, c);
    await a.setNick(b.uid, 'Rahul from work');
    expect((await a.peer(b.uid))!.label, 'Rahul from work');
    expect((await a.chat(b.uid))!.title, 'Rahul from work');

    // Groups carry the name Rahul chose, never ours.
    final g = await a.createGroup('Lake', [b.uid, c.uid]);
    await eventually(() async => await c.group(g) != null && await b.group(g) != null, 'group');
    expect((await c.group(g))!.members.map((m) => m.name), containsAll(['Asha', 'Rahul', 'Chitra']));
    expect((await c.peer(b.uid))!.label, 'Rahul');

    await b.sendText(a.uid, 'hi');
    await eventually(() async => (await texts(a, b.uid)).isNotEmpty, 'message');
    await b.rename('Rahul K');
    await eventually(() async => (await a.peer(b.uid))!.name == 'Rahul K', 'rename');
    expect((await a.peer(b.uid))!.label, 'Rahul from work');
    expect((await infos(a, b.uid)).single.text, 'Rahul is now called Rahul K');

    await a.setNick(b.uid, '');
    expect((await a.peer(b.uid))!.label, 'Rahul K');
  });

  test('spots a second person with the same name', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Rahul'), c = await join(s, ' rahul. ');
    await befriend(a, b);
    expect(await a.namesake(b.uid, 'Rahul'), isNull);
    expect((await a.namesake(c.uid, 'rahul.'))!.uid, b.uid);
    expect(await a.namesake(c.uid, 'Rahila'), isNull);
    // Renaming one for ourselves does not hide that the names match.
    await a.setNick(b.uid, 'Work');
    expect((await a.namesake(c.uid, 'Rahul'))!.uid, b.uid);
    expect(Peer.sameName('', ''), isFalse);
  });

  test('search finds words and treats % and _ as ordinary text', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await a.sendText(b.uid, 'Leaving at Nine');
    final id = await a.sendText(b.uid, '100% sure_thing');
    expect((await a.search('nine')).single.text, 'Leaving at Nine');
    expect((await a.search('0% s')).single.id, id);
    expect((await a.search('e_t')).single.id, id);
    final odd = await a.sendText(b.uid, 'He said "no\\way"\nand left, naïve 😀');
    for (final q in ['"no', 'no\\w', '"\nand', 'NAÏVE'.toLowerCase(), '😀', 'left, na']) {
      expect([for (final m in await a.search(q)) m.id], [odd], reason: q);
    }
    await a.sendList(b.uid, 'Shopping', ['Oat milk']);
    expect((await a.search('oat')).single.kind, 'list');
    expect(await a.search('n_ne'), isEmpty);
    await a.block(b.uid);
    expect(await a.search('nine'), isEmpty);
  });

  test('the sign-up form can check a join code first', () async {
    final e = newUser().e, closed = await TestServer.start({'TACITLY_JOIN_CODE': 'friends'});
    expect(await e.checkJoin(s.uri, ''), isNull);
    expect(await e.checkJoin(closed.uri, ''), 'code');
    expect(await e.checkJoin(closed.uri, 'nope'), 'code');
    expect(await e.checkJoin(closed.uri, 'friends'), isNull);

    // Someone who got no further than the join code can still leave.
    await e.open();
    await e.createAccount(displayName: 'Stuck', srv: closed.uri);
    await until(() => e.problem == 'join_code', 'asked for a code');
    await e.deleteAccount();
    expect(e.phase, Phase.fresh);
    expect(await e.db.get('entropy'), isNull);

    await closed.stop();
    expect(await e.checkJoin(closed.uri, 'friends'), 'offline');
  });

  test('storage from the first release is upgraded in place', () async {
    final db = Db(NativeDatabase.memory(setup: (raw) => raw
      ..execute("""CREATE TABLE peers(uid TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,
        list TEXT NOT NULL DEFAULT '', ver INTEGER NOT NULL DEFAULT 0, verified INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID""")
      ..execute('''CREATE TABLE msgs(id TEXT PRIMARY KEY, chat TEXT NOT NULL, sender TEXT NOT NULL, ts INTEGER NOT NULL,
        kind TEXT NOT NULL, body TEXT NOT NULL, reply TEXT, status INTEGER NOT NULL DEFAULT 0,
        ttl INTEGER NOT NULL DEFAULT 0, expires INTEGER, edited INTEGER NOT NULL DEFAULT 0)''')
      ..execute('''CREATE TABLE chats(id TEXT PRIMARY KEY, kind TEXT NOT NULL, state TEXT NOT NULL DEFAULT '{}',
        timer INTEGER NOT NULL DEFAULT 0, last INTEGER NOT NULL DEFAULT 0, muted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID''')
      ..execute("INSERT INTO chats(id,kind) VALUES('abcdef','dm')")
      ..execute('CREATE TABLE seen(id TEXT PRIMARY KEY, ts INTEGER NOT NULL) WITHOUT ROWID')
      ..execute("INSERT INTO msgs(id,chat,sender,ts,kind,body,ttl,expires) VALUES('bad','abcdef','abcdef',1,'text','${'['*1500}${']'*1500}',9223372036854775807,9.2e21)")
      ..execute("INSERT INTO peers(uid,name,state) VALUES('abcdef','Ben','contact')")
      ..execute('PRAGMA user_version=1')));
    addTearDown(db.close);
    expect(Peer((await db.one('SELECT * FROM peers'))!).label, 'Ben');
    await db.run("UPDATE peers SET nick='B'");
    expect(Peer((await db.one('SELECT * FROM peers'))!).label, 'B');
    expect(await db.one("SELECT 1 FROM sqlite_master WHERE name='msgs_unread'"), isNotNull);
    expect(await db.one('SELECT pinned,archived,top,later FROM chats'), {'pinned': 0, 'archived': 0, 'top': null, 'later': 0});
    expect(await db.one('SELECT about,about_until,about_at FROM peers'), {'about': '', 'about_until': 0, 'about_at': 0});
    expect(await db.one("SELECT 1 FROM sqlite_master WHERE name='msgs_call'"), isNotNull);
    expect(await db.one("SELECT 1 FROM sqlite_master WHERE name='msgs_ring'"), isNotNull);
    expect(await db.all('SELECT * FROM votes'), isEmpty);
    expect(await db.all('SELECT * FROM items'), isEmpty);
    expect(await db.all('SELECT * FROM photos'), isEmpty);
    final bad = Msg((await db.one('SELECT * FROM msgs'))!);
    expect((bad.text, bad.ttl, bad.expires, bad.starred), ('', 0, null, false));
  });

  test('a name cannot hide anything, or be nothing at all', () {
    expect(cleanName('Mu\u200bm\u2060\ufeff'), 'Mum');
    for (final blank in ['\u200b', '\u200d\u200d', '\u3164', ' \ufe0f ']) {
      expect(cleanName(blank), '');
    }
    expect(cleanName('Asha 👩‍💻'), 'Asha 👩‍💻');
  });

  test('a server away from home needs encryption', () {
    for (final ok in ['chat.example.org', 'https://1.2.3.4', 'http://localhost:8480', 'http://10.0.2.2:8080', 'http://192.168.1.4', 'http://172.20.0.1']) {
      expect(parseRelay(ok), isNotNull, reason: ok);
    }
    for (final no in ['http://chat.example.org', 'http://172.40.0.1', 'http://10.evil.org', 'http://localhost.evil.org', 'ftp://localhost']) {
      expect(parseRelay(no), isNull, reason: no);
    }
  });

  test('taking the name of another member is noted in the group', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Cara');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('G', [b.uid, c.uid]);
    await c.rename('Cleo');
    await c.rename('ben');
    await eventually(() async => (await a.messages(g)).any((m) => m.text == 'Cleo is now called ben, like another member'), 'noted');
    expect((await a.messages(g)).where((m) => m.text.contains('Cleo')), hasLength(1));
  });
}
