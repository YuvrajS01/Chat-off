import 'dart:math';
import 'dart:ui' show PointMode;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'photo.dart';
import 'reveal.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is drawn behind messages.
enum Backdrop {
  doodles('Doodles'),
  space('Space'),
  snacks('Snacks'),
  sea('Sea'),
  dots('Dots'),
  grid('Grid'),
  plain('Plain'),
  photo('Your photo');

  const Backdrop(this.label);
  final String label;
}

/// The page colour of a chat with the chosen pattern on it. The pattern stays
/// put while messages scroll over it, and is not drawn again for that.
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, this.chat, required this.child});

  /// Whose own background to use, if it has one.
  final String? chat;
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
    Positioned.fill(
      child: ListenableBuilder(
        listenable: Listenable.merge([App.i.backdrop, App.i.looks]),
        builder: (c, _) {
          final own = App.i.looks.value[chat]?.backdrop, b = own ?? App.i.backdrop.value;
          if (b == Backdrop.photo) return Behind(own == null ? '' : chat!);
          return b == Backdrop.plain ? const SizedBox.shrink() : RepaintBoundary(child: CustomPaint(painter: _Pattern(b, Tone.of(c).ink.withValues(alpha: switch (b) { Backdrop.dots => .13, Backdrop.grid => .05, _ => .06 }))));
        },
      ),
    ),
    child,
  ]);
}

/// A photo of our own, faded into the page so that everything on it can be read.
class Behind extends StatelessWidget {
  const Behind(this.chat, {super.key, this.fade = true});

  /// Whose, or empty for all chats without one.
  final String chat;
  final bool fade;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return ValueListenableBuilder(valueListenable: App.i.behindSet, builder: (_, _, _) => FutureBuilder(
      future: App.i.behind(chat),
      builder: (c, s) => s.data == null
          ? const SizedBox.shrink()
          : RepaintBoundary(
              child: ExcludeSemantics(
                child: Image.memory(
                  s.data!, fit: BoxFit.cover, width: double.infinity, height: double.infinity, gaplessPlayback: true, filterQuality: FilterQuality.medium, //
                  color: fade ? t.paper.withValues(alpha: App.i.contrast.value ? .85 : .7) : null, colorBlendMode: fade ? BlendMode.srcOver : null,
                ),
              ),
            ),
    ));
  }
}

class _Pattern extends CustomPainter {
  const _Pattern(this.kind, this.color, {this.small = false});

  /// Half as large, to show more of it in a small space.
  final bool small;
  final Backdrop kind;
  final Color color;

