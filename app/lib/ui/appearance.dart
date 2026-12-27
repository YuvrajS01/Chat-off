import 'dart:math';
import 'dart:ui' show PointMode;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'reveal.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is drawn behind messages.
enum Backdrop {
  doodles('Doodles'),
  dots('Dots'),
  grid('Grid'),
  plain('Plain');

  const Backdrop(this.label);
  final String label;
}

/// The page colour of a chat with the chosen pattern on it. The pattern stays
/// put while messages scroll over it, and is not drawn again for that.
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
    Positioned.fill(
      child: ValueListenableBuilder(
        valueListenable: App.i.backdrop,
        builder: (c, b, _) => b == Backdrop.plain ? const SizedBox.shrink() : RepaintBoundary(child: CustomPaint(painter: _Pattern(b, Tone.of(c).ink.withValues(alpha: switch (b) { Backdrop.dots => .13, Backdrop.doodles => .06, _ => .05 })))),
      ),
    ),
    child,
  ]);
}

class _Pattern extends CustomPainter {
  const _Pattern(this.kind, this.color);
  final Backdrop kind;
  final Color color;

  /// Small line drawings, each about 24 across and around its own middle.
  static final _doodles = [
    // A speech bubble, a heart, a star, a squiggle, a ring, a kite, a sun, a cup.
    Path()..addRRect(RRect.fromRectAndCorners(const Rect.fromLTWH(-10, -10, 20, 18), topLeft: const Radius.circular(9), topRight: const Radius.circular(9), bottomRight: const Radius.circular(9), bottomLeft: const Radius.circular(2))),
    Path()..moveTo(0, 9)..cubicTo(-14, -1, -9, -12, 0, -5)..cubicTo(9, -12, 14, -1, 0, 9),
    () {
      final p = Path();
      for (var i = 0; i < 10; i++) {
        final a = -pi / 2 + i * pi / 5, r = i.isEven ? 10.0 : 4.6;
        i == 0 ? p.moveTo(cos(a) * r, sin(a) * r) : p.lineTo(cos(a) * r, sin(a) * r);
      }
      return p..close();
    }(),
    Path()..moveTo(-12, 0)..quadraticBezierTo(-8, -8, -4, 0)..quadraticBezierTo(0, 8, 4, 0)..quadraticBezierTo(8, -8, 12, 0),
    Path()..addOval(const Rect.fromLTWH(-6, -6, 12, 12)),
    Path()..moveTo(-11, 1)..lineTo(11, -9)..lineTo(3, 10)..lineTo(-1, 3)..close()..moveTo(-1, 3)..lineTo(11, -9),
    () {
      final p = Path()..addOval(const Rect.fromLTWH(-4.5, -4.5, 9, 9));
      for (var i = 0; i < 8; i++) {
        final d = Offset(cos(i * pi / 4), sin(i * pi / 4));
        p..moveTo(d.dx * 8, d.dy * 8)..lineTo(d.dx * 11, d.dy * 11);
      }
      return p;
    }(),
    Path()..moveTo(-9, -5)..lineTo(-7, 8)..lineTo(4, 8)..lineTo(6, -5)..close()..moveTo(6, -2)..quadraticBezierTo(13, 0, 5, 5),
  ];

  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..color = color;
    c.clipRect(Offset.zero & s);
    switch (kind) {
      case Backdrop.plain:
        return;
      case Backdrop.doodles:
        p
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        const step = 62.0;
        for (var j = 0; j * step < s.height + step; j++) {
          for (var i = 0; i * step < s.width + step; i++) {
            final n = i * 5 + j * 3;
            c
              ..save()
              ..translate((i + (j.isOdd ? .5 : 0)) * step + 14, j * step + 26 + (i % 3) * 7)
              ..rotate((n * 7 % 9 - 4) * .11)
              ..drawPath(_doodles[n % _doodles.length], p)
              ..restore();
          }
        }
      case Backdrop.dots:
        const step = 22.0;
        c.drawPoints(PointMode.points, [for (var y = step / 2; y < s.height; y += step) for (var x = step / 2; x < s.width; x += step) Offset(x, y)], p..strokeWidth = 2..strokeCap = StrokeCap.round);
      case Backdrop.grid:
        const step = 32.0;
        for (var x = step; x < s.width; x += step) {
          c.drawRect(Rect.fromLTWH(x, 0, 1, s.height), p);
        }
        for (var y = step; y < s.height; y += step) {
          c.drawRect(Rect.fromLTWH(0, y, s.width, 1), p);
        }
    }
  }

  @override
  bool shouldRepaint(_Pattern o) => o.kind != kind || o.color != color;
}

/// The top of someone's page: their picture on a banner in their own tint.
class ProfileTop extends StatelessWidget {
  const ProfileTop(this.id, {super.key, required this.child, this.group = false});
  final String id;
  final bool group;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), tint = t.tint(id);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Stack(alignment: Alignment.bottomCenter, children: [
        Positioned.fill(
          bottom: 48,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: RepaintBoundary(
              child: ColoredBox(
                color: tint.back.withValues(alpha: t.dark ? .55 : .6),
                child: CustomPaint(painter: _Pattern(Backdrop.doodles, tint.front.withValues(alpha: t.dark ? .16 : .13))),
              ),
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.only(top: 64), padding: const EdgeInsets.all(4), //
          decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(group ? 29 : 60)),
          child: child,
        ),
      ]),
    );
  }
}

