import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/physics.dart' show SpringSimulation;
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
  late final _text = TextPainter(text: TextSpan(text: widget.emoji, style: const TextStyle(fontSize: i24)), textDirection: TextDirection.ltr)..layout();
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

/// A face as numbers, to send or keep, with the number of its colour at the end.
List<int> faceAs(Face f, int color) => [f.eyes, f.mouth, f.blush ? 1 : 0, f.extra.index, color];

/// The other way round. Whatever we do not have becomes something we do.
(Face, int) faceFrom(List<Object?> n) {
  int at(int i, int most) => (n.length > i && n[i] is int ? n[i] as int : 0) % most;
  return ((eyes: at(0, eyeKinds), mouth: at(1, mouthKinds), blush: at(2, 2) == 1, extra: Extra.values[at(3, Extra.values.length)], side: 0, tilt: 0), at(4, faceColors.length));
}

/// What a drawn face can be painted in: behind it, its lines, and a name.
const faceColors = [
  (Color(0xFFDCE6FB), Color(0xFF22418F), 'Blue'), (Color(0xFFE8DEFA), Color(0xFF55308F), 'Violet'), (Color(0xFFFBDDE4), Color(0xFF972845), 'Pink'), (Color(0xFFFCE3CF), Color(0xFF8A3E0E), 'Peach'), //
  (Color(0xFFFBEDBF), Color(0xFF6B4E00), 'Yellow'), (Color(0xFFD6F0DB), Color(0xFF1C6232), 'Green'), (Color(0xFFCFEEEB), Color(0xFF115E58), 'Teal'), (Color(0xFF2A2A2E), Color(0xFFF4F4F5), 'Black'),
];

/// The same face in one of the moods, by its number in `moods`. What it wears
/// stays on, but for the two moods that bring something of their own.
Face inMood(Face f, int mood) {
  Face like(int? eyes, int? mouth, {bool? blush, Extra? extra, double tilt = 0}) => (eyes: eyes ?? f.eyes, mouth: mouth ?? f.mouth, blush: blush ?? f.blush, extra: extra ?? f.extra, side: 0, tilt: tilt);
  // Dark glasses would hide what the eyes are for.
  final wear = f.extra == Extra.shades && mood != 8 ? Extra.glasses : f.extra;
  return switch (mood) {
    0 => like(null, 1, extra: wear),
    1 => like(2, 2, extra: wear, tilt: -.1),
    2 => like(6, 1, blush: true, extra: wear),
    3 => like(4, 7, extra: wear),
    4 => like(0, 6, blush: false, extra: wear, tilt: .08),
    5 => like(0, 6, blush: true, extra: wear),
    6 => like(7, 3, extra: wear, tilt: .16),
    7 => like(3, 4, extra: wear, tilt: -.08),
    8 => like(null, 4, extra: Extra.shades),
    9 => like(2, 2, blush: true, extra: Extra.party, tilt: .1),
    10 => like(0, 8, blush: false, extra: wear, tilt: -.12),
    _ => like(2, 5, blush: true, extra: wear, tilt: .14),
  };
}

/// What it does when somebody pokes it.
Face poked(Face f) => (eyes: 4, mouth: 3, blush: true, extra: f.extra, side: f.side, tilt: -f.tilt);

/// A small friendly face.
class FacePainter extends CustomPainter {
  FacePainter(String id, this.front, this.back) : face = faceOf(id), mood = -1;
  const FacePainter.of(this.face, this.front, this.back, {this.mood = -1});

