import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart' show Msg, notesTitle, same;
import '../core/relay.dart';
import 'play.dart';
import 'glass.dart';
import 'theme.dart';

/// What pages show that no query tells them about: photos and settings, and the
/// time, as in "Today" or "in 5 minutes". Whatever was drawn at another moment
/// is drawn again with the next change.
(int, int) _moment() => (App.i.engine.drawn, DateTime.now().millisecondsSinceEpoch ~/ 60000);

/// Keeps what it built for as long as [on] says the same, whoever rebuilds
/// around it. [on] has to name everything the builder uses that can change.
class Kept extends StatefulWidget {
  const Kept({super.key, required this.on, required this.builder});
  final List<Object?> on;
  final WidgetBuilder builder;
  @override
  State<Kept> createState() => _KeptState();
}

class _KeptState extends State<Kept> {
  Widget? _made;
  (int, int)? _at;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _made = null;
  }

  @override
  void didUpdateWidget(Kept old) {
    super.didUpdateWidget(old);
    if (_at != _moment() || !same(old.on, widget.on)) _made = null;
  }

  @override
  void reassemble() {
    super.reassemble();
    _made = null;
  }

  @override
  Widget build(BuildContext context) {
    if (_made != null) return _made!;
    _at = _moment();
    return _made = widget.builder(context);
  }
}

/// Asks again whenever the engine reports a change, and rebuilds when the answer
/// is a different one.
class Live<T> extends StatefulWidget {
  const Live({super.key, required this.query, required this.builder, this.id, this.first, this.parts, this.empty = const SizedBox.shrink()});
  final Future<T> Function() query;
  final Widget Function(BuildContext, T) builder;

  /// A new value means a different question, so the query runs again.
  final Object? id;

  /// The answer as far as it is known already, so nothing flickers.
  final T? first;

  /// What an answer consists of, when it is a record with lists in it, which
  /// are never equal by themselves.
  final List<Object?> Function(T)? parts;

  /// Shown for the moment before the first answer.
  final Widget empty;
  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> {
  late T? _data = widget.first;
  late bool _has = widget.first != null;
  bool _busy = false, _again = false;
  (int, int) _at = _moment();

  bool _shows(T d) => _has && _at == _moment() && (widget.parts == null ? same(_data, d) : same(widget.parts!(_data as T), widget.parts!(d)));

  /// Whether something changed while nobody could see this.
  bool _stale = false;
  late final StreamSubscription _sub;
  ValueListenable<TickerModeData>? _shown;

  @override
  void initState() {
    super.initState();
    _sub = App.i.engine.changes.listen((_) => _shown?.value.enabled ?? true ? _load() : _stale = true);
    _load();
  }

  /// Off for other tabs, and for pages with another page over them.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = TickerMode.getValuesNotifier(context);
    if (v == _shown) return;
    _shown?.removeListener(_back);
    _shown = v..addListener(_back);
    _back();
  }

  void _back() {
    if (!_stale || !_shown!.value.enabled) return;
    _stale = false;
    _load();
  }

  @override
  void didUpdateWidget(Live<T> old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _load();
  }

  Future<void> _load() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final d = await widget.query();
        if (!mounted) return;
        if (_shows(d)) continue;
        setState(() {
          _data = d;
          _has = true;
          _at = _moment();
        });
      } while (_again);
    } catch (e) {
      debugPrint('query: $e'); // The database closes while signing out.
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    _shown?.removeListener(_back);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _has ? widget.builder(context, _data as T) : widget.empty;
}

/// The mark: two speech bubbles, open where they meet. Drawn like the icon in
/// tool/make_icons.py.
class Mark extends StatelessWidget {
  const Mark({super.key, this.size = 24, this.color});
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Tacitly',
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter(color ?? Tone.of(context).ink)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 62;
    RRect bubble(double x, double y, {bool left = false}) {
      final r = Radius.circular(21 * k), tail = Radius.circular(3.8 * k);
      return RRect.fromRectAndCorners(Rect.fromLTWH(x * k, y * k, 42 * k, 42 * k), topLeft: r, topRight: left ? r : tail, bottomRight: r, bottomLeft: left ? tail : r);
    }

