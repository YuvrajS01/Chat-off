import 'dart:math' show min;

import 'package:flutter/gestures.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// Whoever is best shown when there is room for one.
Person? foremost(List<Person> all) => all.where((p) => p.connected && p.screen).firstOrNull ?? all.where((p) => p.connected && p.cam).firstOrNull ?? all.where((p) => p.connected).firstOrNull ?? all.firstOrNull;

/// Where [n] pictures go in a space: side by side along its longer side, and
/// two by two from four on.
List<Rect> places(Size s, int n, {double gap = 6}) {
  if (n < 1) return const [];
  final wide = s.width > s.height;
  final across = n > 3 ? 2 : (wide ? n : 1), down = (n / across).ceil();
  final w = (s.width - gap * (across - 1)) / across, h = (s.height - gap * (down - 1)) / down;
  return [for (var i = 0; i < n; i++) Rect.fromLTWH((i % across) * (w + gap), (i ~/ across) * (h + gap), w, h)];
}

/// One of them large, and the others in a row under it, or beside it when there
/// is more room there.
Map<String, Rect> spotlight(Size s, String big, List<String> rest, {double gap = 6}) {
  if (rest.isEmpty) return {big: Offset.zero & s};
  final wide = s.width > s.height, n = rest.length;
  if (wide) {
    final w = min(220.0, s.width * .24), h = min((s.height - gap * (n - 1)) / n, w * .75), top = (s.height - h * n - gap * (n - 1)) / 2;
    return {
      big: Rect.fromLTWH(0, 0, s.width - w - gap, s.height),
      for (final (i, u) in rest.indexed) u: Rect.fromLTWH(s.width - w, top + i * (h + gap), w, h),
    };
  }
  final h = min(168.0, s.height * .24), w = min((s.width - gap * (n - 1)) / n, h * .95), left = (s.width - w * n - gap * (n - 1)) / 2;
  return {
    big: Rect.fromLTWH(0, 0, s.width, s.height - h - gap),
    for (final (i, u) in rest.indexed) u: Rect.fromLTWH(left + i * (w + gap), s.height - h, w, h),
  };
}

/// How the pictures are arranged in the call we are in. Only on this device,
/// and kept while the call page comes and goes.
class Arrangement extends ChangeNotifier {
  Arrangement._();
  static final i = Arrangement._();
  static const me = 'me';

  String? _call, _sharer;
  final _order = <String>[];
  String? _big; // chosen by hand. Empty for nobody, whoever shows their screen.

  /// Which corner the small picture is in.
  bool right = true, low = false;
  void corner({required bool right, required bool low}) {
    this.right = right;
    this.low = low;
    notifyListeners();
  }

  /// Called while drawing, so it tells nobody.
  void _look(List<Person> people) {
    if (App.i.calls.id != _call) {
      _call = App.i.calls.id;
      _order.clear();
      _big = _sharer = null;
    }
    // A screen is there to be read, so it goes large when it appears.
    final s = people.where((p) => p.screen).lastOrNull?.uid;
    if (s != _sharer) {
      _sharer = s;
      _big = null;
    }
  }

  List<String> sort(Iterable<String> ids) {
    for (final u in ids) {
      if (!_order.contains(u)) _order.insert(u == me ? _order.length : _order.where((o) => o != me).length, u);
    }
    return [for (final u in _order) if (ids.contains(u)) u];
  }

  String? big(Iterable<String> ids) {
    final b = _big ?? _sharer;
    return b != null && ids.contains(b) ? b : null;
  }

  void enlarge(String? who) {
    _big = who ?? '';
    notifyListeners();
  }

  /// Two of them change places, including the large one.
  void swap(String a, String b, String? big) {
    if (a == big || b == big) _big = a == big ? b : a;
    final x = _order.indexOf(a), y = _order.indexOf(b);
    if (x < 0 || y < 0) return;
    _order[x] = b;
    _order[y] = a;
    notifyListeners();
  }
}

const _voice = Color(0xFF4ADE80);