  /// Small line drawings, each about 24 across and around its own middle.
  static Path _poly(List<(double, double)> p, {bool close = true}) => Path()..addPolygon([for (final (x, y) in p) Offset(x, y)], close);
  static Path _ring(double x, double y, double r) => Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: r));
  static final _sets = {
    Backdrop.doodles: _doodles,
    // A ringed planet, a moon, a rocket, a sparkle, a comet, a saucer, stars.
    Backdrop.space: [
      _ring(0, 0, 7)..moveTo(-6, 4)..cubicTo(-18, 10, -10, 8, 0, 2)..cubicTo(14, -6, 16, -10, 6, -5),
      Path()..moveTo(4, -10)..arcToPoint(const Offset(4, 10), radius: const Radius.circular(10), largeArc: true, clockwise: false)..arcToPoint(const Offset(4, -10), radius: const Radius.circular(12)),
      Path()..moveTo(0, -12)..quadraticBezierTo(7, -5, 5, 6)..lineTo(-5, 6)..quadraticBezierTo(-7, -5, 0, -12)..moveTo(-5, 1)..lineTo(-9, 8)..lineTo(-4, 6)..moveTo(5, 1)..lineTo(9, 8)..lineTo(4, 6)..moveTo(-2, 9)..lineTo(-2, 11)..moveTo(2, 9)..lineTo(2, 12)..addOval(const Rect.fromLTWH(-2, -5, 4, 4)),
      Path()..moveTo(0, -10)..quadraticBezierTo(1, -1, 10, 0)..quadraticBezierTo(1, 1, 0, 10)..quadraticBezierTo(-1, 1, -10, 0)..quadraticBezierTo(-1, -1, 0, -10),
      _ring(6, 6, 4)..moveTo(2, 4)..lineTo(-9, -4)..moveTo(4, 1)..lineTo(-3, -9)..moveTo(1, 0)..lineTo(-6, -7),
      Path()..addOval(const Rect.fromLTWH(-12, -1, 24, 8))..moveTo(-6, 0)..cubicTo(-6, -11, 6, -11, 6, 0)..moveTo(-6, 9)..lineTo(-8, 12)..moveTo(6, 9)..lineTo(8, 12),
      _ring(-6, -4, 1.5)..addPath(_ring(5, 2, 2.2), Offset.zero)..addPath(_ring(-2, 8, 1.2), Offset.zero),
    ],
    // Pizza, a doughnut, an ice cream, cherries, a cup, a boiled sweet, a cookie.
    Backdrop.snacks: [
      Path()..moveTo(0, 11)..lineTo(-9, -6)..quadraticBezierTo(0, -12, 9, -6)..close()..moveTo(-7.5, -3)..quadraticBezierTo(0, -8, 7.5, -3)..addOval(const Rect.fromLTWH(-3, -2, 3, 3))..addOval(const Rect.fromLTWH(0, 3, 2.6, 2.6)),
      _ring(0, 0, 10)..addPath(_ring(0, 0, 3.4), Offset.zero)..moveTo(-6, -3)..lineTo(-5, -5)..moveTo(4, -6)..lineTo(6, -5)..moveTo(6, 3)..lineTo(5, 5)..moveTo(-5, 5)..lineTo(-3, 6.5),
      Path()..moveTo(-6, 0)..lineTo(0, 12)..lineTo(6, 0)..moveTo(-7, 0)..lineTo(7, 0)..moveTo(-6, 0)..cubicTo(-9, -12, 9, -12, 6, 0),
      _ring(-5, 6, 4.4)..addPath(_ring(5, 7, 4.4), Offset.zero)..moveTo(-5, 1.6)..quadraticBezierTo(-3, -6, 4, -10)..quadraticBezierTo(4, -3, 5, 2.6)..moveTo(4, -10)..quadraticBezierTo(10, -11, 11, -6)..quadraticBezierTo(6, -5, 4, -10),
      Path()..moveTo(-9, -5)..lineTo(-7, 8)..lineTo(4, 8)..lineTo(6, -5)..close()..moveTo(6, -2)..quadraticBezierTo(13, 0, 5, 5)..moveTo(-4, -8)..quadraticBezierTo(-2, -10, -4, -12)..moveTo(1, -8)..quadraticBezierTo(3, -10, 1, -12),
      _ring(0, 0, 5.4)..moveTo(-5, -2)..lineTo(-11, -6)..lineTo(-11, 5)..lineTo(-5, 2)..moveTo(5, -2)..lineTo(11, -5)..lineTo(11, 6)..lineTo(5, 2)..moveTo(-2, -5)..quadraticBezierTo(2, 0, -1, 5),
      _ring(0, 0, 9)..addPath(_ring(-3, -3, 1.3), Offset.zero)..addPath(_ring(3, -1, 1.3), Offset.zero)..addPath(_ring(-1, 4, 1.3), Offset.zero),
    ],
    // A fish, waves, a boat, an anchor, bubbles, a shell, a whale's tail.
    Backdrop.sea: [
      Path()..moveTo(-10, 0)..quadraticBezierTo(-2, -9, 6, 0)..quadraticBezierTo(-2, 9, -10, 0)..moveTo(6, 0)..lineTo(12, -5)..lineTo(12, 5)..close()..addOval(const Rect.fromLTWH(-6.5, -2.5, 2, 2)),
      Path()..moveTo(-12, -3)..quadraticBezierTo(-8, -8, -4, -3)..quadraticBezierTo(0, 2, 4, -3)..quadraticBezierTo(8, -8, 12, -3)..moveTo(-12, 4)..quadraticBezierTo(-8, -1, -4, 4)..quadraticBezierTo(0, 9, 4, 4)..quadraticBezierTo(8, -1, 12, 4),
      _poly(const [(-11, 5), (11, 5), (7, 11), (-7, 11)])..addPath(_poly(const [(1, 3), (1, -12), (10, 3)]), Offset.zero)..addPath(_poly(const [(-2, 3), (-2, -7), (-8, 3)]), Offset.zero),
      _ring(0, -9, 2.4)..moveTo(0, -6.6)..lineTo(0, 10)..moveTo(-5, -3)..lineTo(5, -3)..moveTo(-9, 3)..quadraticBezierTo(-7, 10, 0, 10)..quadraticBezierTo(7, 10, 9, 3),
      _ring(-3, 4, 5)..addPath(_ring(5, -3, 3.2), Offset.zero)..addPath(_ring(-2, -7, 2), Offset.zero),
      Path()..moveTo(-3, 9)..cubicTo(-20, -4, -6, -12, 0, -10)..cubicTo(6, -12, 20, -4, 3, 9)..close()..moveTo(-1, 9)..lineTo(-5, -7)..moveTo(0, 9)..lineTo(0, -9)..moveTo(1, 9)..lineTo(5, -7),
      Path()..moveTo(-3, 11)..quadraticBezierTo(-1, 2, -3, 0)..cubicTo(-10, 1, -12, -4, -12, -9)..quadraticBezierTo(-4, -9, 0, -3)..quadraticBezierTo(4, -9, 12, -9)..cubicTo(12, -4, 10, 1, 3, 0)..quadraticBezierTo(1, 2, 3, 11),
    ],
  };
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
    if (small) {
      c.scale(.5);
      s = s * 2;
    }
    switch (kind) {
      case Backdrop.plain || Backdrop.photo:
        return;
      case Backdrop.doodles || Backdrop.space || Backdrop.snacks || Backdrop.sea:
        final all = _sets[kind]!;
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
              ..drawPath(all[n % all.length], p)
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
  bool shouldRepaint(_Pattern o) => o.kind != kind || o.color != color || o.small != small;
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
      padding: const EdgeInsets.symmetric(horizontal: s16),
      child: Stack(alignment: Alignment.bottomCenter, children: [
        Positioned.fill(
          bottom: 48,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(r16),
            child: RepaintBoundary(
              child: ColoredBox(
                color: tint.back.withValues(alpha: t.dark ? .55 : .6),
                child: CustomPaint(painter: _Pattern(Backdrop.doodles, tint.front.withValues(alpha: t.dark ? .16 : .13))),
              ),
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.only(top: s64), padding: const EdgeInsets.all(s4), //
          decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(group ? s32 : s64)),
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
    listenable: Listenable.merge([App.i.themeMode, App.i.accent, App.i.textSize, App.i.backdrop, App.i.faces, App.i.contrast, App.i.still, App.i.glass]),
    builder: (c, _) {
      final a = App.i, x = Theme.of(c).textTheme, accent = a.accent.value, at = App.textSizes.indexOf(a.textSize.value);
      return Panel(title: 'Appearance', children: [
        const Padding(padding: EdgeInsets.fromLTRB(s16, 0, s16, s24), child: ExcludeSemantics(child: _Preview())),
        Group(title: 'Theme', children: [
          Padding(
            padding: const EdgeInsets.all(s16),
            child: _Choice(
              const [(ThemeMode.system, LucideIcons.monitor, 'Device'), (ThemeMode.light, LucideIcons.sun, 'Light'), (ThemeMode.dark, LucideIcons.moon, 'Dark')],
              now: a.themeMode.value, onPick: (v) => v == a.themeMode.value ? null : Reveal.change(() => a.setThemeMode(v)), //
            ),
          ),
          _Colours(accent, a.setAccent),
          SwitchListTile(
            secondary: const Icon(LucideIcons.layers2, size: i20), title: const Text('Glass'), //
            subtitle: Text(a.contrast.value ? 'Off while high contrast is on' : 'The bars let what is behind them show softly through. Turn it off if scrolling feels slow.'),
            value: a.glass.value && !a.contrast.value, onChanged: a.contrast.value ? null : a.setGlass,
          ),
        ]),
        Group(title: 'Text size', note: 'Added to the text size your device is set to.', children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: s16, vertical: s8),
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
              Text('A', textScaler: TextScaler.noScaling, style: x.titleLarge),
            ]),
          ),
        ]),
        Group(title: 'Easier to see', children: [
          SwitchListTile(secondary: const Icon(LucideIcons.contrast, size: i20), title: const Text('High contrast'), subtitle: const Text('Stronger text and clearer lines'), value: a.contrast.value, onChanged: (v) => Reveal.change(() => a.setContrast(v))),
          SwitchListTile(secondary: const Icon(LucideIcons.wind, size: i20), title: const Text('Less motion'), subtitle: const Text('Leaves out animations'), value: a.still.value, onChanged: a.setStill),
        ]),
        Group(title: 'People without a photo', children: [
          Padding(
            padding: const EdgeInsets.all(s16),
            child: _Choice(const [(true, LucideIcons.smile, 'Faces'), (false, LucideIcons.type, 'Letters')], now: a.faces.value, onPick: a.setFaces),
          ),
        ]),
        Group(title: 'Chat background', children: [
          _Backdrops('', a.backdrop.value, (b) => a.setBackdrop(b!)),
        ]),
      ]);
    },
  );
}