    c.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(bubble(0, 3, left: true))
        ..addRRect(bubble(20, 17)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.color != color;
}

/// People are round and groups are square. [id] picks the tint and the face.
class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.id = '', this.size = 40, this.group = false, this.startled = false});
  final String name, id;
  final double size;

  /// A drawn face looks surprised.
  final bool group, startled;
  @override
  Widget build(BuildContext context) {
    final tint = Tone.of(context).tint(id.isEmpty ? name : id), notes = name == notesTitle && id == App.i.engine.uid, photo = notes ? null : App.i.engine.photo(id);
    if (photo != null) {
      return ExcludeSemantics(
        child: Container(
          width: size, height: size, clipBehavior: Clip.antiAlias, //
          decoration: BoxDecoration(color: tint.back, borderRadius: BorderRadius.circular(group ? size * .26 : size / 2)),
          // Lets a pale photo keep its shape on a pale page.
          foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(group ? size * .26 : size / 2), border: Border.all(color: Tone.of(context).ink.withValues(alpha: .08))),
          child: Image.memory(
            photo, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium, //
            cacheWidth: min(480, (size * MediaQuery.devicePixelRatioOf(context)).ceil()),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
    }
    if (notes) {
      return Container(
        width: size, height: size, //
        decoration: BoxDecoration(color: tint.back, shape: BoxShape.circle),
        child: Icon(LucideIcons.bookmark, size: size * .44, color: tint.front),
      );
    }
    if (group) return _letters(tint);
    return ValueListenableBuilder(
      valueListenable: App.i.faces,
      builder: (_, faces, _) => faces
          ? ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(color: tint.back, shape: BoxShape.circle),
                child: CustomPaint(size: Size.square(size), painter: FacePainter.of(startled ? poked(faceOf(id.isEmpty ? name : id)) : faceOf(id.isEmpty ? name : id), tint.front, tint.back)),
              ),
            )
          : _letters(tint),
    );
  }

  Widget _letters(({Color back, Color front}) tint) {
    // Brackets and other marks make poor initials.
    final plain = name.replaceAll(RegExp(r'[()\[\]{}<>"“”‘’.,_\-]+'), ' ').trim();
    final words = plain.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final letters = words.isEmpty ? '?' : (words.length == 1 ? words.first.characters.first : '${words.first.characters.first}${words.last.characters.first}').toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size, height: size, alignment: Alignment.center, //
        decoration: BoxDecoration(
          color: tint.back,
          borderRadius: BorderRadius.circular(group ? size * .26 : size / 2),
        ),
        child: Text(letters, textScaler: TextScaler.noScaling, style: TextStyle(fontFamily: 'Geist', fontSize: size * .35, height: 1, fontWeight: FontWeight.w600, letterSpacing: -.2, color: tint.front)),
      ),
    );
  }
}

/// For a message on its way through phones nearby, in front of the time.
String travelled(Msg m) => m.status > 1 || m.passed == 0 ? '' : 'Passed to ${m.passed == 1 ? '1 phone' : '${m.passed} phones'}, ';

/// How far a message of ours has got.
class Tick extends StatelessWidget {
  const Tick(this.status, {super.key, this.size = 14});
  final int status;
  final double size;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Icon(
      switch (status) { 0 => LucideIcons.clock, 1 => LucideIcons.check, _ => LucideIcons.checkCheck },
      size: size, color: status == 3 ? t.signal : t.quiet, semanticLabel: const ['Waiting', 'Sent', 'Delivered', 'Read'][status], //
    );
  }
}

/// A small round icon button.
class Tool extends StatelessWidget {
  const Tool(this.tip, this.icon, this.onTap, {super.key, this.solid = false, this.size, this.color, this.onHold});