/// A ring round somebody who is talking: round a face, or inside the edge of a
/// picture with this [radius].
class Voice extends StatelessWidget {
  const Voice(this.uid, {super.key, this.radius, required this.child});
  final String uid;
  final double? radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: App.i.calls.voices, child: child, //
    builder: (c, all, child) {
      final v = all[uid] ?? 0, time = MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 300);
      return radius == null
          ? AnimatedContainer(
              duration: time,
              decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: _voice.withValues(alpha: v > 0 ? .32 : 0), spreadRadius: 4 + 9 * v), BoxShadow(color: _voice.withValues(alpha: v > 0 ? 1 : 0), spreadRadius: 3)]),
              child: child,
            )
          : AnimatedContainer(
              duration: time, foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(radius!), border: Border.all(color: _voice.withValues(alpha: v > 0 ? 1 : 0), width: 2.5)), //
              child: child,
            );
    },
  );
}

/// One person's picture, or their face while there is none to show.
class Tile extends StatelessWidget {
  const Tile(this.p, {super.key, this.name = '', this.label, this.radius = r20, this.zoom});

  /// How far into the picture, and where.
  final Matrix4? zoom;
  final Person p;
  final String name;

  /// Written in the corner. Left out when there is nobody to confuse them with.
  final String? label;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final note = p.connected ? null : (p.met ? 'Reconnecting…' : 'Connecting…');
    return Semantics(
      container: true, label: [name, ?note, if (!p.mic) 'muted', if (p.screen) 'showing their screen' else if (p.connected && !p.cam) 'camera off'].join(', '), excludeSemantics: true, //
      // With only two of us it is clear who talks.
      child: Voice(label == null ? '' : p.uid, radius: radius, child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: LayoutBuilder(builder: (_, k) {
          final face = (k.biggest.shortestSide * .34).clamp(28.0, 112.0), tiny = k.maxWidth < 130;
          return Stack(fit: StackFit.expand, children: [
            ColoredBox(color: Tone.night.side),
            // Stays in place even when covered: in a browser it plays the sound.
            ValueListenableBuilder(valueListenable: p.video, builder: (_, v, _) => Transform(transform: zoom ?? Matrix4.identity(), child: RTCVideoView(p.video, objectFit: _fit(k.biggest, v)))),
            if (!p.connected || !p.cam)
              ColoredBox(
                color: Tone.night.raised,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Avatar(name, id: p.uid, size: face),
                  if (note != null && !tiny) Padding(padding: const EdgeInsets.only(top: s12), child: Text(note, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Colors.white))),
                ]),
              ),
            if (label != null || !p.mic)
              Positioned(
                left: 8, bottom: 8, right: label == null ? 8 : 48, //
                child: Align(alignment: Alignment.bottomLeft, child: _Tag(label ?? '', muted: !p.mic, screen: p.screen)),
              ),
          ]);
        }),
      )),
    );
  }

  /// Fills the space, unless that would cut away most of the picture.
  /// In a group a full tile matters more, as faces are small there already.
  RTCVideoViewObjectFit _fit(Size box, RTCVideoValue v) {
    if (p.screen) return RTCVideoViewObjectFit.RTCVideoViewObjectFitContain; // Every edge of it matters.
    if (v.width == 0 || v.height == 0 || box.isEmpty) return RTCVideoViewObjectFit.RTCVideoViewObjectFitCover;
    final a = box.aspectRatio, b = v.aspectRatio, seen = a < b ? a / b : b / a;
    return seen < (label == null ? .42 : .28) ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover;
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.muted = false, this.screen = false});
  final String text;
  final bool muted, screen;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: s8, vertical: s4),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(r12)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (screen) const Padding(padding: EdgeInsets.only(right: s8), child: Icon(LucideIcons.monitorUp, size: i12, color: Colors.white)),
      if (muted) const Icon(LucideIcons.micOff, size: i12, color: Colors.white),
      if (muted && text.isNotEmpty) const SizedBox(width: s8),
      if (text.isNotEmpty) Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: Colors.white))),
    ]),
  );
}

/// Everyone in a call with pictures. We are a small picture that can be moved to
/// any corner, and take a place of our own once there are four, or while
/// somebody is shown large.
///
/// Pictures change places when one is dragged onto another. Two fingers look
/// closer.
class Stage extends StatefulWidget {
  const Stage({super.key, required this.people, required this.name, required this.tag, this.bare = false});
  final List<Person> people;
  final String Function(String uid) name, tag;

  /// Without anything to press.
  final bool bare;
  @override
  State<Stage> createState() => _StageState();
}