class _Colours extends StatelessWidget {
  const _Colours(this.now, this.onPick);

  /// Null when it is up to something else.
  final Accent? now;
  final void Function(Accent) onPick;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Padding(
      padding: const EdgeInsets.all(s8),
      child: Wrap(alignment: WrapAlignment.spaceBetween, children: [
        for (final k in Accent.values)
          Semantics(
            button: true, selected: k == now, label: '${k.label} accent', excludeSemantics: true, onTap: () => k == now ? null : Reveal.change(() => onPick(k)), //
            child: Tooltip(
              message: k.label,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => k == now ? null : Reveal.change(() => onPick(k)),
                child: Container(
                  width: reach, height: reach, padding: const EdgeInsets.all(s4), //
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: k == now ? t.ink : Colors.transparent, width: 2)),
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: k == Accent.neutral ? t.quiet : k.fill),
                    child: k == now ? const Icon(LucideIcons.check, size: i16, color: Colors.white) : null,
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Backgrounds to choose from, each shown as it is.
class _Backdrops extends StatelessWidget {
  const _Backdrops(this.chat, this.now, this.onPick, {this.none = false});

  /// Whose background it is, or empty for all chats.
  final String chat;
  final Backdrop? now;
  final void Function(Backdrop?) onPick;

  /// Offers leaving it to the setting for all chats.
  final bool none;

  /// Our own photo is asked for each time, so that it can be changed.
  Future<void> _pick(BuildContext c, Backdrop? b) async {
    if (b != Backdrop.photo) return onPick(b);
    await attempt(c, () async {
      final d = await pickBehind();
      if (d == null) return;
      await App.i.setBehind(chat, d);
      if (now != b) onPick(b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(s12),
      child: LayoutBuilder(builder: (c, k) {
        final n = k.maxWidth > 420 ? 4 : 3, w = (k.maxWidth - 8 * (n - 1)) / n;
        return Wrap(spacing: s8, runSpacing: s8, children: [
          for (final b in [if (none) null, ...Backdrop.values])
            Semantics(
              button: true, selected: b == now, label: b?.label ?? 'Same as other chats', excludeSemantics: true, onTap: () => _pick(context, b), //
              child: InkWell(
                borderRadius: BorderRadius.circular(r12),
                onTap: () => _pick(context, b),
                child: SizedBox(
                  width: w,
                  child: Column(children: [
                    Container(
                      height: 64, clipBehavior: Clip.antiAlias, alignment: Alignment.center, //
                      decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(r12)),
                      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(r12), border: Border.all(color: b == now ? t.ink : t.line, width: b == now ? 2 : 1)),
                      child: b == null ? Icon(LucideIcons.equal, size: i20, color: t.quiet) : b == Backdrop.photo ? (now == b ? Behind(chat, fade: false) : Icon(LucideIcons.imagePlus, size: i20, color: t.quiet)) : RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _Pattern(b, t.ink.withValues(alpha: b == Backdrop.dots ? .3 : b == Backdrop.grid ? .12 : .4), small: true))),
                    ),
                    const SizedBox(height: s4),
                    Text(b?.label ?? 'Same', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: b == now ? t.ink : t.quiet, fontWeight: b == now ? FontWeight.w600 : null)),
                  ]),
                ),
              ),
            ),
        ]);
      }),
    );
  }
}

/// Shows what is inside in the colour chosen for [chat], if there is one.
class Looked extends StatelessWidget {
  const Looked(this.chat, {super.key, required this.child});
  final String chat;
  final Widget child;
  static final _made = <(Brightness, Accent, bool, bool), ThemeData>{};
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.looks, App.i.backdrop, App.i.accent]),
    child: child,
    builder: (c, child) {
      final look = App.i.looks.value[chat], photo = (look?.backdrop ?? App.i.backdrop.value) == Backdrop.photo;
      // Small print needs to stand out more when there is a photo behind it.
      final a = look?.accent ?? (photo ? App.i.accent.value : null);
      // The same shape either way, so a change does not start the page over.
      if (a == null) return Theme(data: Theme.of(c), child: child!);
      final b = Theme.of(c).brightness, strong = App.i.contrast.value || MediaQuery.highContrastOf(c);
      return Theme(data: _made[(b, a, strong, photo)] ??= buildTheme(b, a, strong: strong, clear: photo), child: child!);
    },
  );
}