  /// More, when held or right-clicked. Takes the place of the tooltip.
  final VoidCallback? onHold;
  final String tip;
  final IconData icon;
  final VoidCallback onTap;
  final bool solid;

  /// Only for one that fills a shape. Others follow [control].
  final double? size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), hold = onHold, size = this.size ?? control(context);
    void place() {
      // Keyboards and screen readers press without a pointer, so a menu
      // this opens belongs under the button either way.
      final box = context.findRenderObject()! as RenderBox;
      lastPointer = box.localToGlobal(Offset(0, box.size.height));
    }

    final button = IconButton(
      tooltip: hold == null ? tip : null,
      onPressed: () {
        place();
        onTap();
      },
      icon: Icon(icon, size: i20), //
      style: IconButton.styleFrom(
        fixedSize: Size.square(size), minimumSize: Size.square(size), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: solid ? t.main : Colors.transparent, foregroundColor: solid ? t.onMain : (color ?? t.quiet), shape: const CircleBorder(),
      ),
    );
    if (hold == null) return Squish(child: button);
    void held() {
      place();
      hold();
    }

    return Semantics(
      container: true, button: true, label: tip, excludeSemantics: true, onLongPress: held, //
      onTap: () {
        place();
        onTap();
      },
      child: GestureDetector(onLongPress: held, onSecondaryTap: held, child: Squish(child: button)),
    );
  }
}

class Keycap extends StatelessWidget {
  const Keycap(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: s4, vertical: s2),
        decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r4), border: Border.all(color: t.line)),
        child: Text(text, style: Theme.of(context).textTheme.labelSmall),
      ),
    );
  }
}

/// Where the last click or touch was, for placing menus.
Offset lastPointer = Offset.zero;

class Pick<T> {
  const Pick(this.icon, this.label, this.value, {this.danger = false, this.hue});
  final IconData icon;
  final String label;
  final T value;
  final bool danger;

  /// The colour of its button in [pickTile].
  final double? hue;
}

/// A small picture on a soft patch of colour, to find a row by.
class Patch extends StatelessWidget {
  const Patch(this.icon, this.hue, {super.key});
  final IconData icon;
  final double hue;
  @override
  Widget build(BuildContext context) {
    final c = Tone.of(context).hue(hue);
    return Container(width: 32, height: 32, decoration: BoxDecoration(color: c.back, borderRadius: BorderRadius.circular(r8)), child: Icon(icon, size: i16, color: c.front));
  }
}

/// Something small to choose from: beside the pointer on a large screen, at
/// the bottom within thumb's reach on a phone. [lift] keeps it clear of what is
/// under the pointer.
Future<T?> popover<T>(BuildContext c, WidgetBuilder content, {double? width, EdgeInsets padding = const EdgeInsets.only(top: s4), double lift = 0}) {
  if (!isWide(c)) {
    return showModalBottomSheet<T>(
      context: c, isScrollControlled: true, useSafeArea: true, showDragHandle: false, backgroundColor: Colors.transparent, elevation: 0, //
      sheetAnimationStyle: AnimationStyle(duration: easy, reverseDuration: const Duration(milliseconds: 240), curve: springy, reverseCurve: Curves.easeInOut),
      builder: (c) => _Sheet(child: content(c)),
    );
  }
  final at = lastPointer - Offset(0, lift);
  return showGeneralDialog<T>(
    context: c, barrierDismissible: true, barrierLabel: 'Close menu', barrierColor: Colors.transparent, transitionDuration: easy, //
    // Grows out of the place that was pressed.
    transitionBuilder: (c, a, _, child) {
      final room = MediaQuery.sizeOf(c), k = a.drive(CurveTween(curve: glide));
      return FadeTransition(
        opacity: k,
        child: MediaQuery.disableAnimationsOf(c)
            ? child
            : ScaleTransition(scale: a.drive(Tween(begin: .88, end: 1.0).chain(CurveTween(curve: springy))), alignment: FractionalOffset(at.dx / max(1, room.width), at.dy / max(1, room.height)), child: child),
      );
    },
    pageBuilder: (c, _, _) => CustomSingleChildLayout(
      delegate: _Beside(at),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: width ?? (isDense(c) ? 256 : 320), padding: padding, //
          clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Tone.of(c).raised, borderRadius: BorderRadius.circular(r16), border: Border.all(color: Tone.of(c).line), boxShadow: Tone.of(c).shadow),
          child: content(c),
        ),
      ),
    ),
  );
}

