import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A few copies of an emoji that fly up from a widget and are gone within a
/// second. At most three run at once, so nobody can slow a phone by reacting
/// over and over. Nothing happens when the device asks for less motion.
void burst(BuildContext c, String emoji) {
  if (_live >= 3 || emoji.isEmpty || !c.mounted || MediaQuery.disableAnimationsOf(c)) return;
  final box = c.findRenderObject(), over = Overlay.maybeOf(c, rootOverlay: true), page = over?.context.findRenderObject();
  if (box is! RenderBox || !box.hasSize || page is! RenderBox) return;
  final from = box.localToGlobal(box.size.center(Offset.zero), ancestor: page);
  _live++;
  late final OverlayEntry e;
  e = OverlayEntry(builder: (_) => Positioned.fill(child: IgnorePointer(child: ExcludeSemantics(child: _Burst(emoji, from, () => e.remove())))));
  over!.insert(e);
}

int _live = 0;

class _Burst extends StatefulWidget {
  const _Burst(this.emoji, this.from, this.done);
  final String emoji;
  final Offset from;
  final VoidCallback done;
  @override
  State<_Burst> createState() => _BurstState();
}

class _BurstState extends State<_Burst> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final _text = TextPainter(text: TextSpan(text: widget.emoji, style: const TextStyle(fontSize: 24)), textDirection: TextDirection.ltr)..layout();
  late final _bits = () {
    final r = Random();
    return [for (var i = 0; i < 8; i++) (angle: -pi * (.15 + .7 * (i + r.nextDouble()) / 8), far: 55 + r.nextDouble() * 65, size: .55 + r.nextDouble() * .6, spin: r.nextDouble() - .5)];
  }();

  @override
  void initState() {
    super.initState();
    _a.forward().whenComplete(widget.done);
  }

  @override
  void dispose() {
    _live--; // Here, as it may be taken down before it is over.
    _a.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _BurstPainter(_a, _text, _bits, widget.from)));
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.a, this.text, this.bits, this.from) : super(repaint: a);
  final Animation<double> a;
  final TextPainter text;
  final List<({double angle, double far, double size, double spin})> bits;
  final Offset from;
  @override
  void paint(Canvas c, Size s) {
    final v = a.value, out = Curves.easeOutCubic.transform(v);
    // Shrinks away instead of fading, which would need a layer for each.
    final k = v < .2 ? v / .2 : 1 - Curves.easeInCubic.transform((v - .2) / .8);
    for (final b in bits) {
      c
        ..save()
        ..translate(from.dx + cos(b.angle) * b.far * out, from.dy + sin(b.angle) * b.far * out + 40 * v * v)
        ..rotate(b.spin * v * 2)
        ..scale(b.size * k);
      text.paint(c, Offset(-text.width / 2, -text.height / 2));
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_BurstPainter o) => false;
}

/// Bursts when somebody reacts while the message is on screen, and once for
/// [arriving], the emoji of a message that has just come in.
class Cheer extends StatefulWidget {
  const Cheer({super.key, required this.reacts, this.arriving, required this.child});
  final Map<String, String> reacts;
  final String? arriving;
  final Widget child;
  @override
  State<Cheer> createState() => _CheerState();
}

class _CheerState extends State<Cheer> {
  Timer? _wait;

