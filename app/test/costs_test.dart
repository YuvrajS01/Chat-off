import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/costs.dart';
import 'package:tacitly/core/crypto.dart';

import 'harness.dart';
import 'hostile_test.dart' show evil;

void main() {
  test('amounts as people write them', () {
    for (final (s, c) in [('12', 1200), ('12.5', 1250), ('12,50', 1250), ('1,234', 123400), ('1.234,50', 123450), ('1 234.5', 123450), ('0.01', 1)]) {
      expect(centsOf(s), c, reason: s);
    }
    for (final s in ['', '0', '-4', 'x', '1e5', '.', '99999999999', '10000001']) {
      expect(centsOf(s), isNull, reason: s);
    }
    expect([money(123450, '€'), money(1200, '₹'), money(-5, 'CHF'), money(123456700, r'$')], ['€1 234.50', '₹12', '0.05 CHF', r'$1 234 567']);
  });

  test('shares add up, and settling makes everyone even', () {
    final all = [const Cost('a', 'x', 1000, 0, [0, 1, 2], ''), const Cost('b', 'y', 101, 1, [0, 1], ''), const Cost('c', 'z', 250, 2, [1], '')];
    final b = balances(all, 3);
    expect(b.reduce((x, y) => x + y), 0);
    expect(b, [615, -532, -83]);
    final left = [...b];
    for (final s in settle(b)) {
      left[s.from] += s.cents;
      left[s.to] -= s.cents;
    }
    expect(left, [0, 0, 0]);
    expect(settle([0, 0]), isEmpty);
  });

  test('a cost that makes no sense is dropped', () {
    expect(cleanCost('["Fuel",500,1,[1,0]]', 2), '["Fuel",500,1,[0,1]]');
    expect(cleanCost('["",500,1,[0]]', 2), '["",500,1,[0]]'); // Paid back.
    for (final s in ['', '{}', '["",5,0,[0]]', '["",5,0,[0,1]]', '["x",0,0,[0]]', '["x",-5,0,[0]]', '["x",5.5,0,[0]]', '["x",5,2,[0]]', '["x",5,0,[]]', '["x",5,0,[0,0]]', '["x",5,0,[2]]', '["x",99999999999,0,[0]]', '["x",5,0,[0],1]']) {
      expect(cleanCost(s, 2), '', reason: s);
    }
  });

  group('with a server', () {
    late TestServer s;
    setUpAll(initCrypto);
    setUp(() async {
      skew = Duration.zero;
      s = await TestServer.start();
    });
    tearDown(() => s.stop());

    test('both see the same costs, and nonsense stays out', () async {
      final a = await join(s, 'Asha'), b = await join(s, 'Ben');
      await befriend(a, b);
      final id = await a.sendCosts(b.uid, 'Trip', '€');
      await eventually(() async => await b.message(id) != null, 'arrives');
      expect([for (final p in (await b.message(id))!.sharing) p.uid], [a.uid, b.uid]);
      await a.addCost(id, 'Fuel', 3000, 0, [0, 1]);
      await b.addCost(id, 'Lunch', 1000, 1, [0, 1]);
      await evil(b, a.uid, {'t': 'items', 'id': id, 'all': [{'i': newId(), 's': 0, 'r': 1, 'n': '["x",5,7,[0]]', 'a': 1}, {'i': newId(), 's': 0, 'r': 1, 'n': 'Fuel', 'a': 1}, {'i': '0', 's': 0, 'r': 1}]});
      await eventually(() async => (await a.message(id))!.costs.length == 2 && (await b.message(id))!.costs.length == 2, 'both have both');
      final m = (await b.message(id))!;
      expect(balances(m.costs, 2), [1000, -1000]);
      expect(await b.transcript((await b.chat(a.uid))!), contains('Fuel, €30, paid by Asha'));
      await b.changeList(id, set: {m.costs.first.id: 2});
      await eventually(() async => [for (final c in (await a.message(id))!.costs) c.what].join() == 'Lunch', 'taken off');
      expect((await a.search('lunch')).single.id, id);
    });

    test('what is coming up', () async {
      final a = await join(s, 'Asha'), b = await join(s, 'Ben');
      await befriend(a, b);
      final n = DateTime.now();
      final plan = await a.sendPlan(b.uid, 'Dinner', n.add(const Duration(hours: 5)));
      final list = await a.sendList(b.uid, 'Shop', ['Milk']), note = await a.sendText(b.uid, 'call mum');
      final boo = await a.sendText(b.uid, 'boo', opens: n.add(const Duration(hours: 1)));
      await a.remind(note, n.add(const Duration(hours: 2)));
      var up = await a.agenda();
      expect([for (final s in up.soon) s.m.summary], ['Time capsule', 'call mum', 'Plan: Dinner']);
      expect(up.lists.single.id, list);
      await eventually(() async => await b.message(boo) != null, 'arrives');
      await b.vote((await b.message(plan))!, 2);
      expect([for (final s in (await b.agenda()).soon) s.m.kind], ['text']);
      await a.changeList(list, set: {'0': 1});
      up = await a.agenda();
      expect(up.lists, isEmpty);
    });
  });
}
