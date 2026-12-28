import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/models.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/marks.dart';

import 'harness.dart';

// Photos that open once, time capsules, quiet messages and clean links.

final picture = Uint8List.fromList(List.generate(5000, (i) => i * 7 % 251));

void main() {
  late TestServer s;
  setUpAll(() async {
    await initCrypto();
    s = await TestServer.start();
  });
  tearDownAll(() => s.stop());
  setUp(() => skew = Duration.zero);

  Future<String> body(Engine e, String id) async => (await e.db.one('SELECT body FROM msgs WHERE id=?', [id]))!['body'] as String;

  test('a reminder brings a message back once, and says nothing to anyone', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.sendText(b.uid, 'Bring the tent');
    await eventually(() async => await b.message(id) != null, 'arrived');
    await b.markRead(a.uid);
    final news = <Msg>[];
    b.incoming.listen(news.add);
    final at = DateTime.now().add(const Duration(hours: 1));
    await b.remind(id, at);
    expect((await b.message(id))!.remind, at.millisecondsSinceEpoch);
    expect(await b.upcoming(), [(at: at.millisecondsSinceEpoch, capsule: false, ring: false)]);
    await b.sweep();
    expect(news, isEmpty);
    skew = const Duration(hours: 2);
    await b.sweep();
    await b.sweep();
    expect(news.map((m) => (m.id, m.reminded, m.remind)), [(id, true, 0)]);
    expect((await b.chat(a.uid))!.waiting, true);
    expect(await b.upcoming(), isEmpty);
    // Changed our mind, and a message that is gone.
    await b.remind(id, at.add(const Duration(hours: 5)));
    await b.remind(id, null);
    expect(await b.upcoming(), isEmpty);
    await b.remind(id, at.add(const Duration(hours: 5)));
    skew = Duration.zero;
    await a.deleteForEveryone(id);
    await eventually(() async => (await b.upcoming()).isEmpty, 'deleted');
    expect((await a.message(id))!.remind, 0);
  });

  test('a reminder can call, again later, and only while its moment lasts', () async {
    final a = await join(s, 'Asha'), notes = await a.notes();
    final news = <Msg>[];
    a.incoming.listen(news.add);
    final id = await a.sendText(notes, 'Take the cake out'), at = DateTime.now().add(const Duration(minutes: 30));
    await a.remind(id, at, ring: true);
    expect(await a.upcoming(), [(at: at.millisecondsSinceEpoch, capsule: false, ring: true)]);
    expect(await a.ringing(), isEmpty);
    skew = const Duration(minutes: 30, seconds: 5);
    await a.sweep();
    await pumpEventQueue();
    expect(news.map((m) => (m.id, a.ringsNow(m))), [(id, true)]);
    expect((await a.ringing()).single.id, id);
    expect((await a.ringsAt(at.millisecondsSinceEpoch)).single.id, id);
    // Later.
    await a.answerRing(id, later: const Duration(minutes: 10));
    expect(await a.ringing(), isEmpty);
    expect((await a.chat(notes))!.waiting, false);
    expect((await a.upcoming()).single.ring, true);
    // Nobody hears it for too long.
    skew = const Duration(minutes: 45);
    await a.sweep();
    expect(await a.ringing(), isEmpty);
    expect((await a.message(id))!.reminded, true);
    await a.missRing(id);
    expect((await a.message(id))!.ring, 0);
    expect((await a.chat(notes))!.waiting, true);
    // Got it.
    await a.remind(id, DateTime.now().add(const Duration(minutes: 50)), ring: true);
    skew = const Duration(minutes: 50, seconds: 5);
    await a.sweep();
    await a.answerRing(id);
    final m = (await a.message(id))!;
    expect((m.ring, m.remind, m.reminded), (0, 0, false));
    expect(await a.upcoming(), isEmpty);
    // An ordinary one in its place does not call.
    await a.remind(id, DateTime.now().add(const Duration(hours: 2)), ring: true);
    await a.remind(id, DateTime.now().add(const Duration(hours: 3)));
    expect((await a.upcoming()).single.ring, false);
  });

  test('search leaves out the chats it is told to', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Chitra');
    await befriend(a, b);
    await befriend(a, c);
    await a.sendText(b.uid, 'tent one');
    await a.sendText(c.uid, 'tent two');
    Future<List<String>> find({String? chat, Set<String> without = const {}}) async => [for (final m in await a.search('tent', chat: chat, without: without)) m.text]..sort();
    expect(await find(), ['tent one', 'tent two']);
    expect(await find(without: {b.uid}), ['tent two']);
    expect(await find(without: {b.uid, c.uid}), isEmpty);
    expect(await find(chat: b.uid, without: {b.uid}), ['tent one']);
  });

  test('a photo to open once is gone after that, on both sides', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.sendFile(b.uid, picture, fileName: 'p.jpg', mime: 'image/jpeg', extra: const {'once': 1, 'w': 4, 'h': 3});
    await eventually(() async => (await b.message(id))?.once ?? false, 'arrived');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await b.files.read(id), isNull, reason: 'nothing is downloaded before it is opened');
    await eventually(() async => await a.files.read(id) == null, 'our own copy goes once it is sent');
    expect(await a.media(b.uid), isEmpty);
    expect(() => a.openOnce(id), throwsFormatException);
    expect((await b.message(id))!.summary, 'Photo to open once');

    expect(await b.openOnce(id), picture);
    expect(await b.files.read(id), isNull);
    expect(await body(b, id), allOf(isNot(contains('"key"')), isNot(contains('"blob"')), isNot(contains('p.jpg'))));
    await expectLater(b.openOnce(id), throwsFormatException);
    await expectLater(b.fetchFile((await b.message(id))!), throwsA(anything));
    await eventually(() async => (await a.message(id))!.spent, 'the sender hears of it');
    expect(await body(a, id), isNot(contains('"key"')));
    expect((await a.message(id))!.status, 3);
  });

  test('opened twice at the same moment, it shows once', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.sendFile(b.uid, picture, fileName: 'p.jpg', mime: 'image/jpeg', extra: const {'once': 1});
    await eventually(() async => await b.message(id) != null, 'arrived');
    var shown = 0;
    await Future.wait([for (var i = 0; i < 2; i++) b.openOnce(id).then((_) => shown++, onError: (_) => shown)]);
    expect(shown, 1);
  });

  test('opening is not told when read receipts are off, and backups leave it out', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await b.setReadReceipts(false);
    final id = await a.sendFile(b.uid, picture, fileName: 'p.jpg', mime: 'image/jpeg', extra: const {'once': 1});
    await eventually(() async => await b.message(id) != null, 'arrived');
    final backup = await b.exportBackup();
    await b.openOnce(id);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect((await a.message(id))!.spent, isFalse);
    // Last, because restoring an account signs its old device out.
    final again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(b.recoveryPhrase), backup: backup);
    expect(await again.message(id), isNull);
  });

  test('someone else cannot mark our photo as opened', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Chitra');
    await befriend(a, b);
    await befriend(a, c);
    final id = await a.sendFile(b.uid, picture, fileName: 'p.jpg', mime: 'image/jpeg', extra: const {'once': 1});
    await eventually(() async => await b.message(id) != null, 'arrived');
    await c.db.run('INSERT INTO jobs(uid,m) VALUES(?,?)', [a.uid, jsonEncode({'i': newId(), 't': 'once', 'id': id})]);
    final t = await c.sendText(a.uid, 'after');
    await c.pump();
    await eventually(() async => await a.message(t) != null, 'the next one');
    expect((await a.message(id))!.spent, isFalse);
    expect(await b.openOnce(id), picture);
  });

  test('a time capsule stays shut until its moment', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await a.setTimer(b.uid, 60);
    await eventually(() async => (await b.chat(a.uid))!.timer == 60, 'timer');
    final id = await a.sendText(b.uid, 'Happy birthday', opens: DateTime.now().add(const Duration(days: 30)));
    await eventually(() async => await b.message(id) != null, 'arrived');
    await b.markRead(a.uid);
    for (final e in [a, b]) {
      final m = (await e.message(id))!;
      expect(m.sealed, isTrue);
      expect(m.text, '');
      expect(m.summary, 'Time capsule');
      expect(m.expires, isNull, reason: 'it must not disappear before it can be read');
      expect(await e.search('birthday'), isEmpty);
    }
    expect(await b.transcript((await b.chat(a.uid))!), isNot(contains('birthday')));
    await b.openCapsule(id);
    expect((await b.message(id))!.sealed, isTrue, reason: 'too early');

    final told = <String>[];
    b.incoming.listen((m) => told.add(m.id));
    skew = const Duration(days: 31);
    await b.sweep();
    await b.sweep();
    await Future<void>.delayed(Duration.zero);
    expect(told, [id], reason: 'said once');
    expect((await b.chat(a.uid))!.waiting, isTrue);
    await b.openCapsule(id);
    final m = (await b.message(id))!;
    expect(m.text, 'Happy birthday');
    expect(m.expires, isNotNull);
    expect((await b.search('birthday')).single.id, id);
  });

  test('a letter to ourselves speaks up too', () async {
    final a = await join(s, 'Asha');
    final id = await a.sendText(await a.notes(), 'Dear me', opens: DateTime.now().add(const Duration(days: 1)));
    final told = <String>[];
    a.incoming.listen((m) => told.add(m.id));
    skew = const Duration(days: 2);
    await a.sweep();
    await Future<void>.delayed(Duration.zero);
    expect(told, [id]);
  });

  test('a quiet message says so', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.sendText(b.uid, 'no hurry', quiet: true);
    await eventually(() async => await b.message(id) != null, 'arrived');
    expect((await b.message(id))!.quiet, isTrue);
  });

  test('trackers are taken out of links, and nothing else', () {
    const same = [
      'no links here?', 'https://a.example/x?id=5&page=2', 'https://a.example/?q=utm_source', 'https://a.example/watch?si=3&t=9', //
      '`https://a.example/?utm_source=x`', 'www.a.example/?a=%20b&c', 'https://a.example/#?utm_source=x', 'https://youtu.be/abc?t=42',
    ];
    for (final t in same) {
      expect(cleanLinks(t), (t, 0));
    }
    expect(cleanLinks('look https://a.example/x?utm_source=n&id=5&fbclid=Iw#top, ok'), ('look https://a.example/x?id=5#top, ok', 2));
    expect(cleanLinks('https://youtu.be/abc?si=xyz'), ('https://youtu.be/abc', 1));
    expect(cleanLinks('https://www.instagram.com/p/1/?igsh=abc'), ('https://www.instagram.com/p/1/', 1));
    expect(cleanLinks('*https://a.example/?gclid=1&b=2*'), ('*https://a.example/?b=2*', 1));
    expect(cleanLinks('https://x.com/a/status/1?s=20&t=zz'), ('https://x.com/a/status/1', 2));
    expect(cleanLinks('||https://a.example/?utm_id=1||'), ('||https://a.example/||', 1));
  });
}