/// A card that floats just off the edges of a phone, and above its keyboard.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), q = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(s8, s8, s8, s8 + max(q.viewInsets.bottom, q.padding.bottom)),
      child: Material(
        color: t.raised, clipBehavior: Clip.antiAlias, //
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r24), side: BorderSide(color: t.line)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 36, height: 4, margin: const EdgeInsets.only(top: s8, bottom: s8), decoration: BoxDecoration(color: t.line, borderRadius: BorderRadius.circular(full))),
          Flexible(child: child),
        ]),
      ),
    );
  }
}

/// A few things to choose from as large round buttons, for a phone.
Future<T?> pickTile<T>(BuildContext c, List<Pick<T>> options) => popover<T>(c, (c) {
  final t = Tone.of(c), x = Theme.of(c).textTheme;
  return SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(s8, s8, s8, s16),
    child: LayoutBuilder(
      builder: (c, k) => Wrap(runSpacing: s16, children: [
        for (final o in options)
          SizedBox(
            // Full rows, where the number allows it.
            width: (k.maxWidth / switch (options.length) { 5 || 9 || 10 => 5, 6 => 3, _ => 4 }).floorToDouble(),
            child: Semantics(
              button: true, label: o.label, excludeSemantics: true, onTap: () => Navigator.pop(c, o.value), //
              child: Squish(child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.pop(c, o.value),
                child: Column(children: [
                  Container(width: 56, height: 56, decoration: BoxDecoration(color: o.hue == null ? t.fill : t.hue(o.hue!).back, shape: BoxShape.circle), child: Icon(o.icon, size: i24, color: o.hue == null ? t.ink : t.hue(o.hue!).front)),
                  const SizedBox(height: s8),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: s2), child: Text(o.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: x.labelMedium)),
                ]),
              )),
            ),
          ),
      ]),
    ),
  );
});

/// The faintest tap from the phone, for things that click into place.
void feel() => unawaited(HapticFeedback.selectionClick());

/// One menu for everything: beside the pointer on a large screen, at the
/// bottom within thumb's reach on a phone.
Future<T?> pickOne<T>(BuildContext c, List<Pick<T>> options, {Widget Function(BuildContext)? header}) {
  final wide = isDense(c);
  Widget list(BuildContext c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    if (header != null) ...[header(c), const Divider(), const SizedBox(height: s4)],
    for (final o in options)
      Padding(
        padding: EdgeInsets.symmetric(horizontal: wide ? s4 : s8),
        child: InkWell(
          borderRadius: BorderRadius.circular(r12),
          onTap: () => Navigator.pop(c, o.value),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? s12 : s16, vertical: wide ? s8 : s12),
            child: Row(children: [
              Icon(o.icon, size: wide ? i16 : i20, color: o.danger ? Tone.of(c).danger : Tone.of(c).quiet),
              SizedBox(width: wide ? s8 : s16),
              Expanded(child: Text(o.label, style: (wide ? Theme.of(c).textTheme.bodyMedium! : Theme.of(c).textTheme.bodyLarge!).copyWith(color: o.danger ? Tone.of(c).danger : null))),
            ]),
          ),
        ),
      ),
    SizedBox(height: wide ? s4 : s12),
  ]);
  // Large text can make it taller than the screen.
  return popover<T>(c, (c) => SingleChildScrollView(child: list(c)));
}

