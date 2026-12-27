import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show HapticFeedback;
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

/// What a drawn face is made of.
typedef Face = ({int eyes, int mouth, bool blush, Extra extra, double side, double tilt});

enum Extra {
  none('Nothing'), glasses('Glasses'), shades('Sunglasses'), party('Party hat'), crown('Crown'), bow('Bow'), //
  phones('Headphones'), cat('Cat ears'), whiskers('Moustache'), flower('Flower');

  const Extra(this.label);
  final String label;
}

const eyeKinds = 6, mouthKinds = 6;

/// Always the same for the same [id].
Face faceOf(String id) {
  final n = id.codeUnits.fold(17, (a, c) => (a * 31 + c) & 0xffffff);
  return (eyes: n % 6, mouth: n ~/ 7 % 6, blush: n ~/ 97 % 3 == 0, extra: Extra.none, side: (n ~/ 53 % 5 - 2) * .018, tilt: (n ~/ 311 % 7 - 3) * .055);
}

/// What it does when somebody pokes it.
Face poked(Face f) => (eyes: 4, mouth: 3, blush: true, extra: f.extra, side: f.side, tilt: -f.tilt);

/// A small friendly face.
class FacePainter extends CustomPainter {
  FacePainter(String id, this.front, this.back) : face = faceOf(id);
  const FacePainter.of(this.face, this.front, this.back);
  final Face face;
  final Color front, back;

  @override
  void paint(Canvas c, Size s) {
    final k = s.width, eyes = face.eyes, mouth = face.mouth, hat = const {Extra.party, Extra.crown, Extra.bow}.contains(face.extra);
    final fill = Paint()..color = front;
    final line = Paint()
      ..color = front
      ..style = PaintingStyle.stroke
      ..strokeWidth = k * .052
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    c
      ..save()
      ..translate(k / 2 + face.side * k, k / 2 + k * (hat ? .08 : .01))
      ..rotate(face.tilt);
    final gap = eyes == 5 ? k * .2 : k * .15, y = -k * .07;
    void arc(double x) => c.drawArc(Rect.fromCenter(center: Offset(x, y + k * .02), width: k * .12, height: k * .12), pi * 1.1, pi * .8, false, line);
    if (face.extra != Extra.shades) {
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
    }
    Rect at(double w, double h) => Rect.fromCenter(center: Offset(0, k * .1), width: k * w, height: k * h);
    if (face.extra == Extra.whiskers) c.translate(0, k * .05);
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
    if (face.extra == Extra.whiskers) c.translate(0, -k * .05);
    if (face.blush) {
      final blush = Paint()..color = front.withValues(alpha: .16);
      for (final x in [-k * .27, k * .27]) {
        c.drawCircle(Offset(x, k * .08), k * .055, blush);
      }
    }
    _wear(c, k, gap, y, fill, line);
    c.restore();
  }

  static const _rose = Color(0xFFE5486D), _gold = Color(0xFFF2B632), _sky = Color(0xFF3E8BF0);

