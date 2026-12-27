import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'theme.dart';
import 'widgets.dart';

/// Whoever is best shown when there is room for one.
Person? foremost(List<Person> all) => all.where((p) => p.connected && p.cam).firstOrNull ?? all.where((p) => p.connected).firstOrNull ?? all.firstOrNull;

/// Where [n] pictures go in a space: side by side along its longer side, and
/// two by two from four on.
List<Rect> places(Size s, int n, {double gap = 6}) {
  if (n < 1) return const [];
  final wide = s.width > s.height;
  final across = n > 3 ? 2 : (wide ? n : 1), down = (n / across).ceil();
  final w = (s.width - gap * (across - 1)) / across, h = (s.height - gap * (down - 1)) / down;
  return [for (var i = 0; i < n; i++) Rect.fromLTWH((i % across) * (w + gap), (i ~/ across) * (h + gap), w, h)];
}

/// One person's picture, or their face while there is none to show.
class Tile extends StatelessWidget {
  const Tile(this.p, {super.key, this.name = '', this.label, this.radius = 18});
  final Person p;
  final String name;

  /// Written in the corner. Left out when there is nobody to confuse them with.
  final String? label;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final note = p.connected ? null : (p.met ? 'Reconnecting…' : 'Connecting…');
    return Semantics(
      container: true, label: [name, ?note, if (!p.mic) 'muted', if (p.connected && !p.cam) 'camera off'].join(', '), excludeSemantics: true, //
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: LayoutBuilder(builder: (_, k) {
          final face = (k.biggest.shortestSide * .34).clamp(28.0, 112.0), tiny = k.maxWidth < 130;
          return Stack(fit: StackFit.expand, children: [
            ColoredBox(color: Tone.night.side),
            // Stays in place even when covered: in a browser it plays the sound.
            ValueListenableBuilder(valueListenable: p.video, builder: (_, v, _) => RTCVideoView(p.video, objectFit: _fit(k.biggest, v))),
            if (!p.connected || !p.cam)
              ColoredBox(
                color: Tone.night.raised,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Avatar(name, id: p.uid, size: face),
                  if (note != null && !tiny) Padding(padding: const EdgeInsets.only(top: 12), child: Text(note, style: const TextStyle(color: Colors.white, fontSize: 13))),
                ]),
              ),
            if (label != null || !p.mic)
              Positioned(
                left: 8, bottom: 8, right: 8, //
                child: Align(alignment: Alignment.bottomLeft, child: _Tag(label ?? '', muted: !p.mic)),
              ),
          ]);
        }),
      ),
    );
  }

  /// Fills the space, unless that would cut away most of the picture.
  /// In a group a full tile matters more, as faces are small there already.
  RTCVideoViewObjectFit _fit(Size box, RTCVideoValue v) {
    if (v.width == 0 || v.height == 0 || box.isEmpty) return RTCVideoViewObjectFit.RTCVideoViewObjectFitCover;
    final a = box.aspectRatio, b = v.aspectRatio, seen = a < b ? a / b : b / a;
    return seen < (label == null ? .42 : .28) ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover;
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.muted = false});
  final String text;
  final bool muted;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(11)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (muted) const Icon(LucideIcons.micOff, size: 13, color: Colors.white),
      if (muted && text.isNotEmpty) const SizedBox(width: 6),
      if (text.isNotEmpty) Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5, height: 1.2))),
    ]),
  );
}

/// Everyone in a video call. We are a small picture that can be moved to any
/// corner, and take a place of our own once there are four.
class Stage extends StatefulWidget {
  const Stage({super.key, required this.people, required this.name, required this.tag});
  final List<Person> people;
  final String Function(String uid) name, tag;
  @override
  State<Stage> createState() => _StageState();
}

