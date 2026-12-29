import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'theme.dart';

/// Watches how well this device keeps up while a page scrolls. Where it falls
/// behind, glass fades to plain when scrolling begins, and back only once the
/// page has rested for a while: changing back and forth would be a hitch of its
/// own. Devices that keep up never see a difference.
class GlassEase extends StatefulWidget {
  const GlassEase({super.key, required this.child});
  final Widget child;

  /// Whether glass is plain right now.
  static final plain = ValueNotifier(false);

  /// Whether this device was too slow for glass over a moving page.
  static bool slow = false;

  /// Called when that is found out, to know it from the start the next time.
  static void Function()? onSlow;

  static const _rests = Duration(milliseconds: 600);

  static const _judged = 40;
  static int _seen = 0, _late = 0;

  /// Takes in how long one frame took to paint. One slow frame says nothing,
  /// but half of [_judged] do.
  static void judge(Duration took, double perSecond) {
    if (slow) return;
    _seen++;
    if (took.inMicroseconds > 1250000 / (perSecond > 0 ? perSecond : 60)) _late++;
    if (_seen < _judged) return;
    slow = _late * 2 >= _seen;
    if (slow) onSlow?.call();
    _seen = _late = 0;
  }

  @visibleForTesting
  static void forget() {
    slow = plain.value = false;
    _seen = _late = 0;
  }

  @override
  State<GlassEase> createState() => _GlassEaseState();
}

class _GlassEaseState extends State<GlassEase> {
  Timer? _rest;
  bool _watching = false;

  void _timed(List<ui.FrameTiming> all) {
    // Solid bars say nothing about what glass costs.
    if (!mounted || !Glass.clear(context)) return;
    final rate = View.of(context).display.refreshRate;
    for (final f in all) {
      GlassEase.judge(f.rasterDuration, rate);
    }
    if (GlassEase.slow) {
      _watch(false);
      if (_rest != null) GlassEase.plain.value = true;
    }
  }

  void _watch(bool on) {
    if (on == _watching) return;
    _watching = on;
    on ? SchedulerBinding.instance.addTimingsCallback(_timed) : SchedulerBinding.instance.removeTimingsCallback(_timed);
  }

  bool _moved(ScrollNotification n) {
    if (n is! ScrollUpdateNotification && n is! ScrollEndNotification || _rest == null && n is ScrollEndNotification) return false;
    _rest?.cancel();
    // A finger that only pauses has not let go. A page that closes meanwhile
    // never says that it came to rest, so this does not wait forever.
    _rest = Timer(n is ScrollEndNotification ? GlassEase._rests : const Duration(seconds: 4), () {
      _rest = null;
      _watch(false);
      GlassEase.plain.value = false;
    });
    GlassEase.slow ? GlassEase.plain.value = true : _watch(true);
    return false;
  }

  @override
  void dispose() {
    _rest?.cancel();
    _watch(false);
    GlassEase.plain.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(onNotification: _moved, child: widget.child);
}

/// A clear, frosted shape that floats over the page. Several under one
/// [BackdropGroup] are blurred together, which costs about as much as one.
///
/// Turns solid when glass is off, or for people who need stronger contrast.
class Glass extends StatelessWidget {
  const Glass({super.key, this.radius = full, this.focused = false, required this.child});
  final double radius;

  /// Whether what is inside is being written in.
  final bool focused;
  final Widget child;

  static final _blur = ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14, tileMode: TileMode.mirror);

  static bool clear(BuildContext c) => App.i.glass.value && !App.i.contrast.value && !MediaQuery.highContrastOf(c);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.glass, App.i.contrast, GlassEase.plain]),
    child: Material(type: MaterialType.transparency, child: child),
    builder: (c, child) {
      final t = Tone.of(c), on = clear(c);
      return CustomPaint(
        painter: _Under(radius, t.dark),
        foregroundPainter: _Rim(radius, on: on, dark: t.dark, line: focused ? t.quiet.withValues(alpha: .7) : t.line),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          // Kept in place when off, so that nothing inside starts over.
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: GlassEase.plain.value ? 1 : 0),
            duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 160), // To help a slow device, so soon.
            child: child,
            builder: (_, k, child) {
              final sheer = t.dark ? .66 : .7;
              // Hardly anything shows through by the time the blur goes.
              return BackdropFilter.grouped(filter: _blur, enabled: on && k < 1, child: ColoredBox(color: t.raised.withValues(alpha: on ? sheer + (.97 - sheer) * k : 1), child: child));
            },
          ),
        ),
      );
    },
  );
}

