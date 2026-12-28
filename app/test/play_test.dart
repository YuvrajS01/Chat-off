import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/games.dart';
import 'package:tacitly/core/guess.dart';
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

  test('guesses are compared letter by letter', () {
    String look(String g, String w) => compare(g, w).map((h) => const ['-', '?', '!'][h.index]).join();
    expect((look('crane', 'crane'), look('nacre', 'crane'), look('ghost', 'crane')), ('!!!!!', '????!', '-----'));
    // One "l" is right and the word has no second one to be near.
    expect((look('llama', 'laser'), look('eerie', 'crane')), ('!-?--', '--?-!'));
    for (final w in ['aaaa', 'zebra', 'zzzzzz', 'abcdef']) {
      expect(wordOf(numberOf(w), w.length), w);
    }
    final n = numberOf('crane'), o = numberOf('ghost');
    expect(cleanGuesses([o, n], 'crane'), [o, n]);
    for (final v in [null, 'x', [n, o], [-1], [1 << 40], ['a'], List.filled(7, o)]) {
      expect(cleanGuesses(v, 'crane'), isEmpty, reason: '$v');
    }
    expect([for (final a in [0, 1, 2]) for (final b in [0, 1, 2]) beats(a, b)], [0, -1, 1, 1, 0, -1, -1, 1, 0]);
  });

  test('new kinds are rebuilt from known parts', () {
    const u = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    expect(cleanBody('word', {'word': 'plant', 'text': 'x'}, 100), {'text': '', 'word': 'plant'});
    for (final w in [null, 'abc', 'abcdefg', 'Plant', 'pl nt', 5, 'plant\n']) {
      expect(cleanBody('word', {'word': w}, 100), isNull, reason: '$w');
    }
    expect(cleanBody('card', {'who': u, 'name': 'Asha', 'token': 'x'}, 100), {'text': '', 'who': u, 'name': 'Asha'});
    for (final b in [{'who': 'x', 'name': 'A'}, {'who': u}, {'who': u, 'name': ' '}, {'name': 'A'}]) {
      expect(cleanBody('card', b, 100), isNull);
    }
    expect(cleanBody('ask', {'hands': 1, 'text': 'Send money'}, 100), {'text': handsGame, 'hands': 1});
  });

  test('a word is guessed by everyone but whoever chose it', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    expect(() => a.sendWord(b.uid, 'two words'), throwsFormatException);
    final id = await a.sendWord(b.uid, ' Crane ');
    await eventually(() async => await b.message(id) != null, 'arrives');
    final m = (await b.message(id))!;
    expect((m.summary, m.secret, m.solved(b.uid), m.solved(a.uid)), ('Guess my word', 'crane', false, true));
    expect(await b.search('crane'), isEmpty);
    expect(await b.transcript((await b.chat(a.uid))!), isNot(contains('crane')));
    await a.guess(id, 'crane');
    await b.guess(id, 'long word');
    await b.guess(id, 'ghost');
    // Neither taking a guess back nor changing it does anything.
    await evil(b, a.uid, {'t': 'vote', 'id': id, 'p': []});
    await evil(b, a.uid, {'t': 'vote', 'id': id, 'p': [1, 2]});
    await b.guess(id, 'crane');
    await b.guess(id, 'ghost');
    await eventually(() async => (await a.message(id))!.found(b.uid), 'found');
    expect((await a.message(id))!.votes.keys, [b.uid]);
    expect((await a.message(id))!.guesses(b.uid), ['ghost', 'crane']);
  });

  test('hands stay hidden until both have chosen', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.sendHands(b.uid);
    await eventually(() async => await b.message(id) != null, 'arrives');
    await b.answer(id, 'a stone');
    expect((await b.message(id))!.given, isEmpty);
    await a.answer(id, '1');
    await eventually(() async => (await b.message(id))!.given.containsKey(a.uid), 'chosen');
    expect((await b.message(id))!.hand(a.uid), isNull);
    await b.answer(id, '2');
    await eventually(() async => (await b.message(id))!.hand(a.uid) == 1 && (await a.message(id))!.hand(b.uid) == 2, 'both open');
    expect((await b.message(id))!.summary, handsGame);
  });

  test('someone passed on can be asked, and decides for themselves', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Chitra');
    await befriend(a, b);
    await befriend(a, c);
    await expectLater(b.sendPerson(a.uid, c.uid), throwsFormatException);
    await a.setNick(c.uid, 'Secret nickname');
    final id = await a.sendPerson(b.uid, c.uid);
    await eventually(() async => await b.message(id) != null, 'arrives');
    final p = (await b.message(id))!.person!;
    expect((p.uid, p.name), (c.uid, 'Chitra'));
    expect((await b.search('chit')).single.id, id);
    await b.addContact(Invite(p.uid, p.name, '${b.server}', ''));
    await eventually(() async => (await c.peer(b.uid))?.state == 'in', 'asks');
    expect((await b.peer(c.uid))!.state, 'out');
    await c.accept(b.uid);
    await eventually(() async => (await b.peer(c.uid))!.state == 'contact', 'accepted');
  });
}