class _StageState extends State<Stage> {
  static const _me = Arrangement.me;
  final a = Arrangement.i;
  Map<String, Rect> _at = const {};
  String? _held, _over; // whose picture is being moved, and onto whose
  Offset _by = Offset.zero;

  // A closer look at one picture.
  String? _near;
  double _scale = 1, _from = 1;
  Offset _shift = Offset.zero, _last = Offset.zero;
  bool _zooming = false;

  @override
  void initState() {
    super.initState();
    a.addListener(_changed);
  }

  void _changed() => mounted ? setState(() {}) : null;

  @override
  void dispose() {
    a.removeListener(_changed);
    super.dispose();
  }

  void _far() {
    _near = null;
    _scale = 1;
    _shift = Offset.zero;
  }

  /// Keeps the point under the fingers in place, and the picture's edges outside.
  void _zoom(String u, double to, Offset at, Offset moved) {
    final box = _at[u]!.size;
    if (_near != u) {
      _far();
      _near = u;
    }
    final next = to.clamp(1.0, 5.0), k = next / _scale;
    final s = at - (at - _shift) * k + moved;
    _scale = next;
    _shift = Offset(s.dx.clamp(box.width * (1 - next), 0), s.dy.clamp(box.height * (1 - next), 0));
    if (_scale <= 1.01) _far();
  }

  void _start(String u, ScaleStartDetails d, {required bool movable}) => setState(() {
    _last = d.localFocalPoint;
    _from = _near == u ? _scale : 1;
    _zooming = d.pointerCount > 1 || _near == u;
    if (!_zooming && movable) {
      _held = u;
      _by = Offset.zero;
    }
  });

  void _move(String u, ScaleUpdateDetails d) {
    // A second finger says that this was never about moving it.
    if (d.pointerCount > 1 && !_zooming) {
      _zooming = true;
      _held = _over = null;
    }
    if (_zooming) {
      if (u != _me) setState(() => _zoom(u, _from * d.scale, d.localFocalPoint, d.localFocalPoint - _last));
      _last = d.localFocalPoint;
    } else if (_held == u) {
      setState(() {
        _by += d.focalPointDelta;
        final at = _at[u]!.center + _by;
        _over = _at.entries.where((e) => e.key != u && e.value.contains(at)).firstOrNull?.key;
      });
    }
  }

