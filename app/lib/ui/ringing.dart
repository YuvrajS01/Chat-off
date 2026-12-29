import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/tones.dart';
import 'dock.dart' show callGreen;
import 'glass.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the face of a call is up to.
enum Being {
  /// We call, but their phone does not ring yet.
  asleep(3.2),

  /// It rings there. In time with [Tones.dial].
  awake(12, 3),

  /// Busy with somebody else.
  thinking(4),

  /// They call us. In time with [Tones.ring].
  calling(13.6, 3),

  /// Picked up a moment ago.
  glad(1.4),

  /// Talking. Now it is about the voice.
  calm(4);

  const Being(this.seconds, [this.breaths = 1]);
  final double seconds;

  /// How often it looks about, and sends out waves, in that time.
  final int breaths;

  /// When it jumps: with every note of the melody, not with those below it.
  static final _hops = <Being, List<double>>{
    awake: [for (final (at, _, loud) in Tones.dial.notes) if (loud >= .5) at],
    calling: [for (final (at, high, _) in Tones.ring.notes) if (high > 700) at],
    glad: const [0, .3],
  };
  List<double> get hops => _hops[this] ?? const [];

  int? get mood => switch (this) { asleep => 6, awake => 0, thinking => 10, calling => 1, glad => 0, calm => null };

  /// Whether what goes with a mood is drawn too. Laughing until you cry is not
  /// what a phone call is about.
  bool get signs => this == asleep || this == thinking;
  bool get moves => this != calm && this != thinking;
}

/// The colours behind a call: those of whoever it is with. Nothing in it moves,
/// so it costs nothing while the call goes on.
class CallGlow extends StatelessWidget {
  const CallGlow(this.id, {super.key, this.soft = false});
  final String id;

  /// Steps back once people talk.
  final bool soft;

  /// How far each light reaches, for a width of one.
  static const _near = 1.3, _far = 1.1;

  /// Dark enough for white text all the way round.
  static ({Color near, Color far}) of(String id) {
    final own = Tone.hueOf(id), warm = own > 20 && own < 60, h = warm ? own * .75 : own; // Dark yellow is mud, dark orange is not.
    return (near: HSLColor.fromAHSL(1, h, warm ? .72 : .55, .27).toColor(), far: HSLColor.fromAHSL(1, (h + 34) % 360, .5, .17).toColor());
  }

  @override
  Widget build(BuildContext context) {
    final plain = App.i.contrast.value || MediaQuery.highContrastOf(context), photo = plain ? null : App.i.engine.photo(id), c = of(id);
    const base = Color(0xFF121212);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ColoredBox(
          color: plain ? Colors.black : base,
          child: plain
              ? const SizedBox.expand()
              : AnimatedOpacity(
                  opacity: soft ? .55 : 1, duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700), //
                  child: Stack(fit: StackFit.expand, children: [
                    // A handful of its points, drawn large, is a blur that needs no work.
                    if (photo != null) Image.memory(photo, fit: BoxFit.cover, cacheWidth: 14, filterQuality: FilterQuality.high, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                    if (photo != null) const ColoredBox(color: Color(0xA3000000))
                    else ...[
                      DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(.9, 1.1), radius: _far, colors: [c.far, c.far.withValues(alpha: 0)]))),
                      DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(-.25, -.5), radius: _near, colors: [c.near, c.near.withValues(alpha: 0)]))),
                    ],
                  ]),
                ),
        ),
      ),
    );
  }
}

/// Goes from 0 to 1 again and again, no more than about 60 times a second. A
/// phone rings for a while, and drawing it at the full pace of a fast screen
/// keeps the processor busy for a difference nobody sees.
class Unhurried extends ValueNotifier<double> {
  Unhurried() : super(0);

  /// Longer than one step of a fast screen and shorter than two, so that every
  /// other step is used and the pace stays even.
  static const _pause = Duration(milliseconds: 10);
  Duration? _round, _from;
  Timer? _next;
  int? _asked;
  bool get isRunning => _round != null;