class _Beside extends SingleChildLayoutDelegate {
  _Beside(this.at);
  final Offset at;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints k) => k.loosen();
  @override
  Offset getPositionForChild(Size s, Size child) => Offset(
    (at.dx + child.width + 8 > s.width ? at.dx - child.width : at.dx).clamp(8, s.width - child.width - 8),
    (at.dy + child.height + 8 > s.height ? at.dy - child.height : at.dy + 6).clamp(8, s.height - child.height - 8),
  );
  @override
  bool shouldRelayout(_Beside o) => o.at != at;
}

/// One of a few choices in a row, such as a filter.
class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Semantics(
      button: true, selected: on, label: label, excludeSemantics: true, onTap: onTap, //
      // Easy to hit above and below its edge too.
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: ConstrainedBox(constraints: BoxConstraints(minHeight: control(context), minWidth: control(context)), child: Center(widthFactor: 1, heightFactor: 1, child: Material(
        color: on ? t.ink : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? t.ink : t.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8), child: Text(label, style: x.labelMedium!.copyWith(color: on ? t.paper : t.quiet))),
        ),
      )))),
    );
  }
}

/// Moves to a new size, or takes it at once for those who asked for less motion.
class Resize extends StatelessWidget {
  const Resize({super.key, required this.child, this.time = const Duration(milliseconds: 260), this.from = Alignment.topCenter});
  final Widget child;
  final Duration time;
  final Alignment from;
  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context) ? child : AnimatedSize(duration: time, curve: glide, alignment: from, child: child);
}

/// A large button with its name under it, for the few main things on a page.
class Quick extends StatelessWidget {
  const Quick(this.icon, this.label, this.onTap, {super.key});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Squish(to: .94, child: Material(
      color: t.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: s12),
          child: Column(children: [
            Icon(icon, size: i20, color: t.ink), const SizedBox(height: s8), //
            Padding(padding: const EdgeInsets.symmetric(horizontal: s4), child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: Theme.of(context).textTheme.labelMedium))),
          ]),
        ),
      ),
    ));
  }
}

/// A field to search with. Looks the same wherever there is one.
InputDecoration findBox(BuildContext c, String hint, {VoidCallback? onClear}) {
  final t = Tone.of(c);
  OutlineInputBorder edge(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(full), borderSide: BorderSide(color: c));
  return InputDecoration(
    hintText: hint, fillColor: t.fill, enabledBorder: edge(t.fill), border: edge(t.fill), focusedBorder: edge(t.signal), //
    prefixIcon: Padding(padding: const EdgeInsets.only(left: s16, right: s8), child: Icon(LucideIcons.search, size: i20, color: t.quiet)), prefixIconConstraints: const BoxConstraints(),
    suffixIcon: onClear == null ? null : Tool('Clear', LucideIcons.x, onClear), suffixIconConstraints: const BoxConstraints(),
  );
}

/// The way on from the bottom of a card.
class Foot extends StatelessWidget {
  const Foot({super.key, required this.onTap, this.inset = s16, required this.children});
  final VoidCallback? onTap;
  final double inset;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: control(context)),
      child: Padding(padding: EdgeInsets.symmetric(horizontal: inset, vertical: s8), child: Row(children: children)),
    ),
  );
}

/// A card in a chat. What is pressed on it lights up within its own corners.
class Paper extends StatelessWidget {
  const Paper({super.key, required this.width, required this.child});
  final double width;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return SizedBox(
      width: width,
      child: Material(color: t.raised, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)), child: child),
    );
  }
}

/// Related rows in one outlined block, with an optional heading.
class Group extends StatelessWidget {
  const Group({super.key, this.title, this.note, required this.children});
  final String? title, note;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(margin(context), 0, margin(context), s24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) Padding(padding: const EdgeInsets.only(bottom: s8), child: Semantics(header: true, child: Text(title!, style: x.labelLarge))),
        Material(
          color: t.raised,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, w) in children.indexed) ...[if (i > 0) const Divider(), w],
          ]),
        ),
        if (note != null) Padding(padding: const EdgeInsets.only(top: s8), child: Text(note!, style: x.bodySmall)),
      ]),
    );
  }
}

