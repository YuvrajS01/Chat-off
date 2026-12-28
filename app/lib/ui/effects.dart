import 'dart:math';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/games.dart' show effects;
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

const _icons = {'confetti': LucideIcons.partyPopper, 'hearts': LucideIcons.heart, 'balloons': LucideIcons.balloon, 'faces': LucideIcons.smile, 'nudge': LucideIcons.vibrate};

/// How to send a message: with an effect, or 'quiet' or 'capsule'.
Future<String?> pickEffect(BuildContext c) => pickOne(c, [
  for (final k in effects.keys) Pick(_icons[k]!, k == 'nudge' ? 'Nudge' : '${k[0].toUpperCase()}${k.substring(1)}', k), //
  const Pick(LucideIcons.bellOff, 'Quietly, without a notification', 'quiet'),
  const Pick(LucideIcons.hourglass, 'As a time capsule', 'capsule'),
], header: (c) => Padding(padding: EdgeInsets.fromLTRB(isDense(c) ? s16 : s24, isDense(c) ? s8 : 0, s16, s8), child: Text('Send with', style: Theme.of(c).textTheme.labelLarge)));

OverlayEntry? _now;

/// Something flies over the page for two or three seconds. One at a time, with
/// a fixed number of pieces, whatever arrives. Nothing when the device asks for
/// less motion.
void celebrate(BuildContext c, String kind) {
  if (_now != null || !c.mounted || MediaQuery.disableAnimationsOf(c)) return;
  final over = Overlay.maybeOf(c, rootOverlay: true), t = Tone.of(c);
  if (over == null) return;
  late final OverlayEntry e;
  e = _now = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: _Party(kind, t, () {
            if (_now == e) _now = null;
            e.remove();
          }),
        ),
      ),
    ),
  );
  over.insert(e);
}

class _Party extends StatefulWidget {
  const _Party(this.kind, this.tone, this.done);
  final String kind;
  final Tone tone;
  final VoidCallback done;
  @override
  State<_Party> createState() => _PartyState();
}

/// One piece: where across it is, when it starts, and what sets it apart.
typedef _Bit = ({double x, double wait, double size, double sway, double spin, int n});

class _PartyState extends State<_Party> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
  late final _bits = () {
    final r = Random(), many = switch (widget.kind) { 'confetti' => 90, 'hearts' => 26, 'balloons' => 14, _ => 11 };
    // Spread evenly, then moved a little, so there are no gaps.
    return <_Bit>[
      for (var i = 0; i < many; i++)
        (x: (i + r.nextDouble()) / many, wait: r.nextDouble(), size: .7 + r.nextDouble() * .6, sway: r.nextDouble() * 2 - 1, spin: r.nextDouble() * 2 - 1, n: r.nextInt(1 << 20)),
    ]..shuffle(r);
  }();

  @override
  void initState() {
    super.initState();
    _a.forward().whenComplete(widget.done);
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _PartyPainter(_a, widget.kind, _bits, widget.tone)));
}

class _PartyPainter extends CustomPainter {
  _PartyPainter(this.a, this.kind, this.bits, this.t) : super(repaint: a);
  final Animation<double> a;
  final String kind;
  final List<_Bit> bits;
  final Tone t;

  static const _colors = [Color(0xFF2563EB), Color(0xFF8B5CF6), Color(0xFFE5486D), Color(0xFFF97316), Color(0xFFF2B632), Color(0xFF22A559), Color(0xFF14B8A6)];
  static final _heart = Path()..moveTo(0, 9)..cubicTo(-14, -1, -9, -12, 0, -5)..cubicTo(9, -12, 14, -1, 0, 9);

  @override
  void paint(Canvas c, Size s) {
    final v = a.value;
    for (final b in bits) {
      final color = _colors[b.n % _colors.length], p = Paint()..color = color;
      // Its own share of the time, so they do not all move as one.
      final u = ((v - b.wait * .35) / .65).clamp(0.0, 1.0);
      if (u <= 0 || u >= 1) continue;
      c.save();
      switch (kind) {
        case 'confetti':
          c
            ..translate(b.x * s.width + sin(u * 7 + b.sway * 3) * 22, -20 + (s.height + 40) * (u * .55 + u * u * .45))
            ..rotate(b.spin * u * 9)
            // Turning over, seen from the front.
            ..scale(1, cos(u * 16 * b.size + b.sway * 3));
          b.n % 5 == 0 ? c.drawCircle(Offset.zero, 4.5 * b.size, p) : c.drawRect(Rect.fromCenter(center: Offset.zero, width: 8 * b.size, height: 13 * b.size), p);
        case 'hearts':
          final k = (u < .15 ? u / .15 : (u > .8 ? (1 - u) / .2 : 1.0)) * b.size * 1.7;
          c
            ..translate(b.x * s.width + sin(u * 5 + b.sway * 3) * 26, s.height * (1.02 - u * (.75 + b.size * .25)))
            ..rotate(sin(u * 6 + b.sway * 3) * .25)
            ..scale(k)
            ..drawPath(_heart, Paint()..color = const [Color(0xFFE5486D), Color(0xFFF27A93), Color(0xFFC92A52)][b.n % 3]);
        case 'balloons':
          final w = 46 * b.size, h = w * 1.2;
          c
            ..translate(b.x * s.width + sin(u * 4 + b.sway * 3) * 18, s.height + h - (s.height + h * 3.4) * u)
            ..rotate(sin(u * 4 + b.sway * 3) * .1)
            ..drawPath(Path()..moveTo(0, h / 2 + 5)..quadraticBezierTo(8 * b.sway, h * .85, 0, h * 1.25), Paint()..color = t.quiet..style = PaintingStyle.stroke..strokeWidth = 1.2)
            ..drawPath(Path()..moveTo(-5, h / 2 + 7)..lineTo(5, h / 2 + 7)..lineTo(0, h / 2 - 3)..close(), p)
            ..drawOval(Rect.fromCenter(center: Offset.zero, width: w, height: h), p)
            ..drawOval(Rect.fromCenter(center: Offset(-w * .2, -h * .22), width: w * .14, height: h * .2), Paint()..color = const Color(0x66FFFFFF));
        default:
          // They jump up from below, look around and drop out again.
          final d = 58 * b.size, tint = t.tint('${b.n}'), up = 4 * u * (1 - u) * s.height * (.3 + b.size * .35);
          c
            ..translate(b.x * s.width + b.sway * 50 * u, s.height + d - up)
            ..rotate(b.spin * (u - .5) * 1.6)
            ..translate(-d / 2, -d / 2)
            ..drawCircle(Offset(d / 2, d / 2), d / 2 + 2, Paint()..color = t.paper)
            ..drawCircle(Offset(d / 2, d / 2), d / 2, Paint()..color = tint.back);
          final f = faceOf('${b.n}'), wears = Extra.values[b.n ~/ 7 % Extra.values.length];
          FacePainter.of((eyes: f.eyes, mouth: f.mouth, blush: f.blush, extra: wears, side: f.side, tilt: f.tilt), tint.front, tint.back).paint(c, Size(d, d));
      }
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_PartyPainter o) => false;
}