  void repeat(Duration round) {
    stop();
    _round = round;
    _ask();
  }

  void stop() {
    _next?.cancel();
    if (_asked case final id?) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _next = _asked = _round = _from = null;
  }

  void _ask() => _asked = SchedulerBinding.instance.scheduleFrameCallback(_step);

  void _step(Duration at) {
    _asked = null;
    final all = _round!.inMicroseconds, gone = at - (_from ??= at);
    _next = Timer(_pause, _ask);
    value = gone.inMicroseconds % all / all;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// Whoever the call is with, large and alive. It sleeps until their phone rings,
/// jumps in time with the tune, and is glad when somebody answers.
class CallFace extends StatefulWidget {
  const CallFace(this.name, {super.key, required this.id, required this.group, required this.being, required this.size});
  final String name, id;
  final bool group;
  final Being being;
  final double size;
  @override
  State<CallFace> createState() => _CallFaceState();
}

class _CallFaceState extends State<CallFace> {
  final _a = Unhurried();
  Timer? _startled;
  int _n = 0;

  void _run() {
    final b = widget.being;
    if (b.moves && !MediaQuery.disableAnimationsOf(context) && TickerMode.valuesOf(context).enabled) {
      _a.repeat(Duration(milliseconds: (b.seconds * 1000).round()));
    } else {
      _a
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_a.isRunning || MediaQuery.disableAnimationsOf(context) || !TickerMode.valuesOf(context).enabled) _run();
  }

  @override
  void didUpdateWidget(CallFace old) {
    super.didUpdateWidget(old);
    if (old.being == widget.being) return;
    _n++;
    _startled?.cancel();
    // Woken by the phone, which takes a moment to understand.
    _startled = old.being == Being.asleep && widget.being == Being.awake ? Timer(const Duration(milliseconds: 800), () => mounted ? setState(() => _startled = null) : null) : null;
    _a.value = 0;
    _run();
  }

  @override
  void dispose() {
    _startled?.cancel();
    _a.dispose();
    super.dispose();
  }

  Widget _face(({Color back, Color front}) tint) {
    final id = widget.id.isEmpty ? widget.name : widget.id, own = faceOf(id), b = widget.being;
    final mood = _startled != null ? 3 : b.mood, base = mood == null ? own : inMood(own, mood);
    return AnimatedBuilder(
      animation: _a,
      builder: (_, _) {
        final v = _a.value * b.breaths % 1;
        // Looks about while it waits, and blinks.
        final side = b == Being.awake && _startled == null ? sin(v * 2 * pi) * .035 : base.side;
        final eyes = b == Being.awake && _startled == null && v > .9 && v < .935 ? 7 : base.eyes;
        return CustomPaint(size: Size.square(widget.size), painter: FacePainter.of((eyes: eyes, mouth: base.mouth, blush: base.blush || b == Being.glad, extra: base.extra, side: side, tilt: base.tilt), tint.front, tint.back, mood: b.signs && mood != null ? mood : -1));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tint = Tone.forCalls(widget.id.isEmpty ? widget.name : widget.id), b = widget.being;
    final drawn = !widget.group && App.i.faces.value && App.i.engine.photo(widget.id) == null;
    final still = drawn
        ? DecoratedBox(decoration: BoxDecoration(color: tint.back, shape: BoxShape.circle), child: _face(tint))
        // In light colours, which stand out here.
        : Theme(data: buildTheme(Brightness.light, App.i.accent.value), child: Avatar(widget.name, id: widget.id, size: widget.size, group: widget.group));
    return ExcludeSemantics(
      child: CustomPaint(
        painter: _Waves(_a, b, widget.group, tint.back),
        child: Spring(
          on: _n, from: .86,
          child: AnimatedBuilder(
            animation: _a, child: RepaintBoundary(child: still), //
            builder: (_, child) {
              final (up, wide) = leap(b, _a.value);
              return Transform.translate(offset: Offset(0, -up * widget.size * .09), child: Transform.scale(scaleX: 1 + wide, scaleY: 1 - wide, alignment: Alignment.bottomCenter, child: child));
            },
          ),
        ),
      ),
    );
  }
}

/// How high a face is at [v] of its round, and how much it gives.
@visibleForTesting
(double, double) leap(Being b, double v) {
  if (v == 0) return (0, 0);
  // Deep breaths.
  if (b == Being.asleep) return (0, -sin(v * 2 * pi) * .012);
  final t = v * b.seconds;
  var up = 0.0, wide = 0.0;
  var before = -1.0;
  for (final h in b.hops) {
    // Highest where a phrase begins.
    final high = h - before > .5 ? 1 : .7;
    before = h;
    final u = (t - h) / .3;
    if (u > 0 && u < 1) up = max(up, sin(u * pi) * high);
    if (u > 1 && u < 1.5) wide = max(wide, sin((u - 1) * 2 * pi) * .035);
  }
  return (up, up > .05 ? 0 : wide);
}

/// Rings that spread from the face, as sound does.
class _Waves extends CustomPainter {
  _Waves(this.a, this.being, this.group, this.color) : super(repaint: a);
  final ValueListenable<double> a;
  final Being being;
  final bool group;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    if (a.value == 0 || !const {Being.awake, Being.calling, Being.glad}.contains(being)) return;
    for (final d in const [0.0, 1 / 3, 2 / 3]) {
      final v = (a.value * being.breaths + d) % 1, grow = s.width * .42 * Curves.easeOut.transform(v);
      c.drawRRect(
        RRect.fromRectAndRadius((Offset.zero & s).inflate(grow), Radius.circular((group ? s.width * .26 : s.width / 2) + grow)),
        Paint()..color = color.withValues(alpha: .16 * (1 - v) * min(1, v * 8)),
      );
    }
  }

  @override
  bool shouldRepaint(_Waves o) => o.being != being || o.color != color;
}

/// One of two answers beside each other, wide enough to hit without looking.
class WideKey extends StatelessWidget {
  const WideKey({super.key, required this.icon, required this.label, required this.color, required this.onTap});
  final Widget icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Squish(
      to: .96,
      child: FilledButton(
        onPressed: () {
          feel();
          onTap();
        },
        style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white, minimumSize: const Size(0, 64), padding: const EdgeInsets.symmetric(horizontal: s12), shape: const StadiumBorder()),
        // Side by side for as long as there is room, then smaller.
        child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(width: s8), Text(label, style: Theme.of(context).textTheme.titleMedium!.copyWith(color: Colors.white, fontWeight: FontWeight.w600))])),
      ),
    ),
  );
}

