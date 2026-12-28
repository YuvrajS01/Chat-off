import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart' show Msg, moods;
import 'photo.dart' show jpegOf;
import 'play.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// The colour of a made face that comes closest to the one [id] was given.
int colorOf(String id) {
  final h = Tone.hueOf(id);
  double off(int i) {
    final d = (HSLColor.fromColor(faceColors[i].$1).hue - h).abs();
    return d > 180 ? 360 - d : d;
  }

  // Black, the last one, is nobody's to begin with.
  return List.generate(faceColors.length - 1, (i) => i).reduce((a, b) => off(b) < off(a) ? b : a);
}

/// The face we made, or the one we were given.
Future<(Face, int)> ourFace() async {
  final e = App.i.engine, kept = (await e.db.get('face'))?.split(',').map(int.tryParse).toList();
  return kept == null ? (faceOf(e.uid), colorOf(e.uid)) : faceFrom(kept);
}

/// A drawn face cut out like a sticker.
class FaceSticker extends StatelessWidget {
  const FaceSticker(this.face, this.color, this.mood, {super.key, required this.size});
  final Face face;
  final int color, mood;
  final double size;
  @override
  Widget build(BuildContext context) {
    final (back, front, _) = faceColors[color];
    final dark = Tone.of(context).dark;
    return Container(
      width: size, height: size, padding: EdgeInsets.all(size * .045), //
      decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(dark ? 0x66000000 : 0x2916181D), blurRadius: size * .08, offset: Offset(0, size * .02))]),
      child: DecoratedBox(decoration: BoxDecoration(color: back, shape: BoxShape.circle), child: CustomPaint(size: Size.infinite, painter: FacePainter.of(inMood(face, mood), front, back, mood: mood))),
    );
  }
}

/// A sticker in a chat. It wobbles when poked.
class StickerCard extends StatefulWidget {
  const StickerCard(this.m, {super.key, required this.fresh});
  final Msg m;

  /// Just arrived, so it may make an entrance.
  final bool fresh;
  @override
  State<StickerCard> createState() => _StickerCardState();
}

class _StickerCardState extends State<StickerCard> {
  int _n = 0;
  @override
  Widget build(BuildContext context) {
    final (face, color) = faceFrom(widget.m.body['f'] as List);
    final mood = widget.m.body['m'] as int;
    return Semantics(
      image: true, label: 'Sticker: ${moods[mood]}', //
      child: GestureDetector(
        excludeFromSemantics: true,
        onTap: () {
          feel();
          setState(() => _n++);
        },
        child: Padding(padding: const EdgeInsets.all(s4), child: Spring(on: _n, first: widget.fresh, from: .6, child: FaceSticker(face, color, mood, size: 128))),
      ),
    );
  }
}

/// Shows our face in every mood. True once one was sent.
Future<bool> sendSticker(BuildContext c, String chat) async {
  while (true) {
    final (face, color) = await ourFace();
    if (!c.mounted) return false;
    final pick = await popover<int>(c, width: 344, (c) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(s12, s8, s12, s16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        LayoutBuilder(
          builder: (c, k) => Wrap(runSpacing: s12, children: [
            for (final (i, name) in moods.indexed)
              SizedBox(
                width: (k.maxWidth / 4).floorToDouble(),
                child: Semantics(
                  button: true, label: name, excludeSemantics: true, onTap: () => Navigator.pop(c, i), //
                  child: Tooltip(message: name, child: Squish(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => Navigator.pop(c, i), child: Center(child: FaceSticker(face, color, i, size: 66))))),
                ),
              ),
          ]),
        ),
        const SizedBox(height: s16),
        TextButton.icon(onPressed: () => Navigator.pop(c, -1), icon: const Icon(LucideIcons.pencil, size: i16), label: const Text('Change my face')),
      ]),
    ));
    if (pick == null || !c.mounted) return false;
    if (pick >= 0) return attempt(c, () => App.i.engine.sendFace(chat, faceAs(face, color), pick));
    await go(c, FaceMaker(App.i.engine.uid, stickers: true));
    if (!c.mounted) return false;
  }
}

/// Puts a face together to use as a photo. It is sent and kept like any other
/// photo, so everyone sees it, whatever version they have.
class FaceMaker extends StatefulWidget {
  const FaceMaker(this.id, {super.key, this.stickers = false});
  final String id;

  /// Only changes the face on our stickers, and leaves the photo alone.
  final bool stickers;
  @override
  State<FaceMaker> createState() => _FaceMakerState();
}

class _FaceMakerState extends State<FaceMaker> {
  late Face _face = faceOf(widget.id);
  late int _color = colorOf(widget.id);
  int _n = 0;
  bool _busy = false;

  void _set({int? eyes, int? mouth, bool? blush, Extra? extra}) => setState(() {
    _n++;
    _face = (eyes: eyes ?? _face.eyes, mouth: mouth ?? _face.mouth, blush: blush ?? _face.blush, extra: extra ?? _face.extra, side: _face.side, tilt: _face.tilt);
  });