  /// Adds what goes with one of the moods, such as a tear. The face itself comes
  /// from [inMood].
  final int mood;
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
          case 6:
            c.drawPath(_heart(Offset(x, y), k * .075), Paint()..color = _rose);
          case 7:
            c.drawArc(Rect.fromCenter(center: Offset(x, y - k * .02), width: k * .12, height: k * .1), pi * .1, pi * .8, false, line);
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
      case 6:
        c.drawArc(Rect.fromCenter(center: Offset(0, k * .21), width: k * .22, height: k * .16), pi + .3, pi - .6, false, line);
      case 7:
        c.drawOval(Rect.fromCenter(center: Offset(0, k * .17), width: k * .13, height: k * .17), fill);
      case 8:
        c.drawLine(Offset(-k * .05, k * .16), Offset(k * .09, k * .14), line);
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
    _feel(c, k, gap, y, line);
    c.restore();
  }

  static Path _heart(Offset m, double r) => Path()
    ..moveTo(m.dx, m.dy + r)
    ..cubicTo(m.dx - r * 1.7, m.dy - r * .1, m.dx - r * .9, m.dy - r * 1.3, m.dx, m.dy - r * .4)
    ..cubicTo(m.dx + r * .9, m.dy - r * 1.3, m.dx + r * 1.7, m.dy - r * .1, m.dx, m.dy + r);

  void _feel(Canvas c, double k, double gap, double y, Paint line) {
    void tear(double x, double down, double r) => c.drawPath(
      Path()
        ..moveTo(x, down - r * 1.7)
        ..cubicTo(x + r * .5, down - r * .8, x + r, down - r * .4, x + r, down)
        ..arcToPoint(Offset(x - r, down), radius: Radius.circular(r))
        ..cubicTo(x - r, down - r * .4, x - r * .5, down - r * .8, x, down - r * 1.7),
      Paint()..color = _sky,
    );
    void brow(double x, double inner, double outer) => c.drawLine(Offset(x.sign * k * .075, y - k * inner), Offset(x.sign * k * .23, y - k * outer), line);
    switch (mood) {
      case 1:
        tear(-k * .29, k * .03, k * .035);
        tear(k * .29, k * .03, k * .035);
      case 2:
        c.drawPath(_heart(Offset(k * .33, -k * .24), k * .05), Paint()..color = _rose);
      case 4:
        brow(-1, .15, .1);
        brow(1, .15, .1);
        tear(gap + k * .02, k * .09, k * .038);
      case 5:
        brow(-1, .07, .14);
        brow(1, .07, .14);
      case 6:
        for (final (x, down, r) in const [(.2, -.24, .045), (.31, -.33, .065)]) {
          c.drawPath(Path()..moveTo(k * (x - r), k * (down - r))..lineTo(k * (x + r), k * (down - r))..lineTo(k * (x - r), k * (down + r))..lineTo(k * (x + r), k * (down + r)), Paint()
            ..color = front
            ..style = PaintingStyle.stroke
            ..strokeWidth = k * .03
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round);
        }
      case 9:
        for (final (i, (x, down)) in const [(-.36, -.16), (-.28, -.32), (.3, -.3), (.37, -.12), (-.35, .2), (.34, .22)].indexed) {
          c.drawCircle(Offset(k * x, k * down), k * .022, Paint()..color = [_rose, _gold, _sky][i % 3]);
        }
      case 10:
        c.drawLine(Offset(gap - k * .07, y - k * .14), Offset(gap + k * .07, y - k * .17), line);
        for (final (x, down, r) in const [(.24, -.25, .02), (.31, -.32, .028)]) {
          c.drawCircle(Offset(k * x, k * down), k * r, Paint()..color = front);
        }
    }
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
  bool shouldRepaint(FacePainter o) => o.face != face || o.front != front || o.back != back || o.mood != mood;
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
  static final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 300, ratio: .36);
  late final _a = AnimationController.unbounded(vsync: this, value: 1);
  bool _begun = false;

  /// What is already there is pushed in and comes back, from wherever it is by
  /// now. Setting it to a smaller size at once would be seen as a jump.
  void _go({bool appears = false}) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (appears) _a.value = widget.from;
    final push = appears ? 0.0 : min(_a.isAnimating ? _a.velocity : 0.0, (widget.from - 1) * 22);
    unawaited(_a.animateWith(SpringSimulation(_spring, _a.value, 1, push, snapToEnd: true)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_begun && widget.first) _go(appears: true);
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
  Widget build(BuildContext context) => ScaleTransition(scale: _a, child: widget.child);
}

/// Can be pulled aside to do something. It follows the finger, gets heavier once
/// far enough, and springs back when let go.
class Pull extends StatefulWidget {
  const Pull({super.key, this.onRight, this.onLeft, this.reach = 52, required this.under, required this.child});
  final VoidCallback? onRight, onLeft;

  /// How far it has to be pulled.
  final double reach;

  /// What shows behind it: whether it was pulled to the right, and how much of
  /// the way it has come.
  final Widget Function(BuildContext, bool right, double far) under;
  final Widget child;
  @override
  State<Pull> createState() => _PullState();
}

class _PullState extends State<Pull> with SingleTickerProviderStateMixin {
  static const _heavy = .3;
  late final _at = AnimationController.unbounded(vsync: this, value: 0);
  double _finger = 0;
  bool _right = true;
  bool _ready = false;

  double _held(double f) => f.abs() <= widget.reach ? f : f.sign * (widget.reach + (f.abs() - widget.reach) * _heavy);

  void _start(DragStartDetails _) {
    _at.stop();
    final v = _at.value;
    _finger = v.abs() <= widget.reach ? v : v.sign * (widget.reach + (v.abs() - widget.reach) / _heavy);
    _ready = false;
  }

  void _move(DragUpdateDetails d) {
    _finger = (_finger + d.delta.dx).clamp(widget.onLeft == null ? 0 : double.negativeInfinity, widget.onRight == null ? 0 : double.infinity);
    if (_finger != 0) _right = _finger > 0;
    _at.value = _held(_finger);
    final ready = _finger.abs() >= widget.reach;
    if (ready && !_ready) unawaited(HapticFeedback.selectionClick());
    _ready = ready;
  }

  void _drop([double speed = 0]) {
    final right = _finger > 0;
    final flung = _finger.abs() > widget.reach * .4 && speed.abs() > 700 && (speed > 0) == right;
    final act = _ready || flung ? (right ? widget.onRight : widget.onLeft) : null;
    _finger = 0;
    _ready = false;
    if (MediaQuery.disableAnimationsOf(context)) {
      _at.value = 0;
    } else {
      unawaited(_at.animateWith(SpringSimulation(release, _at.value, 0, (speed * _heavy).clamp(-600, 600), snapToEnd: true)));
    }
    act?.call();
  }

  void _cancel() {
    _ready = false;
    _finger = 0;
    if (_at.value != 0) _drop();
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final can = widget.onRight != null || widget.onLeft != null;
    return GestureDetector(
      // The same can be done from the menu, which screen readers use.
      excludeFromSemantics: true,
      onHorizontalDragStart: can ? _start : null, onHorizontalDragUpdate: can ? _move : null, //
      onHorizontalDragEnd: can ? (d) => _drop(d.velocity.pixelsPerSecond.dx) : null, onHorizontalDragCancel: can ? _cancel : null,
      child: AnimatedBuilder(
        animation: _at, child: widget.child, //
        builder: (c, child) => Stack(fit: StackFit.passthrough, children: [
          Positioned.fill(// Bouncing past its place does not show the other side.
              child: _at.value == 0 || _at.value > 0 != _right ? const SizedBox.shrink() : widget.under(c, _right, _at.value.abs() / widget.reach)),
          Transform.translate(offset: Offset(_at.value, 0), child: child),
        ]),
      ),
    );
  }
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
