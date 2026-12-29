import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/ui/ringing.dart';

void main() {
  testWidgets('what rings keeps time, but not the pace of a fast screen', (tester) async {
    final a = Unhurried();
    var steps = 0;
    a.addListener(() => steps++);
    a.repeat(const Duration(seconds: 2));
    // 120 steps of the screen, a little over 8 ms each: one second.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 8333));
    }
    expect(steps, inInclusiveRange(55, 62));
    expect(a.value, closeTo(.5, .02), reason: 'the tune goes by the clock');
    a.repeat(const Duration(seconds: 2));
    steps = 0;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(microseconds: 16667));
    }
    expect(steps, inInclusiveRange(58, 61), reason: 'an ordinary screen shows every step');
    a.stop();
    steps = 0;
    await tester.pump(const Duration(seconds: 1));
    expect(steps, 0);
    a.dispose();
  });
}
