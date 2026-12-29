import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/app.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/ui/glass.dart';
import 'package:tacitly/ui/theme.dart';

import 'harness.dart';

void main() {
  setUp(GlassEase.forget);
  tearDown(GlassEase.forget);
  void frames(int n, int ms, [double rate = 60]) {
    for (var i = 0; i < n; i++) {
      GlassEase.judge(Duration(milliseconds: ms), rate);
    }
  }

  test('only a device that keeps falling behind counts as slow', () {
    frames(400, 9);
    expect(GlassEase.slow, isFalse);
    frames(10, 90);
    frames(30, 9);
    expect(GlassEase.slow, isFalse, reason: 'a few slow frames are normal');
    frames(40, 30);
    expect(GlassEase.slow, isTrue);
    GlassEase.forget();
    frames(40, 12, 120);
    expect(GlassEase.slow, isTrue, reason: 'a fast screen leaves less time');
  });

  testWidgets('glass turns plain only while a slow device scrolls', (tester) async {
    App.around(Engine(db: Db(NativeDatabase.memory()), files: MemFiles(), phrase: phrase));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light, Accent.neutral),
      home: GlassEase(
        child: Scaffold(
          body: Stack(children: [
            ListView(children: [for (var i = 0; i < 99; i++) SizedBox(height: 60, child: Text('$i'))]),
            const Glass(child: SizedBox(width: 90, height: 40)),
          ]),
        ),
      ),
    ));
    bool blurred() => tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled;
    Future<void> move() async {
      await tester.drag(find.byType(ListView), const Offset(0, -90));
      await tester.pump();
    }

    await move();
    expect(blurred(), isTrue, reason: 'this device keeps up');
    await tester.pump(const Duration(seconds: 1));
    frames(40, 90);
    expect(blurred(), isTrue, reason: 'nothing moves');
    await move();
    expect(blurred(), isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(blurred(), isTrue, reason: 'the same look at rest');
    await tester.pumpWidget(const SizedBox());
  });
}
