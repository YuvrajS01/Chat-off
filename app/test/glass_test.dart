import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/app.dart';
import 'package:tacitly/core/calls.dart' show CallPhase;
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/tones.dart';
import 'package:tacitly/ui/glass.dart';
import 'package:tacitly/ui/settings.dart';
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

  testWidgets('the ringtone stops when its page is left', (tester) async {
    final app = App.around(Engine(db: Db(NativeDatabase.memory()), files: MemFiles(), phrase: phrase)), heard = <Tones?>[];
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Widget page() => MaterialApp(theme: buildTheme(Brightness.light, Accent.neutral), home: Scaffold(body: RingtoneChoice(play: (t, {aloud = false}) async => heard.add(t))));
    await tester.pumpWidget(page());
    await settle();
    await tester.pumpWidget(const SizedBox());
    expect(heard, isEmpty, reason: 'nothing was played');

    await tester.pumpWidget(page());
    await settle();
    await tester.tap(find.text('Tacitly'));
    await settle();
    expect(heard, [Tones.ring]);
    await tester.pumpWidget(const SizedBox());
    expect(heard, [Tones.ring, null]);

    // Leaving the app counts too.
    await tester.pumpWidget(page());
    await settle();
    await tester.tap(find.text('Tacitly'));
    await settle();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    expect(heard, [Tones.ring, null, Tones.ring, null]);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(app.calls.phase, CallPhase.idle);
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
    expect(blurred(), isTrue, reason: 'it fades, and does not jump');
    await tester.pump(const Duration(milliseconds: 200));
    expect(blurred(), isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(blurred(), isTrue, reason: 'the same look at rest');

    // A finger that pauses without letting go.
    final finger = await tester.startGesture(tester.getCenter(find.byType(ListView)));
    for (var i = 0; i < 5; i++) {
      await finger.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(blurred(), isFalse);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(blurred(), isFalse, reason: 'still held');
    }
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(blurred(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