  void _shuffle() {
    HapticFeedback.lightImpact();
    final r = Random();
    setState(() {
      _n++;
      _color = (_color + 1 + r.nextInt(faceColors.length - 1)) % faceColors.length;
      _face = (eyes: r.nextInt(eyeKinds), mouth: r.nextInt(mouthKinds), blush: r.nextInt(3) == 0, extra: Extra.values[r.nextInt(Extra.values.length)], side: (r.nextInt(5) - 2) * .012, tilt: (r.nextInt(7) - 3) * .05);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.id == App.i.engine.uid) unawaited(_ours());
  }

  /// Goes on from the one we made before.
  Future<void> _ours() async {
    final (f, color) = await ourFace();
    if (mounted && _n == 0) {
      setState(() {
        _face = f;
        _color = color;
      });
    }
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () async {
      if (widget.id == App.i.engine.uid) await App.i.engine.db.set('face', faceAs(_face, _color).join(','));
      if (widget.stickers) return;
      const side = 320.0;
      final (back, front, _) = faceColors[_color];
      final rec = ui.PictureRecorder(), c = Canvas(rec)..drawColor(back, BlendMode.src);
      FacePainter.of(_face, front, back).paint(c, const Size.square(side));
      final p = rec.endRecording(), img = await p.toImage(side.toInt(), side.toInt());
      p.dispose();
      final data = await jpegOf(img);
      img.dispose();
      await App.i.engine.setPhoto(widget.id, data);
    });
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    if (!widget.stickers) toast(context, 'Looking good');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final (back, front, _) = faceColors[_color];
    Widget tile(String label, bool on, VoidCallback pick, Widget child) => Semantics(
      button: true, selected: on, label: label, excludeSemantics: true, onTap: pick, //
      child: Tooltip(
        message: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(r12),
          onTap: pick,
          child: Container(
            width: 54, height: 54, padding: const EdgeInsets.all(s4), //
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(r12), border: Border.all(color: on ? t.ink : Colors.transparent, width: 2)),
            child: child,
          ),
        ),
      ),
    );
    Widget face(Face f) => DecoratedBox(decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(r8)), child: CustomPaint(size: Size.infinite, painter: FacePainter.of(f, front, back)));
    Face like({int? eyes, int? mouth, Extra? extra}) => (eyes: eyes ?? _face.eyes, mouth: mouth ?? _face.mouth, blush: false, extra: extra ?? Extra.none, side: 0, tilt: 0);
    Widget row(String title, List<Widget> all) => Padding(
      padding: const EdgeInsets.only(bottom: s16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Semantics(header: true, child: Text(title, style: x.labelLarge)), const SizedBox(height: s4), Wrap(spacing: s2, runSpacing: s2, children: all)]),
    );
    return Panel(title: widget.stickers ? 'Your face on stickers' : 'Make a face', children: [
      Center(
        child: Semantics(
          button: true, label: 'Surprise me', excludeSemantics: true, onTap: _shuffle, //
          child: GestureDetector(
            onTap: _shuffle,
            child: Spring(
              on: _n, from: .82, //
              child: Container(width: 168, height: 168, decoration: BoxDecoration(color: back, shape: BoxShape.circle), child: CustomPaint(painter: FacePainter.of(_face, front, back))),
            ),
          ),
        ),
      ),
      const SizedBox(height: s16),
      Wrap(alignment: WrapAlignment.center, spacing: s8, runSpacing: s8, children: [
        OutlinedButton.icon(onPressed: _shuffle, icon: const Icon(LucideIcons.dices, size: i20), label: const Text('Surprise me')), //
        FilledButton(onPressed: _busy ? null : _use, child: const Text('Use this face')),
      ]),
      const SizedBox(height: s24),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          row('Colour', [
            for (final (i, (b, f, name)) in faceColors.indexed)
              tile(name, i == _color, () => setState(() => _color = i), DecoratedBox(decoration: BoxDecoration(color: b, borderRadius: BorderRadius.circular(r8)), child: Center(child: Container(width: 12, height: 12, decoration: BoxDecoration(color: f, shape: BoxShape.circle))))),
          ]),
          row('Wearing', [for (final e in Extra.values) tile(e.label, e == _face.extra, () => _set(extra: e), face(like(extra: e)))]),
          row('Eyes', [for (var i = 0; i < eyeKinds; i++) tile('Eyes ${i + 1}', i == _face.eyes, () => _set(eyes: i), face(like(eyes: i)))]),
          row('Mouth', [for (var i = 0; i < mouthKinds; i++) tile('Mouth ${i + 1}', i == _face.mouth, () => _set(mouth: i), face(like(mouth: i)))]),
        ]),
      ),
      Group(children: [SwitchListTile(title: const Text('Rosy cheeks'), value: _face.blush, onChanged: (v) => _set(blush: v))]),
    ]);
  }
}