/// The bar of a page. In a window it has a close button, and a back button
/// only when there is a page to go back to.
PreferredSizeWidget panelBar(BuildContext c, String title, {List<Widget> actions = const [], PreferredSizeWidget? below, bool leave = true}) {
  final route = ModalRoute.of(c), window = route is _WindowRoute && isWide(c), first = window && !route.inner, t = Tone.of(c);
  final tools = [...actions, if (window) Tool('Close', LucideIcons.x, () => _WindowRoute.closeAll(c), color: t.ink)];
  return glassBar(below: below, [
    if (leave && !first && (route?.impliesAppBarDismissal ?? false)) ...[
      Glass(child: Tool('Back', LucideIcons.arrowLeft, () => Navigator.maybePop(c), size: reach, color: t.ink)),
      const SizedBox(width: s8),
    ],
    Expanded(
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          height: reach,
          child: Glass(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: s16),
              child: Center(widthFactor: 1, child: Semantics(header: true, namesRoute: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.titleMedium))),
            ),
          ),
        ),
      ),
    ),
    if (tools.isNotEmpty) ...[const SizedBox(width: s8), toolGroup(c, tools)],
  ]);
}

/// Buttons side by side on one piece of glass.
Widget toolGroup(BuildContext c, List<Widget> tools) => Glass(child: Padding(padding: EdgeInsets.symmetric(horizontal: isDense(c) ? s4 : 0), child: Row(mainAxisSize: MainAxisSize.min, children: tools)));

/// A page whose contents run behind its bar. [view] gets the room to leave
/// around them.
class UnderBar extends StatelessWidget {
  const UnderBar({super.key, required this.bar, required this.view});
  final PreferredSizeWidget bar;
  final Widget Function(BuildContext, EdgeInsets) view;
  @override
  Widget build(BuildContext context) => BackdropGroup(
    child: Scaffold(
      extendBodyBehindAppBar: true, appBar: bar, //
      body: SafeArea(
        top: false, bottom: false,
        child: Builder(builder: (c) {
          final p = MediaQuery.paddingOf(c);
          return Stack(children: [
            Positioned.fill(child: view(c, EdgeInsets.only(top: p.top, bottom: p.bottom))),
            EdgeFade(height: p.top + 10, firm: MediaQuery.viewPaddingOf(c).top),
          ]);
        }),
      ),
    ),
  );
}

/// A short remark with an icon, for things worth noticing.
class Notice extends StatelessWidget {
  const Notice(this.icon, this.text, {super.key, this.children = const []});
  final IconData icon;
  final String text;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(s16),
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: s2), child: Icon(icon, size: i16, color: t.quiet)),
        const SizedBox(width: s12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(text, style: x.bodySmall!.copyWith(color: t.ink)), ...children])),
      ]),
    );
  }
}

/// Keeps settings-style pages at a readable width on large screens.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.title, required this.children, this.actions, this.onClose});
  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// For a panel beside the page, which has no page of its own to leave.
  final VoidCallback? onClose;
  @override
  Widget build(BuildContext context) => UnderBar(
    bar: panelBar(context, title, leave: onClose == null, actions: [...?actions, if (onClose != null) Tool('Close', LucideIcons.x, onClose!, color: Tone.of(context).ink)]),
    view: (c, room) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: readWidth),
        child: Pane(width: min(Pane.of(context), readWidth), child: ListView(padding: room + const EdgeInsets.only(top: s16, bottom: s32), children: children)),
      ),
    ),
  );
}

String explain(Object e) => switch (e) {
  FormatException f when f.message.isNotEmpty => f.message,
  RelayError r => switch (r.code) {
    'offline' || 'timeout' => 'You are offline. Try again when connected.',
    'near' => 'This comes over by itself when you are close to each other, or both online.',
    'gone' => 'This file is no longer available.',
    'too_large' => 'That file is too large to send.',
    'full' => 'The server is out of space. Try again later.',
    'rate' => 'Too many requests. Wait a minute and try again.',
    _ => 'The server said no (${r.code}).',
  },
  _ => 'Something went wrong. Try again.',
};