  void _wear(Canvas c, double k, double gap, double y, Paint fill, Paint line) {
    Paint of(Color v) => Paint()..color = v;
    final thin = Paint()
      ..color = front
      ..style = PaintingStyle.stroke
      ..strokeWidth = k * .034
      ..strokeCap = StrokeCap.round;
    Path shape(List<(double, double)> p) => Path()..addPolygon([for (final (x, y) in p) Offset(x * k, y * k)], true);
    switch (face.extra) {
      case Extra.none:
        return;
      case Extra.glasses:
        for (final x in [-gap, gap]) {
          c.drawCircle(Offset(x, y), k * .115, thin);
        }
        c.drawLine(Offset(-gap + k * .115, y), Offset(gap - k * .115, y), thin);
      case Extra.shades:
        for (final x in [-k * .15, k * .15]) {
          final lens = Rect.fromCenter(center: Offset(x, y + k * .01), width: k * .25, height: k * .17);
          c
            ..drawRRect(RRect.fromRectAndCorners(lens, topLeft: Radius.circular(k * .03), topRight: Radius.circular(k * .03), bottomLeft: Radius.circular(k * .08), bottomRight: Radius.circular(k * .08)), fill)
            ..drawLine(Offset(x - k * .06, y - k * .02), Offset(x - k * .02, y - k * .045), Paint()..color = back.withValues(alpha: .7)..strokeWidth = k * .025..strokeCap = StrokeCap.round);
        }
        c.drawLine(Offset(-k * .3, y - k * .06), Offset(k * .3, y - k * .06), thin);
      case Extra.party:
        c
          ..drawPath(shape(const [(-.15, -.21), (0, -.5), (.15, -.21)]), of(_rose))
          ..drawCircle(Offset(-k * .05, -k * .27), k * .022, of(Colors.white))
          ..drawCircle(Offset(k * .055, -k * .29), k * .022, of(Colors.white))
          ..drawCircle(Offset(0, -k * .38), k * .02, of(Colors.white))
          ..drawCircle(Offset(0, -k * .5), k * .045, of(_gold));
      case Extra.crown:
        c
          ..drawPath(shape(const [(-.2, -.22), (-.22, -.43), (-.1, -.33), (0, -.48), (.1, -.33), (.22, -.43), (.2, -.22)]), of(_gold))
          ..drawCircle(Offset(0, -k * .28), k * .027, of(_rose));
      case Extra.bow:
        c
          ..drawPath(shape(const [(0, -.32), (-.19, -.44), (-.19, -.22)]), of(_rose))
          ..drawPath(shape(const [(0, -.32), (.19, -.44), (.19, -.22)]), of(_rose))
          ..drawCircle(Offset(0, -k * .33), k * .05, of(const Color(0xFFB92C50)));
      case Extra.phones:
        c.drawArc(Rect.fromCenter(center: Offset(0, -k * .02), width: k * .72, height: k * .76), pi * 1.02, pi * .96, false, line);
        for (final x in [-k * .36, k * .36]) {
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, 0), width: k * .13, height: k * .22), Radius.circular(k * .05)), of(_sky));
        }
      case Extra.cat:
        for (final m in const [-1.0, 1.0]) {
          c
            ..drawPath(shape([(m * .33, -.18), (m * .29, -.43), (m * .1, -.3)]), fill)
            ..drawLine(Offset(m * k * .24, k * .07), Offset(m * k * .38, k * .04), thin)
            ..drawLine(Offset(m * k * .24, k * .12), Offset(m * k * .38, k * .14), thin);
        }
      case Extra.whiskers:
        c.drawPath(
          Path()
            ..moveTo(0, k * .04)
            ..cubicTo(k * .08, -k * .01, k * .17, k * .03, k * .22, k * .0)
            ..cubicTo(k * .2, k * .12, k * .07, k * .14, 0, k * .09)
            ..cubicTo(-k * .07, k * .14, -k * .2, k * .12, -k * .22, k * .0)
            ..cubicTo(-k * .17, k * .03, -k * .08, -k * .01, 0, k * .04),
          fill,
        );
      case Extra.flower:
        final m = Offset(k * .24, -k * .27);
        for (var i = 0; i < 5; i++) {
          c.drawCircle(m + Offset(cos(i * pi * .4 - .3), sin(i * pi * .4 - .3)) * (k * .065), k * .05, of(_rose));
        }
        c.drawCircle(m, k * .042, of(_gold));
    }
  }

  @override
  bool shouldRepaint(FacePainter o) => o.face != face || o.front != front || o.back != back;
}

/// Gives a small bounce each time [on] changes to something new. Keeps still
/// otherwise, and whenever less motion is asked for.
class Spring extends StatefulWidget {
  const Spring({super.key, required this.on, this.from = .7, this.first = false, required this.child});

  /// Null, or false, is a state that comes without a bounce.
  final Object? on;
  final double from;

  /// Also when it appears.
  final bool first;
  final Widget child;
  @override
  State<Spring> createState() => _SpringState();
}

class _SpringState extends State<Spring> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 620), value: 1);
  late final _size = _a.drive(Tween(begin: widget.from, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)));
  bool _begun = false;

  void _go() => MediaQuery.disableAnimationsOf(context) ? null : unawaited(_a.forward(from: 0));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_begun && widget.first) _go();
    _begun = true;
  }

  @override
  void didUpdateWidget(Spring old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on && widget.on != null && widget.on != false) _go();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(scale: _size, child: widget.child);
}

/// Poking what is inside makes it jump, and startles a drawn face.
class Poke extends StatefulWidget {
  const Poke({super.key, required this.builder});
  final Widget Function(BuildContext, bool startled) builder;
  @override
  State<Poke> createState() => _PokeState();
}

class _PokeState extends State<Poke> {
  int _n = 0;
  bool _on = false;
  Timer? _calm;

  @override
  void dispose() {
    _calm?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    onTap: () {
      unawaited(HapticFeedback.lightImpact());
      _calm?.cancel();
      _calm = Timer(const Duration(milliseconds: 900), () => setState(() => _on = false));
      setState(() {
        _n++;
        _on = true;
      });
    },
    child: Spring(on: _n, child: widget.builder(context, _on)),
  );
}

/// Shakes what is inside from side to side, when told to.
class Shake extends StatefulWidget {
  const Shake({super.key, required this.child});
  final Widget child;
  @override
  State<Shake> createState() => ShakeState();
}

class ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 620), value: 1);

  void go() {
    unawaited(HapticFeedback.heavyImpact());
    if (!_a.isAnimating && !MediaQuery.disableAnimationsOf(context)) unawaited(_a.forward(from: 0));
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _a,
    builder: (_, child) => Transform.translate(offset: Offset(sin(_a.value * pi * 9) * 9 * (1 - _a.value), 0), child: child),
    child: widget.child,
  );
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