  void _drop(String? big) {
    final u = _held, o = _over;
    setState(() {
      _held = _over = null;
      _zooming = false;
    });
    if (u != null && o != null) {
      feel();
      a.swap(u, o, big);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, k) {
    final people = widget.people, room = k.biggest, c = App.i.calls, seen = c.cameraOn || c.sharing;
    a._look(people);
    final by = {for (final p in people) p.uid: p};
    if (_near != null && !by.containsKey(_near)) _far();

    // Between two, one fills the page and the other is in the corner.
    final two = people.length == 1, large = a.big([...by.keys, if (seen) _me]);
    final own = !two && (people.length > 2 || seen && large != null);
    final ids = two ? [seen && large == _me ? _me : people.first.uid] : a.sort([...by.keys, if (own) _me]);
    final big = two ? null : a.big(ids);
    final corner = two ? (seen ? (ids.first == _me ? people.first.uid : _me) : null) : (seen && !own ? _me : null);
    if (big != null) {
      _at = spotlight(room, big, [for (final u in ids) if (u != big) u]);
    } else {
      final at = places(room, ids.length);
      _at = {for (final (i, u) in ids.indexed) u: at[i]};
    }
    final still = MediaQuery.disableAnimationsOf(context), time = still ? Duration.zero : const Duration(milliseconds: 280);

    // In a browser a view stays with the video it began with, so each needs its
    // own key: connections are replaced, and people leave.
    Key key(String u) => u == _me ? const ValueKey(_me) : ObjectKey(by[u]!.video);
    Widget picture(String u, {double radius = 18, bool small = false}) => u == _me
        ? SelfView(radius: radius, small: small)
        : Tile(
            by[u]!, name: widget.name(u), radius: radius, label: small || two ? null : widget.tag(u), //
            zoom: _near == u && !small ? (Matrix4.translationValues(_shift.dx, _shift.dy, 0)..scaleByDouble(_scale, _scale, 1, 1)) : null,
          );

    Widget placed(String u) {
      final held = _held == u, onto = _over == u, box = _at[u]!;
      return AnimatedPositioned.fromRect(
        key: key(u), rect: held ? box.shift(_by) : box, duration: held ? Duration.zero : time, curve: Curves.easeOutCubic, //
        child: Listener(
          // The wheel of a mouse, for a screen that is hard to read.
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && u != _me) setState(() => _zoom(u, (_near == u ? _scale : 1) * (e.scrollDelta.dy < 0 ? 1.18 : 1 / 1.18), e.localPosition, Offset.zero));
          },
          child: GestureDetector(
            onScaleStart: (d) => _start(u, d, movable: _at.length > 1),
            onScaleUpdate: (d) => _move(u, d),
            onScaleEnd: (_) => _drop(big),
            child: AnimatedScale(
              scale: held ? .94 : 1, duration: time, curve: Curves.easeOutBack, //
              child: Stack(fit: StackFit.expand, children: [
                picture(u),
                if (onto) DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(r20), border: Border.all(color: Colors.white, width: 3))),
                if (_at.length > 1 && !widget.bare && box.width > 90)
                  Positioned(
                    // Never under the small picture.
                    right: 0, top: corner != null && !a.low ? null : 0, bottom: corner != null && !a.low ? 0 : null, //
                    child: _Small(u == big ? 'Same size for everyone' : 'Make ${u == _me ? 'your picture' : widget.name(u)} larger', u == big ? LucideIcons.minimize2 : LucideIcons.maximize2, () {
                      _far();
                      a.enlarge(u == big ? null : u);
                    }),
                  ),
              ]),
            ),
          ),
        ),
      );
    }

    return Stack(clipBehavior: Clip.none, children: [
      // Whichever is being moved is above the others.
      for (final u in ids) if (u != _held) placed(u),
      if (_held != null && ids.contains(_held)) placed(_held!),
      if (corner != null)
        Positioned.fill(
          key: key(corner), //
          child: Corner(
            room, onTap: two ? () => a.enlarge(corner == _me ? _me : null) : null, //
            label: corner == _me ? 'Show your own picture large' : 'Show ${widget.name(corner)} large', child: picture(corner, radius: r12, small: true),
          ),
        ),
    ]);
  });
}

/// A small dark button on a picture.
class _Small extends StatelessWidget {
  const _Small(this.label, this.icon, this.onTap);
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Squish(
    child: IconButton(
      onPressed: onTap, padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 48, height: 48), //
      icon: Container(
        width: 32, height: 32, decoration: BoxDecoration(color: Colors.black.withValues(alpha: .5), shape: BoxShape.circle), //
        child: Icon(icon, size: i16, color: Colors.white, semanticLabel: label),
      ),
    ),
  );
}

/// Our own picture, or what we show instead of it.
class SelfView extends StatelessWidget {
  const SelfView({super.key, this.radius = r20, this.small = false});
  final double radius;
  final bool small;
  @override
  Widget build(BuildContext context) {
    final c = App.i.calls;
    // Drawn again whenever something changes, as the picture arrives later.
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ListenableBuilder(listenable: c, builder: (_, _) => Stack(fit: StackFit.expand, children: [
        ColoredBox(color: Tone.night.raised),
        if (c.sharing)
          // Never the screen itself, which would show itself for ever.
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.monitorUp, color: Colors.white, size: small ? i24 : i32, semanticLabel: 'You are sharing your screen'),
              if (!small) Padding(padding: EdgeInsets.fromLTRB(s16, s12, s16, s16), child: ExcludeSemantics(child: Text('You are sharing your screen', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Colors.white)))),
              if (small) const SizedBox(height: s8),
              FilledButton(
                onPressed: c.stopSharing, //
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, minimumSize: const Size(s64, reach), padding: const EdgeInsets.symmetric(horizontal: s16)),
                child: const Text('Stop'),
              ),
            ]),
          )
        else if (c.cameraOn)
          ExcludeSemantics(child: RTCVideoView(c.local, mirror: c.front, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))
        else
          const Center(child: Icon(LucideIcons.videoOff, color: Colors.white, size: i24, semanticLabel: 'Your camera is off')),
      ])),
    );
  }
}

/// A small picture in a corner, usually our own. Let go, it slides to the nearest
/// one. A tap makes it the large one, where there are only two.
class Corner extends StatefulWidget {
  const Corner(this.room, {super.key, required this.child, required this.label, this.onTap});
  final Size room;
  final Widget child;
  final String label;
  final VoidCallback? onTap;
  @override
  State<Corner> createState() => _CornerState();
}