/// The two answers to a call that rings.
class AnswerKeys extends StatefulWidget {
  const AnswerKeys({super.key});
  @override
  State<AnswerKeys> createState() => _AnswerKeysState();
}

class _AnswerKeysState extends State<AnswerKeys> {
  final _a = Unhurried();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.valuesOf(context).enabled) {
      _a
        ..stop()
        ..value = 0;
    } else if (!_a.isRunning) {
      _a.repeat(const Duration(milliseconds: 2100));
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = App.i.calls;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Glass(
        child: Padding(
          padding: const EdgeInsets.all(s8),
          child: Row(spacing: s8, children: [
            WideKey(icon: const Icon(LucideIcons.phoneOff, size: i24), label: 'Decline', color: Tone.night.stop, onTap: c.decline),
            WideKey(
              icon: AnimatedBuilder(
                animation: _a, child: Icon(c.video ? LucideIcons.video : LucideIcons.phone, size: i24), //
                builder: (_, child) {
                  final v = _a.value;
                  return Transform.rotate(angle: v < .45 ? sin(v / .45 * pi * 6) * .22 * (1 - v / .45) : 0, child: child);
                },
              ),
              label: 'Answer', color: callGreen, onTap: c.accept,
            ),
          ]),
        ),
      ),
    );
  }
}
