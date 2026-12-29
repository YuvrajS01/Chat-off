import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/marks.dart';
import 'package:tacitly/core/models.dart';

import 'harness.dart';
import 'hostile_test.dart' show evil;

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async {
    skew = Duration.zero;
    s = await TestServer.start();
  });
  tearDown(() => s.stop());

  /// Three people in one group.
  Future<(Engine, Engine, Engine, String)> trio() async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Ben Two');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('Trip', [b.uid, c.uid]);
    await eventually(() async => await b.group(g) != null && await c.group(g) != null, 'group arrives');
    return (a, b, c, g);
  }

  test('a poll counts everyone once, and votes can change', () async {
    final (a, b, c, g) = await trio();
    final id = await a.sendPoll(g, 'When?', ['Sat', 'Sun', 'Never']);
    await eventually(() async => await b.message(id) != null && await c.message(id) != null, 'poll arrives');
    final m = (await b.message(id))!;
    expect(m.choices, ['Sat', 'Sun', 'Never']);
    expect((m.text, m.summary), ('When?', 'Poll: When?'));
    await b.vote(m, 0);
    await b.vote(m, 1); // One choice only, so this replaces the first.
    await c.vote(m, 1);
    for (final e in [a, b, c]) {
      await eventually(() async => '${(await e.message(id))!.votes[b.uid]}' == '[1]' && '${(await e.message(id))!.votes[c.uid]}' == '[1]', 'votes');
    }
    expect((await a.messages(g)).firstWhere((m) => m.id == id).votes.length, 2);
    await b.vote(m, 1);
    await eventually(() async => (await a.message(id))!.votes.keys.join() == c.uid, 'vote taken back');
    expect((await a.search('when')).length, 1);
    await a.deleteForEveryone(id);
    await eventually(() async => (await b.message(id))!.kind == 'deleted', 'gone');
    expect(await b.db.all('SELECT * FROM votes'), isEmpty);
  });

  test('several choices, and backups keep the votes', () async {
    final a = await join(s, 'A');
    final chat = await a.notes();
    final id = await a.sendPoll(chat, 'Bring', ['Tent', 'Stove'], many: true);
    final m = (await a.message(id))!;
    await a.vote(m, 1);
    await a.vote(m, 0);
    await a.keepOnTop(chat, id);
    expect((await a.message(id))!.votes[a.uid], [0, 1]);
    final file = await a.exportBackup(), again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(a.recoveryPhrase), backup: file);
    expect((await again.message(id))!.votes[a.uid], [0, 1]);
    expect((await again.chat(chat))!.top, id);
    expect(() => a.sendPoll(chat, 'Same', ['x', 'x']), throwsFormatException);
  });

  test('votes that make no sense, or come from outside, count for nothing', () async {
    final (a, b, _, g) = await trio();
    final id = await a.sendPoll(g, 'When?', ['Sat', 'Sun']);
    final text = await a.sendText(g, 'plain');
    await eventually(() async => await b.message(text) != null, 'arrives');
    final out = await join(s, 'Out');
    await befriend(out, a);
    await evil(out, a.uid, {'t': 'vote', 'id': id, 'p': [0]});
    await evil(out, a.uid, {'t': 'pin', 'id': id, 'g': g});
    await evil(out, a.uid, {'t': 'pin', 'id': id}); // Our message, but in another chat.
    for (final p in [[0, 1], [7], [-1], 'x', null, [[0]], {'a': 1}]) {
      await evil(b, a.uid, {'t': 'vote', 'id': id, 'p': p});
    }
    await evil(b, a.uid, {'t': 'vote', 'id': text, 'p': [0]});
    await evil(b, a.uid, {'t': 'pin', 'id': 5, 'g': g});
    await out.sendText(a.uid, 'done');
    await b.sendText(g, 'done');
    await eventually(() async => (await texts(a, g)).contains('done') && (await texts(a, out.uid)).contains('done'), 'later messages');
    expect(await a.db.all('SELECT * FROM votes'), isEmpty);
    expect((await a.chat(g))!.top, isNull);
    expect((await a.chat(out.uid))!.top, isNull);
  });

  test('a message kept on top is the same for everyone', () async {
    final (a, b, c, g) = await trio();
    final id = await a.sendText(g, 'Meet at 9');
    await eventually(() async => await b.message(id) != null && await c.message(id) != null, 'arrives');
    await b.keepOnTop(g, id);
    await eventually(() async => (await a.chat(g))!.top == id && (await c.chat(g))!.top == id, 'on top');
    expect((await infos(a, g)).first.text, 'Ben pinned a message');
    await c.keepOnTop(g, null);
    await eventually(() async => (await a.chat(g))!.top == null && (await b.chat(g))!.top == null, 'taken down');
    expect((await infos(a, g)).where((m) => m.text.contains('pinned')).length, 1);
  });

  test('naming someone marks the chat for them alone', () async {
    final (a, b, c, g) = await trio();
    await a.setNick(b.uid, 'Secret nickname');
    final id = await a.sendText(g, 'ask @Ben Two about it');
    await eventually(() async => (await b.chat(g))!.unread > 0 && (await c.chat(g))!.unread > 0, 'arrives');
    expect((await c.message(id))!.mentions, {'Ben Two': c.uid});
    expect(((await b.chat(g))!.named, (await c.chat(g))!.named), (false, true));
    await c.markRead(g);
    expect((await c.chat(g))!.named, false);
    expect((await a.message(id))!.body.toString(), isNot(contains('Secret')));
  });

  test('names are matched whole', () {
    expect(namesFound('hi @Ben!', ['Ben', 'Ann']), {'Ben'});
    expect(namesFound('hi @Benny', ['Ben']), isEmpty);
    expect(namesFound('hi @Zoë', ['Zo']), isEmpty);
    expect(namesFound('hi Ben', ['Ben']), isEmpty);
    expect(namesFound('@A. (x)', ['A. (x)']), {'A. (x)'});
    expect(namesFound('@Ben Two', ['Ben', 'Ben Two']), {'Ben Two'});
    expect(namesFound('@ hi', ['']), isEmpty);
  });

  test('new kinds of content are rebuilt from known parts', () {
    final u = 'a' * 64;
    expect(cleanBody('poll', {'text': 'q', 'opts': ['a']}, 100), isNull);
    expect(cleanBody('poll', {'text': 'q', 'opts': ['a', 'a']}, 100), isNull);
    expect(cleanBody('poll', {'text': 'q', 'opts': ['a', 5, {}]}, 100), isNull);
    expect(cleanBody('poll', {'text': 'q', 'opts': [for (var i = 0; i < 50; i++) '$i'], 'x': 1}, 100)!['opts'], hasLength(maxChoices));
    expect(cleanBody('text', {'text': 'hi', 'at': [{'u': u, 'n': 'Bob'}, 7, {'u': '"', 'n': 'hi'}]}, 100), {'text': 'hi'});
    expect(cleanVote([1, 1, 0, 'x', 1 << 40], 3, multi: true), [0, 1]);
  });

  test('photos sent together keep their link', () async {
    final a = await join(s, 'A');
    final alb = newId(), m = Msg({'id': 'x', 'chat': 'c', 'sender': a.uid, 'ts': 1, 'kind': 'file', 'body': '{"mime":"image/png","alb":"$alb"}', 'reply': null, 'status': 1, 'ttl': 0, 'expires': null, 'edited': 0});
    expect(m.album, alb);
  });

  test('stars are found again, stay private, and go with the message', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final one = await a.sendText(b.uid, 'one'), two = await a.sendText(b.uid, 'two');
    await eventually(() async => (await texts(b, a.uid)).length == 2, 'arrive');
    await eventually(() async => await b.db.one('SELECT 1 AS x FROM jobs') == null, 'receipts sent');
    await b.setStarred([one, two], true);
    expect([for (final m in await b.starred()) m.text], ['two', 'one']);
    expect((await b.starred(chat: a.uid)).length, 2);
    expect(await b.starred(chat: b.uid), isEmpty);
    expect((await a.message(one))!.starred, false);
    expect(await b.db.all('SELECT * FROM jobs'), isEmpty, reason: 'nobody is told');
    await b.setStarred([two], false);
    await a.deleteForEveryone(one);
    await eventually(() async => (await b.starred()).isEmpty, 'gone with the message');
    await evil(a, b.uid, {'t': 'star', 'ids': [two], 'on': 1});
    await a.sendText(b.uid, 'later');
    await eventually(() async => (await texts(b, a.uid)).contains('later'), 'later message');
    expect(await b.starred(), isEmpty);
    // Last, because restoring an account signs its old device out.
    await b.setStarred([two], true);
    final file = await b.exportBackup(), again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(b.recoveryPhrase), backup: file);
    expect((await again.starred()).single.text, 'two');
  });
}