OverlayEntry? _toast;

/// A short note near the bottom of the window, above whatever is open.
void toast(BuildContext c, String text, {VoidCallback? undo}) {
  _toast?.remove();
  // Made once: with a new one at each rebuild, its time would start over
  // whenever a page or menu opens.
  final key = UniqueKey();
  late final OverlayEntry e;
  e = _toast = OverlayEntry(
    builder: (_) => _Toast(text, key: key, undo: undo, done: () {
      if (_toast != e) return;
      _toast = null;
      e.remove();
    }),
  );
  // Works from the navigator's own context too, as used for failed calls.
  Navigator.of(c, rootNavigator: true).overlay!.insert(e);
}

class _Toast extends StatefulWidget {
  const _Toast(this.text, {super.key, this.undo, required this.done});
  final String text;
  final VoidCallback? undo;
  final VoidCallback done;
  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: bouncy, reverseDuration: const Duration(milliseconds: 220))..forward();
  late final _move = _a.drive(CurveTween(curve: lively));
  late final _shown = _a.drive(CurveTween(curve: glide));
  late final Timer _t;

  @override
  void initState() {
    super.initState();
    // Longer notes stay long enough to read.
    _t = Timer(Duration(milliseconds: (widget.undo == null ? 2200 : 5000) + widget.text.length * 35), () => _a.reverse().whenCompleteOrCancel(() => mounted ? widget.done() : null));
  }

  @override
  void dispose() {
    _t.cancel();
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), q = MediaQuery.of(context);
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(color: t.paper, fontWeight: FontWeight.w500, decoration: TextDecoration.none);
    return Positioned(
      left: 16, right: 16, bottom: q.viewInsets.bottom + q.padding.bottom + 84, //
      child: IgnorePointer(
        ignoring: widget.undo == null,
        child: Center(
          child: FadeTransition(
            opacity: _shown,
            child: SlideTransition(
              position: Tween(begin: q.disableAnimations ? Offset.zero : const Offset(0, .35), end: Offset.zero).animate(_move),
              child: Semantics(
                liveRegion: true,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 400),
                  padding: widget.undo == null ? const EdgeInsets.symmetric(horizontal: s16, vertical: s12) : const EdgeInsets.fromLTRB(s16, s2, s4, s2),
                  decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(r12), boxShadow: t.shadow),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(widget.text, textAlign: TextAlign.center, style: style)),
                    if (widget.undo != null)
                      Padding(
                        padding: const EdgeInsets.only(left: s8),
                        child: TextButton(
                          style: TextButton.styleFrom(foregroundColor: t.paper, minimumSize: const Size(s48, reach), textStyle: style.copyWith(fontWeight: FontWeight.w600)),
                          onPressed: () {
                            widget.undo!();
                            widget.done();
                          },
                          child: const Text('Undo'),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> copyText(BuildContext c, String text, String done) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (c.mounted) toast(c, done);
  } catch (_) {
    if (c.mounted) toast(c, 'Could not copy. Your browser blocked it.');
  }
}

/// Runs [f] and tells the person if it fails.
Future<bool> attempt(BuildContext c, Future<void> Function() f) async {
  try {
    await f();
    return true;
  } catch (e) {
    if (c.mounted) toast(c, explain(e));
    return false;
  }
}

Future<bool> confirm(BuildContext c, {required String title, required String body, required String action, bool danger = true}) async =>
    await showDialog<bool>(
      context: c,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: Tone.of(c).stop, foregroundColor: Colors.white) : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> askText(BuildContext c, {required String title, String initial = '', required String action, int max = 40, int lines = 1, String? note, String? hint}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
    context: c,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (note != null) Padding(padding: const EdgeInsets.only(bottom: s16), child: Text(note)),
          TextField(controller: t, autofocus: true, maxLength: max, maxLines: lines, minLines: 1, decoration: InputDecoration(counterText: '', hintText: hint), onSubmitted: lines == 1 ? (v) => Navigator.pop(c, v.trim()) : null),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, t.text.trim()), child: Text(action)),
      ],
    ),
  );
}

