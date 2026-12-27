import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/games.dart';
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

  test('boards follow the rules, whatever the moves say', () {
    final won = Board(Game.tic, [0, 1, 2], [3, 4, 5]);
    expect(won.won, {0, 1, 2});
    expect((won.winner, won.moves, won.over), (0, 5, true)); // The sixth move came too late.
    expect(Board(Game.tic, [0, 0], [0]).moves, 1); // A taken square stops everything after it.
    final draw = Board(Game.tic, [0, 1, 5, 6, 8], [4, 2, 3, 7]);
    expect((draw.winner, draw.over, draw.moves), (null, true, 9));
    // Pieces pile up from the bottom, and slanted lines count.
    final up = Board(Game.four, [3, 3, 3, 3], [0, 0, 0]);
    expect((up.winner, up.last), (0, 2 * 7 + 3));
    expect(Board(Game.four, [0, 1, 2, 2, 3, 3], [1, 2, 3, 3, 6]).winner, 0);
    final full = Board(Game.four, [0, 0, 0], [0, 0, 0]);
    expect((full.land(0), full.land(1), full.land(7), full.land(-1)), (null, 36, null, null));
  });

  test('games and luck are rebuilt from known parts', () {
    const u = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    expect(cleanBody('game', {'g': 'tic', 'b': u, 'text': 'Rude words', 'x': 1}, 100), {'text': 'Tic-tac-toe', 'g': 'tic', 'b': u});
    for (final b in [{'g': 'chess', 'b': u}, {'g': 'tic'}, {'g': 'tic', 'b': 5}, {'g': ['tic'], 'b': u}]) {
      expect(cleanBody('game', b, 100), isNull);
    }
    expect(cleanBody('luck', {'g': 'dice', 'v': [0, 5]}, 100), {'text': '', 'g': 'dice', 'v': [0, 5]});
    for (final b in [{'g': 'dice', 'v': [6, 0]}, {'g': 'dice', 'v': [1]}, {'g': 'coin', 'v': ['0']}, {'g': 'coin', 'v': [2]}, {'g': 'coin'}, {'g': 'pick', 'v': [0], 'opts': ['a']}, {'g': 'pick', 'v': [2], 'opts': ['a', 'b']}, {'g': 'ball', 'v': [99]}, {'g': 'coin', 'v': [1.5]}]) {
      expect(cleanBody('luck', b, 100), isNull, reason: '$b');
    }
    expect(answers.length, Luck.ball.sides);
    expect(cleanBody('text', {'text': 'hi', 'fx': 'confetti'}, 100), {'text': 'hi', 'fx': 'confetti'});
    expect(cleanBody('text', {'text': 'hi', 'fx': 'explode'}, 100), {'text': 'hi'});
    expect(cleanBody('text', {'text': 'hi', 'fx': {}}, 100), {'text': 'hi'});
    expect(cleanMoves([0, 9], Game.tic), isEmpty);
    expect(cleanMoves(List.filled(6, 0), Game.tic), isEmpty);
  });

  test('two play, both see the same, and nobody can cheat', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben'), c = await join(s, 'Chitra');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('Trip', [b.uid, c.uid]);
    await eventually(() async => await b.group(g) != null && await c.group(g) != null, 'group');
    final id = await a.startGame(g, Game.tic, b.uid);
    await eventually(() async => await b.message(id) != null && await c.message(id) != null, 'invited');
    expect((await b.message(id))!.turn, b.uid);

    final told = <Msg>[];
    final sub = a.incoming.listen(told.add);
    await a.move(id, 0); // Not our turn.
    await c.move(id, 0); // Not our game.
    await evil(c, b.uid, {'t': 'vote', 'id': id, 'p': [0]});
    await b.move(id, 4);
    await eventually(() async => (await a.message(id))!.board!.moves == 1, 'first move');
    expect((await a.message(id))!.turn, a.uid);
    expect((told.single.id, (await a.chat(g))!.later), (id, true));
    await a.move(id, 4); // Taken.
    expect((await a.message(id))!.board!.moves, 1);
    await a.move(id, 0);
    await eventually(() async => (await b.message(id))!.board!.moves == 2, 'second move');
    // Neither taking a move back nor changing it does anything.
    for (final p in [[], [5], [4, 99], 'x', [[4]]]) {
      await evil(b, a.uid, {'t': 'vote', 'id': id, 'p': p});
    }
    await b.move(id, 2);
    await eventually(() async => (await a.message(id))!.board!.moves == 3, 'third move');
    await a.move(id, 1);
    await eventually(() async => (await b.message(id))!.board!.moves == 4, 'fourth move');
    await b.move(id, 6);
    for (final e in [a, b, c]) {
      await eventually(() async => (await e.message(id))!.winner == b.uid, 'won');
    }
    expect((await c.message(id))!.board!.won, {2, 4, 6});
    await a.move(id, 8);
    expect((await a.message(id))!.board!.moves, 5);
    expect((await a.numbers(g)).wins, {b.uid: 1});
    await sub.cancel();
  });

  test('luck is the same for everyone, and an effect arrives', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.tryLuck(b.uid, Luck.pick, text: '', choices: ['Pizza', 'Noodles', 'Curry']);
    final roll = await a.tryLuck(b.uid, Luck.dice);
    final hi = await a.sendText(b.uid, 'Happy birthday', fx: 'confetti');
    await eventually(() async => await b.message(hi) != null, 'arrives');
    expect((await b.message(id))!.outcome, (await a.message(id))!.outcome);
    expect((await b.message(id))!.summary, 'Let luck decide'); // Gives nothing away.
    expect((await b.message(roll))!.rolled, (await a.message(roll))!.rolled);
    expect((await b.message(hi))!.fx, 'confetti');
    expect(() => a.tryLuck(b.uid, Luck.pick, choices: ['same', 'same']), throwsFormatException);
    final n = await b.numbers(a.uid);
    expect(n.by, {a.uid: 3});
    expect((n.total, n.days, n.streak), (3, 1, 1));
    expect(n.hours.reduce((x, y) => x + y), 3);
    expect(await b.transcript((await b.chat(a.uid))!), contains('Let luck decide, ${(await b.message(id))!.outcome}'));
  });

  test('somebody blocked cannot call us back to a game', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.startGame(b.uid, Game.four, b.uid);
    await eventually(() async => await b.message(id) != null, 'invited');
    await a.block(b.uid);
    final told = <Msg>[];
    final sub = a.incoming.listen(told.add);
    await b.move(id, 3);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(told, isEmpty);
    await sub.cancel();
  });

  test('a backup keeps a game where it was', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    final id = await a.startGame(b.uid, Game.four, b.uid);
    await eventually(() async => await b.message(id) != null, 'invited');
    await b.move(id, 3);
    await eventually(() async => (await a.message(id))!.board!.moves == 1, 'move');
    final again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(a.recoveryPhrase), backup: await a.exportBackup());
    expect(((await again.message(id))!.board!.moves, (await again.message(id))!.turn), (1, a.uid));
  });
}