class _CornerState extends State<Corner> {
  final _a = Arrangement.i;
  Offset? _held;

  @override
  Widget build(BuildContext context) {
    final r = widget.room, wide = r.width > r.height;
    final size = wide ? const Size(168, 104) : const Size(96, 136);
    const edge = 10.0;
    final maxX = (r.width - size.width - edge).clamp(edge, double.infinity), maxY = (r.height - size.height - edge).clamp(edge, double.infinity);
    final at = _held ?? Offset(_a.right ? maxX : edge, _a.low ? maxY : edge);
    return Stack(clipBehavior: Clip.none, children: [
      AnimatedPositioned(
        left: at.dx, top: at.dy, width: size.width, height: size.height, //
        duration: _held != null || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOutCubic,
        child: Semantics(container: true, button: widget.onTap != null, label: widget.onTap == null ? null : widget.label, onTap: widget.onTap, child: GestureDetector(
          excludeFromSemantics: true, onTap: widget.onTap, //
          onPanStart: (_) => setState(() => _held = at),
          onPanUpdate: (d) => setState(() => _held = Offset((_held!.dx + d.delta.dx).clamp(edge, maxX), (_held!.dy + d.delta.dy).clamp(edge, maxY))),
          onPanCancel: () => setState(() => _held = null),
          onPanEnd: (_) {
            final to = _held!;
            setState(() => _held = null);
            _a.corner(right: to.dx > (edge + maxX) / 2, low: to.dy > (edge + maxY) / 2);
          },
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(r12), border: Border.all(color: Colors.white.withValues(alpha: .28))),
            child: widget.child,
          ),
        )),
      ),
    ]);
  }
}

/// What the small window above other apps shows: the others, and nothing to
/// press. The phone adds its own buttons.
class PipGate extends StatefulWidget {
  const PipGate({super.key, required this.child});
  final Widget child;
  @override
  State<PipGate> createState() => _PipGateState();
}

class _PipGateState extends State<PipGate> {
  Size? _full;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, k) => ListenableBuilder(
    listenable: Listenable.merge([App.i.pip, App.i.calls]),
    builder: (c, _) {
      final small = App.i.pip.value, size = small ? _full ?? k.biggest : k.biggest;
      // The window shrinks a moment before we are told why.
      if (!small && k.biggest.shortestSide > 300) _full = k.biggest;
      return Stack(children: [
        // The pages keep the size they had, so that nothing moves meanwhile.
        Positioned.fill(
          child: Offstage(
            offstage: small,
            child: OverflowBox(
              alignment: Alignment.topLeft, minWidth: size.width, maxWidth: size.width, minHeight: size.height, maxHeight: size.height, //
              child: MediaQuery(data: small ? MediaQuery.of(c).copyWith(size: size) : MediaQuery.of(c), child: widget.child),
            ),
          ),
        ),
        if (small) const Positioned.fill(child: PipCall()),
      ]);
    },
  ));
}

class PipCall extends StatelessWidget {
  const PipCall({super.key});
  @override
  Widget build(BuildContext context) {
    final c = App.i.calls, people = c.others.where((p) => p.met).toList();
    return Material(
      color: Colors.black,
      child: people.isEmpty
          ? Center(child: Text(c.phase == CallPhase.idle ? 'Call ended' : 'Calling…', style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Colors.white)))
          : LayoutBuilder(builder: (_, k) {
              final at = places(k.biggest, people.length, gap: 2);
              return Stack(children: [for (final (i, p) in people.indexed) Positioned.fromRect(key: ObjectKey(p.video), rect: at[i], child: _Named(p))]);
            }),
    );
  }
}

/// A tile that finds out by itself whose it is.
class _Named extends StatefulWidget {
  const _Named(this.p);
  final Person p;
  @override
  State<_Named> createState() => _NamedState();
}

class _NamedState extends State<_Named> {
  String _name = '';
  @override
  void initState() {
    super.initState();
    App.i.calls.nameOf(widget.p.uid).then((n) => mounted ? setState(() => _name = n) : null);
  }

  @override
  Widget build(BuildContext context) => Tile(widget.p, name: _name, radius: 0);
}