  void _go(String emoji) => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (mounted && (ModalRoute.isCurrentOf(context) ?? true)) burst(context, emoji);
    })
    ..ensureVisualUpdate();

  @override
  void initState() {
    super.initState();
    // Once it has slid into place.
    if (widget.arriving case final e?) _wait = Timer(const Duration(milliseconds: 220), () => _go(e));
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(Cheer old) {
    super.didUpdateWidget(old);
    for (final MapEntry(:key, :value) in widget.reacts.entries) {
      if (old.reacts[key] != value) return _go(value);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Two quick taps with a finger. Listens from the side, so a single tap on a
/// link inside is not held up waiting for a second one.
class DoubleTap extends StatefulWidget {
  const DoubleTap({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;
  @override
  State<DoubleTap> createState() => _DoubleTapState();
}

class _DoubleTapState extends State<DoubleTap> {
  (Duration, Offset)? _down, _last;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) => _down = e.kind == PointerDeviceKind.touch ? (e.timeStamp, e.position) : null,
    onPointerCancel: (_) => _down = _last = null,
    onPointerUp: (e) {
      final d = _down, l = _last;
      _down = _last = null;
      if (d == null || (e.timeStamp - d.$1).inMilliseconds > 220 || (e.position - d.$2).distance > 14) return;
      if (l != null && (d.$1 - l.$1).inMilliseconds < 300 && (e.position - l.$2).distance < 40) return widget.onTap();
      _last = (e.timeStamp, e.position);
    },
    child: widget.child,
  );
}

/// A small friendly face, always the same for the same [id].
class FacePainter extends CustomPainter {
  FacePainter(String id, this.front, this.back) : seed = id.codeUnits.fold(17, (a, c) => (a * 31 + c) & 0xffffff);
  final int seed;
  final Color front, back;

  @override
  void paint(Canvas c, Size s) {
    final k = s.width, eyes = seed % 6, mouth = seed ~/ 7 % 6;
    final fill = Paint()..color = front;
    final line = Paint()
      ..color = front
      ..style = PaintingStyle.stroke
      ..strokeWidth = k * .052
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    c
      ..save()
      ..translate(k / 2 + (seed ~/ 53 % 5 - 2) * k * .018, k / 2 + k * .01)
      ..rotate((seed ~/ 311 % 7 - 3) * .055);
    final gap = eyes == 5 ? k * .2 : k * .15, y = -k * .07;
    void arc(double x) => c.drawArc(Rect.fromCenter(center: Offset(x, y + k * .02), width: k * .12, height: k * .12), pi * 1.1, pi * .8, false, line);
    for (final x in [-gap, gap]) {
      switch (eyes) {
        case 1:
          c.drawOval(Rect.fromCenter(center: Offset(x, y), width: k * .08, height: k * .14), fill);
        case 2:
          arc(x);
        case 3 when x > 0:
          arc(x);
        case 4:
          c
            ..drawCircle(Offset(x, y), k * .068, fill)
            ..drawCircle(Offset(x + k * .022, y - k * .024), k * .022, Paint()..color = back);
        default:
          c.drawCircle(Offset(x, y), k * .046, fill);
      }
    }
    Rect at(double w, double h) => Rect.fromCenter(center: Offset(0, k * .1), width: k * w, height: k * h);
    switch (mouth) {
      case 0:
        c.drawArc(at(.24, .18), .25, pi - .5, false, line);
      case 1:
        c.drawArc(at(.36, .24), .2, pi - .4, false, line);
      case 2:
        c.drawArc(at(.28, .3), 0, pi, true, fill);
      case 3:
        c.drawCircle(Offset(0, k * .15), k * .042, line);
      case 4:
        c.drawPath(Path()..moveTo(-k * .07, k * .16)..quadraticBezierTo(k * .06, k * .19, k * .12, k * .09), line);
      default:
        c
          ..drawArc(Rect.fromLTWH(-k * .12, k * .08, k * .12, k * .11), 0, pi, false, line)
          ..drawArc(Rect.fromLTWH(0, k * .08, k * .12, k * .11), 0, pi, false, line);
    }
    if (seed ~/ 97 % 3 == 0) {
      final blush = Paint()..color = front.withValues(alpha: .16);
      for (final x in [-k * .27, k * .27]) {
        c.drawCircle(Offset(x, k * .08), k * .055, blush);
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(FacePainter o) => o.seed != seed || o.front != front || o.back != back;
}

/// The two bubbles of the logo with faces on, for screens with nothing on them
/// yet. They bounce in once, and again when tapped, and keep still otherwise.
class Pals extends StatefulWidget {
  const Pals({super.key, this.size = 104, this.emoji = '👋'});
  final double size;
  final String emoji;
  @override
  State<Pals> createState() => _PalsState();
}

class _PalsState extends State<Pals> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_a.value == 0 && !_a.isAnimating) MediaQuery.disableAnimationsOf(context) ? _a.value = 1 : unawaited(_a.forward());
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: GestureDetector(
      onTap: () {
        burst(context, widget.emoji);
        if (!MediaQuery.disableAnimationsOf(context)) _a.forward(from: .15);
      },
      child: RepaintBoundary(child: CustomPaint(size: Size(widget.size, widget.size * .97), painter: _PalsPainter(_a, Tone.of(context)))),
    ),
  );
}

class _PalsPainter extends CustomPainter {
  _PalsPainter(this.a, this.t) : super(repaint: a);
  final Animation<double> a;
  final Tone t;
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 62;
    void pal(double x, double y, double start, Color back, Color front, String id, {bool left = false}) {
      final v = Curves.elasticOut.transform(((a.value - start) / (1 - start)).clamp(0.0, 1.0));
      if (v <= 0) return;
      final r = Radius.circular(21 * k), tail = Radius.circular(3.8 * k), w = 42 * k;
      c
        ..save()
        // Grows out of the corner it speaks from.
        ..translate((x + (left ? 0 : 42)) * k, (y + (left ? 42 : 0)) * k)
        ..scale(v)
        ..translate(left ? 0 : -w, left ? -w : 0);
      final shape = RRect.fromRectAndCorners(Rect.fromLTWH(0, 0, w, w), topLeft: r, topRight: left ? r : tail, bottomRight: r, bottomLeft: left ? tail : r);
      c
        ..drawRRect(shape.inflate(2.2 * k), Paint()..color = t.paper)
        ..drawRRect(shape, Paint()..color = back);
      FacePainter(id, front, back).paint(c, Size(w, w));
      c.restore();
    }

    pal(0, 0, 0, t.main, t.onMain, 'g', left: true);
    pal(20, 18, .15, t.fill, t.ink, 'b');
  }

  @override
  bool shouldRepaint(_PalsPainter o) => o.t != t;
}