/// A colour and a background for one chat.
class ChatLookPage extends StatelessWidget {
  const ChatLookPage(this.chat, {super.key});
  final String chat;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: App.i.looks,
    builder: (c, all, _) {
      final now = all[chat] ?? const (accent: null, backdrop: null);
      return Panel(title: 'Look of this chat', children: [
        Padding(padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24), child: ExcludeSemantics(child: Looked(chat, child: _Preview(chat: chat)))),
        Group(title: 'Colour', children: [
          _Colours(now.accent, (a) => App.i.setLook(chat, (accent: a, backdrop: now.backdrop))),
        ]),
        Group(title: 'Background', note: 'Only you see this, and only on this device.', children: [
          _Backdrops(chat, now.backdrop, (b) => App.i.setLook(chat, (accent: now.accent, backdrop: b)), none: true),
        ]),
        if (now.accent != null || now.backdrop != null)
          Padding(padding: const EdgeInsets.symmetric(horizontal: s16), child: OutlinedButton(onPressed: () => Reveal.change(() => App.i.setLook(chat, const (accent: null, backdrop: null))), child: const Text('Same as other chats'))),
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
      decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(full)),
      child: Row(children: [
        for (final (v, icon, label) in all)
          Expanded(
            child: Semantics(
              button: true, selected: now == v, label: label, excludeSemantics: true, onTap: () => onPick(v), //
              child: InkWell(
                borderRadius: BorderRadius.circular(full),
                onTap: () => onPick(v),
                child: Container(
                  margin: const EdgeInsets.all(s4), constraints: BoxConstraints(minHeight: control(context) - s8), //
                  decoration: now == v ? BoxDecoration(color: t.dark ? const Color(0xFF3A3A3A) : t.paper, borderRadius: BorderRadius.circular(full), boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 3, offset: Offset(0, 1))]) : null,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    // The words need the room when text is large.
                    if (icon != null && MediaQuery.textScalerOf(context).scale(1) < 1.4) Padding(padding: const EdgeInsets.only(right: s8), child: Icon(icon, size: i16, color: now == v ? t.ink : t.quiet)),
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
  const _Preview({this.chat});
  final String? chat;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    Widget say(String s, {bool mine = false}) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: s8), padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8), //
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(color: mine ? t.mine : t.fill, borderRadius: BorderRadius.circular(r20)),
        child: Text(s, style: x.bodyLarge!.copyWith(color: mine ? t.onMine : t.ink)),
      ),
    );
    return Container(
      clipBehavior: Clip.antiAlias, //
      decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(r20)),
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
      child: ChatBackdrop(
        chat: chat,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(s16, s8, s16, s16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            say('Did you find the tent?'), say('Yes, it was in the garage', mine: true), //
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [const Avatar('Asha', size: 32), const SizedBox(width: s8), Flexible(child: say('Then we leave at nine'))]),
          ]),
        ),
      ),
    );
  }
}
