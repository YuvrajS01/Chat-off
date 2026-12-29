import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/ui/play.dart';
import 'package:tacitly/ui/theme.dart';

const _frame = Duration(microseconds: 8333); // 120 a second

Widget _app(Widget w, {bool still = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: still),
  child: MaterialApp(theme: buildTheme(Brightness.light, Accent.values.first), home: Scaffold(body: Center(child: w))),
);

void main() {
  test('movements set off gently, end where they should and pass it only so far', () {
    for (final (c, time, most) in [(glide, steady, 1.0001), (springy, easy, 1.06), (lively, bouncy, 1.25)]) {
      var last = 0.0, top = 0.0, step = 0.0;
      final n = time.inMicroseconds ~/ _frame.inMicroseconds;
      for (var i = 0; i <= n; i++) {
        final v = c.transform(i / n);
        if (i == 1) expect(v, lessThan(.06), reason: '$c sets off with a jolt');
        if ((v - last).abs() > step) step = (v - last).abs();
        if (v > top) top = v;
        last = v;
      }
      expect(last, 1);
      expect(step, lessThan(.12));
      expect(top, lessThan(most));
      expect((c.transform(.999) - 1).abs(), lessThan(.003), reason: '$c ends with a jump');
    }
  });

  testWidgets('a bounce never jumps, also when set off again halfway', (t) async {
    var n = 0;
    late StateSetter set;
    await t.pumpWidget(_app(StatefulBuilder(builder: (_, s) {
      set = s;
      return Spring(on: n, child: const SizedBox.square(dimension: 100, child: ColoredBox(key: ValueKey('x'), color: Colors.red)));
    })));
    double size() => t.getRect(find.byKey(const ValueKey('x'))).width;
    var last = size(), least = 100.0, most = 0.0;
    for (var i = 0; i < 160; i++) {
      if (i == 0 || i == 9) set(() => n++);
      await t.pump(i == 0 ? Duration.zero : _frame);
      final now = size();
      most = (now - last).abs() > most ? (now - last).abs() : most;
      least = now < least ? now : least;
      last = now;
    }
    expect(most, lessThan(6));
    expect(least, lessThan(93), reason: 'it can be seen');
    await t.pumpAndSettle();
    expect(size(), 100);
  });

  group('pulling aside', () {
    Future<List<String>> pull(WidgetTester t, double by, {bool left = true, bool still = false, void Function(double)? far}) async {
      final did = <String>[];
      await t.pumpWidget(_app(still: still, Pull(
        onRight: () => did.add('right'), onLeft: left ? () => did.add('left') : null, //
        under: (_, right, _) => Text(right ? 'R' : 'L'), child: const SizedBox(key: ValueKey('x'), width: 400, height: 60, child: ColoredBox(color: Colors.red)),
      )));
      final from = t.getTopLeft(find.byKey(const ValueKey('x'))).dx;
      final g = await t.startGesture(t.getCenter(find.byType(Pull)));
      for (var i = 0; i < 20; i++) {
        await g.moveBy(Offset(by / 20, 0), timeStamp: Duration(milliseconds: 30 * i));
        await t.pump(const Duration(milliseconds: 30));
      }
      far?.call(t.getTopLeft(find.byKey(const ValueKey('x'))).dx - from);
      await g.up(timeStamp: const Duration(seconds: 2));
      await t.pump();
      if (still) expect(t.getTopLeft(find.byKey(const ValueKey('x'))).dx, from);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byKey(const ValueKey('x'))).dx, from, reason: 'it comes back');
      return did;
    }

    testWidgets('does it at once, and never leaves the screen', (t) async {
      expect(await pull(t, 300, far: (d) => expect(d, inInclusiveRange(52, 150))), ['right']);
    });
    testWidgets('does nothing when not far enough', (t) async => expect(await pull(t, 45), isEmpty));
    testWidgets('goes both ways', (t) async => expect(await pull(t, -160), ['left']));
    testWidgets('stays put where there is nothing to do', (t) async => expect(await pull(t, -160, left: false, far: (d) => expect(d, 0)), isEmpty));
    testWidgets('returns at once for those who want less motion', (t) async => expect(await pull(t, 200, still: true), ['right']));
  });
}
