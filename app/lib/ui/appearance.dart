import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is drawn behind messages.
enum Backdrop {
  plain('Plain'),
  dots('Dots'),
  grid('Grid');

  const Backdrop(this.label);
  final String label;
}

/// The page colour of a chat with the chosen pattern on it. The pattern stays
/// put while messages scroll over it.
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: App.i.backdrop,
    builder: (c, b, child) => CustomPaint(painter: _Pattern(b, Tone.of(c).ink.withValues(alpha: b == Backdrop.dots ? .13 : .05)), child: child),
    child: child,
  );
}

class _Pattern extends CustomPainter {
  const _Pattern(this.kind, this.color);
  final Backdrop kind;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    if (kind == Backdrop.plain) return;
    final p = Paint()..color = color, step = kind == Backdrop.dots ? 22.0 : 32.0;
    c.clipRect(Offset.zero & s);
    if (kind == Backdrop.dots) {
      for (var y = step / 2; y < s.height; y += step) {
        for (var x = step / 2; x < s.width; x += step) {
          c.drawCircle(Offset(x, y), 1, p);
        }
      }
      return;
    }
    for (var x = step; x < s.width; x += step) {
      c.drawRect(Rect.fromLTWH(x, 0, 1, s.height), p);
    }
    for (var y = step; y < s.height; y += step) {
      c.drawRect(Rect.fromLTWH(0, y, s.width, 1), p);
    }
  }

  @override
  bool shouldRepaint(_Pattern o) => o.kind != kind || o.color != color;
}

class Appearance extends StatelessWidget {
  const Appearance({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.themeMode, App.i.accent, App.i.textSize, App.i.backdrop]),
    builder: (c, _) {
      final a = App.i, t = Tone.of(c), x = Theme.of(c).textTheme, accent = a.accent.value, at = App.textSizes.indexOf(a.textSize.value);
      return Panel(title: 'Appearance', children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 24), child: ExcludeSemantics(child: _Preview())),
        Group(title: 'Theme', children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: _Choice(
              const [(ThemeMode.system, LucideIcons.monitor, 'Device'), (ThemeMode.light, LucideIcons.sun, 'Light'), (ThemeMode.dark, LucideIcons.moon, 'Dark')],
              now: a.themeMode.value, onPick: a.setThemeMode, //
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 4, runSpacing: 4, alignment: WrapAlignment.spaceBetween, children: [
              for (final k in Accent.values)
                Semantics(
                  button: true, selected: k == accent, label: '${k.label} accent', excludeSemantics: true, onTap: () => a.setAccent(k), //
                  child: Tooltip(
                    message: k.label,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => a.setAccent(k),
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
        Group(title: 'Chat background', children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: _Choice(
              const [(Backdrop.plain, LucideIcons.square, 'Plain'), (Backdrop.dots, LucideIcons.grip, 'Dots'), (Backdrop.grid, LucideIcons.grid3x3, 'Grid')],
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
  final List<(T, IconData, String)> all;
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
                    Icon(icon, size: 16, color: now == v ? t.ink : t.quiet),
                    const SizedBox(width: 7),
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
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [say('Did you find the tent?'), say('Yes, it was in the garage', mine: true), say('Then we leave at nine')]),
        ),
      ),
    );
  }
}
