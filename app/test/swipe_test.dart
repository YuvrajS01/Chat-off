import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/ui/play.dart';
import 'package:tacitly/ui/theme.dart';

void main() {
  const box = ValueKey('x');
  late List<String> did;
  setUp(() => did = []);

  Future<void> show(WidgetTester t, {bool left = true}) => t.pumpWidget(MaterialApp(
    theme: buildTheme(Brightness.light, Accent.values.first),
    home: Scaffold(body: ListView(children: [
      Swipe(
        key: const ValueKey('a'), far: .15, onRight: () => did.add('right'), onLeft: left ? () => did.add('left') : null, //
        background: const Text('R'), secondaryBackground: left ? const Text('L') : null,
        child: const SizedBox(key: box, width: double.infinity, height: 60, child: ColoredBox(color: Colors.red)),
      ),
      const SizedBox(height: 2000),
    ])),
  ));
  double at(WidgetTester t) => t.getTopLeft(find.byKey(box)).dx;

  /// Slowly, so that it counts as let go and not as flung.
  Future<TestGesture> pull(WidgetTester t, Offset by, {int ms = 30}) async {
    final g = await t.startGesture(const Offset(400, 30));
    for (var i = 1; i <= 20; i++) {
      await g.moveBy(by / 20, timeStamp: Duration(milliseconds: ms * i));
      await t.pump(Duration(milliseconds: ms));
    }
    return g;
  }

  testWidgets('it happens as soon as it is let go, and goes straight back', (t) async {
    await show(t);
    final g = await pull(t, const Offset(240, 0)), far = at(t);
    expect(did, isEmpty);
    await g.up(timeStamp: const Duration(seconds: 1));
    expect(did, ['right']);
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 8));
      expect(at(t), lessThanOrEqualTo(far));
    }
    expect(at(t), 0);
    expect(did, ['right'], reason: 'only once');
  });

  testWidgets('not far enough does nothing, a quick flick is enough', (t) async {
    await show(t);
    await (await pull(t, const Offset(90, 0))).up(timeStamp: const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(did, isEmpty);
    await (await pull(t, const Offset(90, 0), ms: 3)).up(timeStamp: const Duration(milliseconds: 61));
    expect(did, ['right']);
    await t.pumpAndSettle();
  });

  testWidgets('to the left, and only where there is something to do', (t) async {
    await show(t);
    await (await pull(t, const Offset(-240, 0))).up(timeStamp: const Duration(seconds: 1));
    expect(did, ['left']);
    await t.pumpAndSettle();
    await show(t, left: false);
    await (await pull(t, const Offset(-240, 0))).up(timeStamp: const Duration(seconds: 1));
    expect(did, ['left']);
    await t.pumpAndSettle();
  });

  testWidgets('scrolling, tapping and changing your mind are not swiping', (t) async {
    await show(t);
    await (await pull(t, const Offset(20, -200))).up(timeStamp: const Duration(seconds: 1));
    await t.pumpAndSettle();
    t.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(0);
    await t.pump();
    final g = await pull(t, const Offset(240, 0));
    expect(at(t), greaterThan(100));
    await g.moveBy(const Offset(-220, 0), timeStamp: const Duration(milliseconds: 900));
    await g.up(timeStamp: const Duration(seconds: 2));
    // Touched again while it is still on its way back.
    await (await pull(t, const Offset(240, 0))).cancel();
    await t.pump(const Duration(milliseconds: 8));
    await t.tapAt(const Offset(400, 30));
    await t.pumpAndSettle();
    expect(did, isEmpty);
    expect(at(t), 0);
  });

  testWidgets('a page is there, and gone again, in a quarter of a second', (t) async {
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light, Accent.values.first), home: Builder(builder: (c) => TextButton(onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => const Text('Next'))), child: const Text('Go')))));
    await t.tap(find.text('Go'));
    await t.pump();
    final way = ModalRoute.of(t.element(find.text('Next', skipOffstage: false)))!.animation!;
    await t.pump(const Duration(milliseconds: 251));
    expect(way.isCompleted, isTrue);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 251));
    await t.pump();
    expect(find.text('Next'), findsNothing);
  });
}
