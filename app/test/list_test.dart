import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/engine.dart';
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

  Future<(Engine, Engine)> pair() async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    return (a, b);
  }

  String shown(Msg? m) => [for (final i in m?.entries ?? const <Entry>[]) '${i.done ? '+' : ''}${i.text}'].join(',');

  test('a list is the same for everyone, whoever changes it', () async {
    final (a, b) = await pair();
    final id = await a.sendList(b.uid, 'Shop', ['Milk', '  ', 'Eggs']);
    await eventually(() async => await b.message(id) != null, 'list arrives');
    expect((shown(await b.message(id)), (await b.message(id))!.summary), ('Milk,Eggs', 'List: Shop'));
    await b.changeList(id, set: {'0': 1}, add: ['Bread', 'Tea']);
    await eventually(() async => shown(await a.message(id)) == '+Milk,Eggs,Bread,Tea', 'changes arrive');
    expect((await a.message(id))!.entries.first.by, b.uid);
    // Both change the same thing at once.
    await Future.wait([a.changeList(id, set: {'1': 1}), b.changeList(id, set: {'1': 2})]);
    await eventually(() async {
      final x = shown(await a.message(id));
      return x == shown(await b.message(id)) && x != '+Milk,Eggs,Bread,Tea';
    }, 'both agree');
    final tea = (await a.message(id))!.entries.last;
    await a.changeList(id, set: {tea.id: 1});
    await eventually(() async => (await b.message(id))!.entries.last.done, 'added things can be ticked');
    expect(shown((await b.messages(a.uid)).firstWhere((m) => m.id == id)), shown(await b.message(id)));
    expect((await a.search('bread')).single.id, id);
    expect((await a.search('milk', chat: b.uid)).single.id, id);
    expect(await a.search('milk', without: {b.uid}), isEmpty);
    expect(await a.transcript((await a.chat(b.uid))!), contains('[x] Tea'));
    await a.deleteForEveryone(id);
    await eventually(() async => (await b.message(id))!.kind == 'deleted', 'gone');
    expect(await b.db.all('SELECT * FROM items'), isEmpty);
  });

  test('the order in which changes arrive does not matter', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final ada = newId(), id = await a.sendList(b.uid, 'x', ['one']);
    await eventually(() async => await b.message(id) != null, 'list arrives');
    final steps = [
      {'i': ada, 's': 0, 'r': 1, 'n': 'two', 'a': 5}, {'i': ada, 's': 1, 'r': 2, 'n': 'two', 'a': 5}, {'i': '0', 's': 2, 'r': 3}, {'i': '0', 's': 1, 'r': 2}, //
    ];
    for (final c in steps) {
      await evil(a, b.uid, {'t': 'items', 'id': id, 'all': [c]});
    }
    await eventually(() async => shown(await b.message(id)) == '+two', 'in order');
    final other = await a.sendList(b.uid, 'y', ['one']);
    await eventually(() async => await b.message(other) != null, 'list arrives');
    for (final c in steps.reversed) {
      await evil(a, b.uid, {'t': 'items', 'id': other, 'all': [c]});
    }
    await eventually(() async => shown(await b.message(other)) == '+two', 'backwards');
  });

  test('changes that make no sense, or come from outside, count for nothing', () async {
    final (a, b) = await pair();
    final c = await join(s, 'Cy');
    await befriend(a, c);
    final id = await a.sendList(b.uid, 'x', ['one']);
    await eventually(() async => await b.message(id) != null, 'list arrives');
    await evil(c, a.uid, {'t': 'items', 'id': id, 'all': [{'i': '0', 's': 2, 'r': 9}]});
    for (final all in <Object?>[
      null, 'x', [null], [{'i': '0', 's': 2, 'r': 5000}], [{'i': '0', 's': 7, 'r': 1}], [{'i': '1', 's': 1, 'r': 1}], [{'i': '-0', 's': 1, 'r': 1}], //
      [{'i': 0, 's': 1, 'r': 1}], [{'i': newId(), 's': 0, 'r': 1, 'n': ' '}], [{'i': 'short', 's': 0, 'r': 1, 'n': 'x'}], [{'i': '0', 's': 1, 'r': '2'}],
    ]) {
      await evil(b, a.uid, {'t': 'items', 'id': id, 'all': all});
    }
    for (var n = 0; n < 3; n++) {
      await evil(b, a.uid, {'t': 'items', 'id': id, 'all': [for (var i = 0; i < 100; i++) {'i': newId(), 's': 0, 'r': 1, 'n': '$n $i', 'a': 1 << 60}]});
    }
    await b.sendText(a.uid, 'after');
    await eventually(() async => (await a.messages(b.uid)).any((m) => m.text == 'after'), 'all handled');
    final m = (await a.message(id))!;
    expect((m.entries.length, m.entries.first.text, m.entries.first.done), (maxItems, 'one', false));
    expect(m.changes.every((c) => (c['at'] as int) < DateTime.now().millisecondsSinceEpoch + 2000), isTrue);
    await expectLater(a.changeList(id, add: ['one more']), throwsFormatException);
    expect(cleanBody('list', {'text': '', 'items': ['x']}, 100), isNull);
    expect(cleanBody('list', {'text': 'x', 'items': 4}, 100), {'text': 'x', 'items': isEmpty});
  });

  test('a list in notes, and in a backup', () async {
    final a = await join(s, 'A');
    final id = await a.sendList(await a.notes(), 'To do', ['Call']);
    await a.changeList(id, set: {'0': 1}, add: ['Write']);
    expect(shown(await a.message(id)), '+Call,Write');
    final file = await a.exportBackup(), again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(a.recoveryPhrase), backup: file);
    expect(shown(await again.message(id)), '+Call,Write');
  });

  test('a plan counts who is coming, and reminds those who are', () async {
    final (a, b) = await pair();
    final at = DateTime.now().add(const Duration(hours: 5)), ms = at.millisecondsSinceEpoch;
    final id = await a.sendPlan(b.uid, 'Dinner', at, place: 'Corner café');
    await eventually(() async => (await b.message(id))?.votes[a.uid]?.join() == '0', 'plan arrives');
    var m = (await b.message(id))!;
    expect((m.planned, m.place, m.summary, m.remind), (ms, 'Corner café', 'Plan: Dinner', 0));
    expect((await a.message(id))!.remind, ms - 3600000);
    await b.vote(m, 0);
    expect((await b.message(id))!.remind, ms - 3600000);
    await b.vote(m, 2);
    m = (await b.message(id))!;
    expect('${m.remind} ${m.votes[b.uid]}', '0 [2]');
    // One we chose ourselves is left alone.
    await b.remind(id, at.subtract(const Duration(hours: 2)));
    await b.vote(m, 0);
    await b.vote(m, 1);
    expect((await b.message(id))!.remind, ms - 7200000);
    expect((await b.search('corner')).single.id, id);
    await expectLater(a.sendPlan(b.uid, ' ', at), throwsFormatException);
    expect(cleanBody('plan', {'text': 'x', 'at': 'soon'}, 100), isNull);
  });

  test('a face as a sticker', () async {
    final (a, b) = await pair();
    final id = await a.sendFace(b.uid, [1, 2, 0, 3, 4], 2);
    await eventually(() async => await b.message(id) != null, 'sticker arrives');
    final m = (await b.message(id))!;
    expect('${m.body['f']} ${m.summary}', '[1, 2, 0, 3, 4] Sticker: In love');
    for (final (f, mood) in <(Object?, Object?)>[(null, 0), ([1], 0), ([1, 2, 0, 3, '4'], 0), ([1, 2, 0, 3, -4], 0), ([1, 2, 0, 3, 4], 99), ([1, 2, 0, 3, 4], null)]) {
      expect(cleanBody('face', {'f': f, 'm': mood}, 100), isNull);
    }
  });
}