class Appearance extends StatelessWidget {
  const Appearance({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.themeMode, App.i.accent, App.i.textSize, App.i.backdrop, App.i.faces, App.i.contrast, App.i.still]),
    builder: (c, _) {
      final a = App.i, t = Tone.of(c), x = Theme.of(c).textTheme, accent = a.accent.value, at = App.textSizes.indexOf(a.textSize.value);
      return Panel(title: 'Appearance', children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 24), child: ExcludeSemantics(child: _Preview())),
        Group(title: 'Theme', children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: _Choice(
              const [(ThemeMode.system, LucideIcons.monitor, 'Device'), (ThemeMode.light, LucideIcons.sun, 'Light'), (ThemeMode.dark, LucideIcons.moon, 'Dark')],
              now: a.themeMode.value, onPick: (v) => v == a.themeMode.value ? null : Reveal.change(() => a.setThemeMode(v)), //
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 4, runSpacing: 4, alignment: WrapAlignment.spaceBetween, children: [
              for (final k in Accent.values)
                Semantics(
                  button: true, selected: k == accent, label: '${k.label} accent', excludeSemantics: true, onTap: () => k == accent ? null : Reveal.change(() => a.setAccent(k)), //
                  child: Tooltip(
                    message: k.label,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => k == accent ? null : Reveal.change(() => a.setAccent(k)),
                      child: Container(
                        width: 40, height: 40, padding: const EdgeInsets.all(5), //
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: k == accent ? t.ink : Colors.transparent, width: 2)),
                        child: DecoratedBox(
                          decoration: BoxDecoration(shape: BoxShape.circle, color: k == Accent.neutral ? t.quiet : k.fill),
                          child: k == accent ? const Icon(LucideIcons.check, size: 15, color: Colors.white) : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
        Group(title: 'Text size', note: 'Added to the text size your device is set to.', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(children: [
              Text('A', textScaler: TextScaler.noScaling, style: x.labelMedium),
              Expanded(
                child: SizedBox(
                  height: 48,
                  // A slider lays an empty sheet over the nearest overlay. Its own
                  // small one keeps that off the page, where screen readers trip on it.
                  child: Overlay.wrap(
                    child: Slider(
                      value: at.toDouble(), max: App.textSizes.length - 1, divisions: App.textSizes.length - 1, //
                      semanticFormatterCallback: (v) => '${(App.textSizes[v.round()] * 100).round()} percent',
                      onChanged: (v) => a.setTextSize(App.textSizes[v.round()]),
                    ),
                  ),
                ),
              ),
              Text('A', textScaler: TextScaler.noScaling, style: x.titleLarge!.copyWith(fontSize: 21)),
            ]),
          ),
        ]),
        Group(title: 'Easier to see', children: [
          SwitchListTile(secondary: const Icon(LucideIcons.contrast, size: 18), title: const Text('High contrast'), subtitle: const Text('Darker text and clearer lines'), value: a.contrast.value, onChanged: (v) => Reveal.change(() => a.setContrast(v))),
          SwitchListTile(secondary: const Icon(LucideIcons.wind, size: 18), title: const Text('Less motion'), subtitle: const Text('Leaves out animations'), value: a.still.value, onChanged: a.setStill),
        ]),
        Group(title: 'People without a photo', children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: _Choice(const [(true, LucideIcons.smile, 'Faces'), (false, LucideIcons.type, 'Letters')], now: a.faces.value, onPick: a.setFaces),
          ),
        ]),
        Group(title: 'Chat background', children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: _Choice(
              [for (final b in Backdrop.values) (b, null, b.label)],
              now: a.backdrop.value, onPick: a.setBackdrop, //
            ),
          ),
        ]),
      ]);
    },
  );
}

/// One of a few, side by side.
class _Choice<T> extends StatelessWidget {
  const _Choice(this.all, {required this.now, required this.onPick});
  final List<(T, IconData?, String)> all;
  final T now;
  final void Function(T) onPick;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        for (final (v, icon, label) in all)
          Expanded(
            child: Semantics(
              button: true, selected: now == v, label: label, excludeSemantics: true, onTap: () => onPick(v), //
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onPick(v),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36), padding: const EdgeInsets.symmetric(vertical: 6), //
                  decoration: now == v ? BoxDecoration(color: t.dark ? const Color(0xFF3A3A3A) : t.paper, borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 3, offset: Offset(0, 1))]) : null,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    if (icon != null) Padding(padding: const EdgeInsets.only(right: 7), child: Icon(icon, size: 16, color: now == v ? t.ink : t.quiet)),
                    Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: x.labelMedium!.copyWith(color: now == v ? t.ink : t.quiet))),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A few messages that follow every choice below them.
class _Preview extends StatelessWidget {
  const _Preview();
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    Widget say(String s, {bool mine = false}) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), //
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(color: mine ? t.mine : t.fill, borderRadius: BorderRadius.circular(14)),
        child: Text(s, style: x.bodyLarge!.copyWith(color: mine ? t.onMine : t.ink, height: 1.45)),
      ),
    );
    return Container(
      clipBehavior: Clip.antiAlias, //
      decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(12)),
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: t.line)),
      child: ChatBackdrop(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            say('Did you find the tent?'), say('Yes, it was in the garage', mine: true), //
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [const Avatar('Asha', size: 30), const SizedBox(width: 8), Flexible(child: say('Then we leave at nine'))]),
          ]),
        ),
      ),
    );
  }
}