/// Opens a page: the whole screen on a phone, a window over the chats on a
/// large screen. [full] always takes the whole screen.
Future<T?> go<T>(BuildContext c, Widget w, {bool full = false}) => Navigator.of(c).push<T>(
  full || !isWide(c) ? MaterialPageRoute(builder: (_) => w) : _WindowRoute(w, inner: ModalRoute.of(c) is _WindowRoute),
);

class _WindowRoute<T> extends PopupRoute<T> {
  _WindowRoute(this.page, {required this.inner});
  final Widget page;

  /// Opened from another window, which it covers exactly.
  final bool inner;

  @override
  Color? get barrierColor => inner ? null : const Color(0x66101114);
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 240);

  static void closeAll(BuildContext c) => Navigator.of(c).popUntil((r) => r is! _WindowRoute);

  @override
  Widget buildPage(BuildContext c, Animation<double> a, Animation<double> b) => Builder(builder: (c) {
    if (!isWide(c)) return page; // The window was made narrow.
    final t = Tone.of(c), h = MediaQuery.sizeOf(c).height;
    return Stack(alignment: Alignment.center, children: [
      Positioned.fill(child: GestureDetector(excludeFromSemantics: true, behavior: HitTestBehavior.opaque, onTap: () => closeAll(c))),
      Container(
        width: windowWidth, height: (h - s64).clamp(0, 700), clipBehavior: Clip.antiAlias, //
        decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(r24), boxShadow: inner ? null : t.shadow),
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(r24), border: Border.all(color: t.line)),
        child: MediaQuery.removePadding(context: c, removeTop: true, removeBottom: true, child: Pane(width: windowWidth, child: page)),
      ),
    ]);
  });

  @override
  Widget buildTransitions(BuildContext c, Animation<double> a, Animation<double> b, Widget child) => FadeTransition(
    opacity: a.drive(CurveTween(curve: glide)),
    child: inner || MediaQuery.disableAnimationsOf(c)
        ? child
        : ScaleTransition(scale: a.drive(Tween(begin: .96, end: 1.0).chain(CurveTween(curve: glide))), child: child),
  );
}

/// Follows the device's own setting. Set when the app is built.
bool use24 = true;

String clock(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts), m = d.minute.toString().padLeft(2, '0');
  if (use24) return '${d.hour.toString().padLeft(2, '0')}:$m';
  return '${d.hour % 12 == 0 ? 12 : d.hour % 12}:$m ${d.hour < 12 ? 'am' : 'pm'}';
}

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String dayLabel(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts), n = DateTime.now();
  final ago = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  if (ago == 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  if (ago > 0 && ago < 7) return _days[d.weekday - 1];
  return '${d.day} ${_months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}';
}

String monthName(int month) => _months[month - 1];

/// The day of something planned, as in "Tomorrow", "Friday" or "Friday, 3 Jan".
String whichDay(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts), n = DateTime.now();
  final left = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  return switch (left) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    > 1 && < 7 => _days[d.weekday - 1],
    _ => '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}',
  };
}

/// A time still to come, as in "9:30 pm" or "3 Jan, 9:30 pm".
String untilTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return dayLabel(ts) == 'Today' ? clock(ts) : '${d.day} ${_months[d.month - 1]}, ${clock(ts)}';
}

String shortTime(int ts) => dayLabel(ts) == 'Today' ? clock(ts) : dayLabel(ts);

String fileSize(int n) => n < 1024 ? '$n B' : (n < 1 << 20 ? '${n >> 10} KB' : '${(n / (1 << 20)).toStringAsFixed(1)} MB');

String span(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
