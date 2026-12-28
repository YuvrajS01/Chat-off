import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

// The measures everything is built from. Why they are what they are, and when
// to use which, is in docs/DESIGN.md. test/design_test.dart fails when a page
// brings its own.

/// Space between and around things. There is no other scale.
const s2 = 2.0, s4 = 4.0, s8 = 8.0, s12 = 12.0, s16 = 16.0, s24 = 24.0, s32 = 32.0, s40 = 40.0, s48 = 48.0, s64 = 64.0;

/// Corners: a mark, a thumbnail, a field or row, a menu, a card or bubble, a
/// window or sheet, and [full] for anything round at its ends.
const r4 = 4.0, r8 = 8.0, r12 = 12.0, r16 = 16.0, r20 = 20.0, r24 = 24.0, full = 999.0;

/// Icons: a mark inside something small, beside small print, in a control, on a
/// large button, and alone on a page.
const i12 = 12.0, i16 = 16.0, i20 = 20.0, i24 = 24.0, i32 = 32.0;

/// The least a finger can hit without care.
const reach = 44.0;

/// How wide the parts of a page get.
const sideWidth = 320.0, windowWidth = 560.0, readWidth = 600.0, chatWidth = 720.0;

/// Whether there is room for two panes beside each other. A phone on its side
/// is wide enough but too low.
bool isWide(BuildContext c) {
  final s = MediaQuery.sizeOf(c);
  return s.width >= 840 && s.height >= 480;
}

/// Whether there is room for a third pane.
bool isLarge(BuildContext c) => MediaQuery.sizeOf(c).width >= 1200 && isWide(c);

/// A wide window that is used with a pointer, where things can sit closer.
bool isDense(BuildContext c) => isWide(c) && defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS;

/// The size of a control: [reach] for fingers, less for a pointer.
double control(BuildContext c) => isDense(c) ? 36 : reach;

/// How much room a page has when others stand beside it.
class Pane extends InheritedWidget {
  const Pane({super.key, required this.width, required super.child});
  final double width;
  static double of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<Pane>()?.width ?? MediaQuery.sizeOf(c).width;
  @override
  bool updateShouldNotify(Pane o) => o.width != width;
}

/// The space left free at both sides of a page. Everything on it starts here.
double margin(BuildContext c) => Pane.of(c) <= readWidth ? s16 : s24;