class _StageState extends State<Stage> {
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, k) {
    final people = widget.people, room = k.biggest, own = people.length > 2;
    final at = places(room, people.length + (own ? 1 : 0));
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260);
    return Stack(clipBehavior: Clip.none, children: [
      for (final (i, p) in people.indexed)
        // In a browser a view stays with the video it began with, so each needs
        // its own key: connections are replaced, and people leave.
        AnimatedPositioned.fromRect(
          key: ObjectKey(p.video), rect: at[i], duration: time, curve: Curves.easeOutCubic, //
          child: Tile(p, name: widget.name(p.uid), label: people.length > 1 ? widget.tag(p.uid) : null),
        ),
      if (own) AnimatedPositioned.fromRect(key: const ValueKey('me'), rect: at.last, duration: time, curve: Curves.easeOutCubic, child: const SelfView()),
      if (!own && App.i.calls.cameraOn) Positioned.fill(key: const ValueKey('corner'), child: SelfCorner(room)),
    ]);
  });
}

/// Our own picture, with the button that turns the camera around.
class SelfView extends StatelessWidget {
  const SelfView({super.key, this.radius = 18});
  final double radius;
  @override
  Widget build(BuildContext context) {
    final c = App.i.calls;
    // Drawn again whenever something changes, as the picture arrives later.
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ListenableBuilder(listenable: c, builder: (_, _) => Stack(fit: StackFit.expand, children: [
        ColoredBox(color: Tone.night.raised),
        if (c.cameraOn)
          ExcludeSemantics(child: RTCVideoView(c.local, mirror: c.front, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))
        else
          const Center(child: Icon(LucideIcons.videoOff, color: Colors.white, size: 22, semanticLabel: 'Your camera is off')),
        if (c.cameraOn && !kIsWeb)
          Positioned(
            right: 0, bottom: 0, //
            child: IconButton(
              onPressed: c.flipCamera, padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 48, height: 48), //
              icon: Container(
                width: 32, height: 32, decoration: BoxDecoration(color: Colors.black.withValues(alpha: .5), shape: BoxShape.circle), //
                child: const Icon(LucideIcons.switchCamera, size: 16, color: Colors.white, semanticLabel: 'Flip camera'),
              ),
            ),
          ),
      ])),
    );
  }
}

/// Our own picture in a corner. Let go, it slides to the nearest one.
class SelfCorner extends StatefulWidget {
  const SelfCorner(this.room, {super.key});
  final Size room;
  @override
  State<SelfCorner> createState() => _SelfCornerState();
}

class _SelfCornerState extends State<SelfCorner> {
  static bool _right = true, _low = false; // Kept while the call page comes and goes.
  Offset? _held;

  @override
  Widget build(BuildContext context) {
    final r = widget.room, wide = r.width > r.height;
    final size = wide ? const Size(168, 104) : const Size(96, 136);
    const edge = 10.0;
    final maxX = (r.width - size.width - edge).clamp(edge, double.infinity), maxY = (r.height - size.height - edge).clamp(edge, double.infinity);
    final at = _held ?? Offset(_right ? maxX : edge, _low ? maxY : edge);
    return Stack(clipBehavior: Clip.none, children: [
      AnimatedPositioned(
        left: at.dx, top: at.dy, width: size.width, height: size.height, //
        duration: _held != null || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOutCubic,
        child: GestureDetector(
          onPanStart: (_) => setState(() => _held = at),
          onPanUpdate: (d) => setState(() => _held = Offset((_held!.dx + d.delta.dx).clamp(edge, maxX), (_held!.dy + d.delta.dy).clamp(edge, maxY))),
          onPanCancel: () => setState(() => _held = null),
          onPanEnd: (_) => setState(() {
            _right = _held!.dx > (edge + maxX) / 2;
            _low = _held!.dy > (edge + maxY) / 2;
            _held = null;
          }),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .28))),
            child: const SelfView(radius: 14),
          ),
        ),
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
          ? Center(child: Text(c.phase == CallPhase.idle ? 'Call ended' : 'Calling…', style: const TextStyle(color: Colors.white, fontSize: 13)))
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