/// The shadow, kept out from under the glass, where it would show through.
class _Under extends CustomPainter {
  const _Under(this.radius, this.dark);
  final double radius;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas
      ..save()
      ..clipPath(Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(40))
        ..addRRect(r))
      ..drawRRect(r.shift(const Offset(0, 4)), Paint()
        ..color = Color(dark ? 0x66000000 : 0x1A16181D)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9))
      ..restore();
  }

  @override
  bool shouldRepaint(_Under o) => o.radius != radius || o.dark != dark;
}

/// A thin edge that catches the light at the top.
class _Rim extends CustomPainter {
  const _Rim(this.radius, {required this.on, required this.dark, required this.line});
  final double radius;
  final bool on, dark;
  final Color line;
  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size, r = RRect.fromRectAndRadius(box, Radius.circular(radius));
    final edge = Paint()..style = PaintingStyle.stroke;
    if (on) {
      canvas.drawRRect(r.deflate(1.2), edge
        ..strokeWidth = 1.2
        ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, dark ? const [Color(0x40FFFFFF), Color(0x0AFFFFFF)] : const [Color(0xF2FFFFFF), Color(0x40FFFFFF)]));
    }
    canvas.drawRRect(r.deflate(.5), edge
      ..shader = null
      ..strokeWidth = 1
      ..color = line.withValues(alpha: on ? line.a * .8 : line.a));
  }

  @override
  bool shouldRepaint(_Rim o) => o.radius != radius || o.on != on || o.dark != dark || o.line != line;
}

/// Lets messages fade out towards the edge of the page, behind the glass.
class EdgeFade extends StatelessWidget {
  const EdgeFade({super.key, required this.height, this.firm = 0, this.bottom = false, this.color});

  /// Of the page, when it is not the usual one.
  final Color? color;
  final double height;

  /// How much of it hides nearly everything, under the clock of a phone.
  final double firm;
  final bool bottom;
  @override
  Widget build(BuildContext context) {
    final p = color ?? Tone.of(context).paper;
    return Positioned(
      left: 0, right: 0, top: bottom ? null : 0, bottom: bottom ? 0 : null, height: height, //
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: bottom ? Alignment.bottomCenter : Alignment.topCenter, end: bottom ? Alignment.topCenter : Alignment.bottomCenter, //
              colors: [for (final a in [.95, firm > 0 ? .92 : .85, .5, .0]) p.withValues(alpha: a)], stops: [0, firm / height, (firm / height + 1) / 2, 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// Separate pieces of glass at the top of a page, instead of one bar. [below]
/// sits under them, as tall as it says.
PreferredSizeWidget glassBar(List<Widget> pieces, {PreferredSizeWidget? below}) => PreferredSize(
  preferredSize: Size.fromHeight(60 + (below?.preferredSize.height ?? 0)),
  // An ordinary bar would cut off the shadows.
  child: Builder(
    builder: (c) => AnnotatedRegion(
      value: Theme.of(c).appBarTheme.systemOverlayStyle!,
      child: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: margin(c), vertical: s8),
            // Titles stop growing where the bar does; what is read does not.
            child: SizedBox(height: reach, child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.2, child: DefaultTextStyle(style: Theme.of(c).textTheme.titleMedium!, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: pieces)))),
          ),
          ?below,
        ]),
      ),
    ),
  ),
);

/// Gives a little under the finger and springs back.
class Squish extends StatefulWidget {
  const Squish({super.key, this.to = .85, this.brisk = false, required this.child});
  final double to;

  /// Back at once, for the tabs.
  final bool brisk;
  final Widget child;
  @override
  State<Squish> createState() => _SquishState();
}

class _SquishState extends State<Squish> {
  bool _down = false;
  void _set(bool v) => v == _down || !mounted ? null : setState(() => _down = v);
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _set(true), onPointerUp: (_) => _set(false), onPointerCancel: (_) => _set(false), //
    child: AnimatedScale(
      scale: _down && !MediaQuery.disableAnimationsOf(context) ? widget.to : 1,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: widget.brisk ? (_down ? 90 : 280) : _down ? 200 : bouncy.inMilliseconds),
      curve: widget.brisk ? (_down ? Curves.easeOut : Curves.easeOutBack) : _down ? glide : lively, child: widget.child, //
    ),
  );
}
