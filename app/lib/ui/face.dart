import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'photo.dart' show jpegOf;
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// Puts a face together to use as a photo. It is sent and kept like any other
/// photo, so everyone sees it, whatever version they have.
class FaceMaker extends StatefulWidget {
  const FaceMaker(this.id, {super.key});
  final String id;
  @override
  State<FaceMaker> createState() => _FaceMakerState();
}

class _FaceMakerState extends State<FaceMaker> {
  static const _colors = [
    (Color(0xFFDCE6FB), Color(0xFF22418F), 'Blue'), (Color(0xFFE8DEFA), Color(0xFF55308F), 'Violet'), (Color(0xFFFBDDE4), Color(0xFF972845), 'Pink'), (Color(0xFFFCE3CF), Color(0xFF8A3E0E), 'Peach'), //
    (Color(0xFFFBEDBF), Color(0xFF6B4E00), 'Yellow'), (Color(0xFFD6F0DB), Color(0xFF1C6232), 'Green'), (Color(0xFFCFEEEB), Color(0xFF115E58), 'Teal'), (Color(0xFF2A2A2E), Color(0xFFF4F4F5), 'Black'),
  ];

  late Face _face = faceOf(widget.id);
  late int _color = widget.id.codeUnits.fold(0, (a, c) => a + c) % _colors.length;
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
      _color = (_color + 1 + r.nextInt(_colors.length - 1)) % _colors.length;
      _face = (eyes: r.nextInt(eyeKinds), mouth: r.nextInt(mouthKinds), blush: r.nextInt(3) == 0, extra: Extra.values[r.nextInt(Extra.values.length)], side: (r.nextInt(5) - 2) * .012, tilt: (r.nextInt(7) - 3) * .05);
    });
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () async {
      const side = 320.0;
      final (back, front, _) = _colors[_color];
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
    toast(context, 'Looking good');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final (back, front, _) = _colors[_color];
    Widget tile(String label, bool on, VoidCallback pick, Widget child) => Semantics(
      button: true, selected: on, label: label, excludeSemantics: true, onTap: pick, //
      child: Tooltip(
        message: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: pick,
          child: Container(
            width: 54, height: 54, padding: const EdgeInsets.all(4), //
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: on ? t.ink : Colors.transparent, width: 2)),
            child: child,
          ),
        ),
      ),
    );
    Widget face(Face f) => DecoratedBox(decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(9)), child: CustomPaint(size: Size.infinite, painter: FacePainter.of(f, front, back)));
    Face like({int? eyes, int? mouth, Extra? extra}) => (eyes: eyes ?? _face.eyes, mouth: mouth ?? _face.mouth, blush: false, extra: extra ?? Extra.none, side: 0, tilt: 0);
    Widget row(String title, List<Widget> all) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Semantics(header: true, child: Text(title, style: x.labelLarge)), const SizedBox(height: 6), Wrap(spacing: 2, runSpacing: 2, children: all)]),
    );
    return Panel(title: 'Make a face', children: [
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
      const SizedBox(height: 16),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        OutlinedButton.icon(onPressed: _shuffle, icon: const Icon(LucideIcons.dices, size: 18), label: const Text('Surprise me')), const SizedBox(width: 10), //
        FilledButton(onPressed: _busy ? null : _use, child: const Text('Use this face')),
      ]),
      const SizedBox(height: 26),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          row('Colour', [
            for (final (i, (b, f, name)) in _colors.indexed)
              tile(name, i == _color, () => setState(() => _color = i), DecoratedBox(decoration: BoxDecoration(color: b, borderRadius: BorderRadius.circular(9)), child: Center(child: Container(width: 12, height: 12, decoration: BoxDecoration(color: f, shape: BoxShape.circle))))),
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
