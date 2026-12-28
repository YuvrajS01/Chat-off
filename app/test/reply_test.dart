import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/reply.dart';
import 'package:tacitly/platform/platform.dart';

import 'harness.dart' hide initCrypto;
import 'harness.dart' as h;

void main() {
  late TestServer s;
  setUpAll(h.initCrypto);
  setUp(() async => s = await TestServer.start());
  tearDown(() => s.stop());

  test('a reply arrives, and marks the chat as read', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await b.sendText(a.uid, 'Coming?');
    await eventually(() async => (await a.chat(b.uid))!.unread == 1, 'message');
    expect(await replyFromNotice(a, b.uid, ' On my way '), Acted.done);
    expect((await a.chat(b.uid))!.unread, 0);
    await eventually(() async => (await texts(b, a.uid)).contains('On my way'), 'reply');

    await b.sendText(a.uid, 'Great');
    await eventually(() async => (await a.chat(b.uid))!.unread == 1, 'message');
    expect(await readFromNotice(a, b.uid), Acted.done);
    expect((await a.chat(b.uid))!.unread, 0);
  });

  test('what nobody has seen yet stays unread', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await b.sendText(a.uid, 'One');
    await eventually(() async => (await a.chat(b.uid))!.unread == 1, 'message');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await b.sendText(a.uid, 'Two');
    await eventually(() async => (await a.chat(b.uid))!.unread == 2, 'messages');
    final two = (await a.messages(b.uid)).firstWhere((m) => m.text == 'Two');
    expect(await replyFromNotice(a, b.uid, 'Fine', until: two.ts - 1), Acted.done);
    expect((await a.chat(b.uid))!.unread, 1);
    expect((await a.message(two.id))!.status, 0);
  });

  test('without internet it is kept, and goes out later', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await s.down();
    expect(await replyFromNotice(a, b.uid, 'Later then', patience: const Duration(milliseconds: 500)), Acted.waits);
    await s.up();
    await eventually(() async => (await texts(b, a.uid)).contains('Later then'), 'reply');
    expect((await texts(b, a.uid)).where((t) => t == 'Later then'), hasLength(1));
  });

  test('nothing leaves a locked app, a locked chat or for a stranger', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    for (final k in ['lock', 'shut:${b.uid}']) {
      await a.db.set(k, '1');
      expect(await replyFromNotice(a, b.uid, 'No'), Acted.failed);
      expect(await readFromNotice(a, b.uid), Acted.failed);
      expect(a.draft(b.uid), 'No', reason: 'what was written is not lost');
      a.setDraft(b.uid, 'My own');
      expect(await replyFromNotice(a, b.uid, 'No'), Acted.failed);
      expect(a.draft(b.uid), 'My own');
      a.setDraft(b.uid, '');
      await a.db.set(k, null);
    }
    expect(await mayAnswer(a, 'nobody'), isFalse);
    expect(await texts(a, b.uid), isNot(contains('No')));
    expect(await mayAnswer(a, b.uid), isTrue);
  });

  test('quick replies can be changed, and none is fine too', () async {
    final a = await join(s, 'Asha');
    expect(await quickReplies(a.db), firstReplies);
    await setQuickReplies(a.db, ['a', 'b', 'c', 'd']);
    expect(await quickReplies(a.db), ['a', 'b', 'c']);
    await setQuickReplies(a.db, []);
    expect(await quickReplies(a.db), isEmpty);
    await a.db.set('replies', 'broken');
    expect(await quickReplies(a.db), firstReplies);
  });

  group('only one copy of the app acts', () {
    tearDown(Handover.release);

    test('the one that is running, once, and it tells how it went', () async {
      expect(await Handover.act('reply', 'x', 'hi', DateTime.now()), isNull, reason: 'nobody is there');
      await Handover.takeForUi(() {});
      final did = <String>[];
      Handover.onAct = (what, chat, text, _) async {
        if (text == 'bad') throw StateError('no');
        did.add('$what $chat $text');
      };
      expect(await Handover.act('reply', 'x', 'hi', DateTime.now()), isTrue);
      expect(await Handover.act('reply', 'x', 'bad', DateTime.now()), isFalse);
      expect(did, ['reply x hi']);
    });

    test('and never one that was given up on', () async {
      await Handover.takeForUi(() {});
      var did = 0;
      Handover.onAct = (_, _, _, _) async => did++;
      final r = ReceivePort();
      IsolateNameServer.lookupPortByName('tacitly-owner')!.send(['act', r.sendPort, 'reply', 'x', 'hi', DateTime.now().millisecondsSinceEpoch, DateTime.now().millisecondsSinceEpoch - 4500]);
      await expectLater(r.first.timeout(const Duration(milliseconds: 300)), throwsA(isA<TimeoutException>()));
      expect(did, 0);
    });

    test('with nothing but plain values, which is all that gets across', () async {
      final r = ReceivePort();
      IsolateNameServer.registerPortWithName(r.sendPort, 'tacitly-owner');
      addTearDown(() => IsolateNameServer.removePortNameMapping('tacitly-owner'));
      final asked = Handover.act('reply', 'x', 'hi', DateTime.now());
      final m = await r.first as List;
      expect(m.every((v) => v is String || v is int || v is SendPort), isTrue, reason: '$m');
      (m[1] as SendPort)
        ..send('mine')
        ..send(true);
      expect(await asked, isTrue);
    });

    test('one that is still starting does not count', () async {
      await Handover.takeForUi(() {});
      expect(await Handover.act('reply', 'x', 'hi', DateTime.now()), isNull);
    });
  });
}
