import 'dart:async';
import 'dart:math' show max, min;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/aside.dart';
import '../core/checks.dart';
import '../core/photo.dart' show photoPixels;
import '../platform/platform.dart';
import 'face.dart';
import 'theme.dart';
import 'widgets.dart';

/// Decodes a picture no larger than [side] pixels along its longer side.
Future<ui.Image> decodeWithin(Uint8List raw, int side) async {
  final c = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(raw),
    getTargetSize: (w, h) => w >= h ? ui.TargetImageSize(width: min(w, side)) : ui.TargetImageSize(height: min(h, side)),
  );
  return (await c.getNextFrame()).image;
}

/// One of our pictures to put behind messages, or null when none was picked.
/// Redrawn from its pixels, so nothing hidden in the original is kept.
Future<Uint8List?> pickBehind() async {
  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, requestFullMetadata: false);
  if (f == null) return null;
  try {
    final p = await decodeWithin(await f.readAsBytes(), 1200), data = await jpegOf(p, most: 320 << 10);
    p.dispose();
    return data;
  } catch (_) {
    throw const FormatException('That picture cannot be opened. Try another one.');
  } finally {
    unawaited(forgetPicked());
  }
}

/// A picture as a JPEG small enough for a profile, or for [most] bytes.
Future<Uint8List> jpegOf(ui.Image p, {int most = maxPhoto}) async {
  final raw = (await p.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  return apart(_squeeze, (p.width, p.height, raw.buffer.asUint8List(), most));
}

Uint8List _squeeze((int, int, Uint8List, int) a) {
  final (w, h, raw, most) = a;
  final pixels = img.Image.fromBytes(width: w, height: h, bytes: raw.buffer, numChannels: 4);
  Uint8List data;
  var quality = 88;
  do {
    data = img.encodeJpg(pixels, quality: quality);
    quality -= 12;
  } while (data.length > most && quality > 10);
  return data;
}

/// Changes our own photo, or a group's. Shows what is possible first.
Future<void> changePhoto(BuildContext c, String id, {bool group = false}) async {
  final e = App.i.engine;
  final pick = await pickOne(c, [
    const Pick(LucideIcons.image, 'Choose a photo', 0),
    if (!kIsWeb) const Pick(LucideIcons.camera, 'Take a photo', 1),
    const Pick(LucideIcons.smile, 'Make a face', 4),
    if (e.photo(id) != null) const Pick(LucideIcons.expand, 'View photo', 3),
    if (e.photo(id) != null) const Pick(LucideIcons.trash2, 'Remove photo', 2, danger: true),
  ]);
  if (pick == null || !c.mounted) return;
  if (pick == 3) return viewPhoto(c, id, '');
  if (pick == 4) return go(c, FaceMaker(id));
  await attempt(c, () async {
    if (pick == 2) return e.setPhoto(id, null);
    final f = await ImagePicker().pickImage(source: pick == 1 ? ImageSource.camera : ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, requestFullMetadata: false);
    if (f == null) return;
    final ui.Image picture;
    try {
      picture = await decodeWithin(await f.readAsBytes(), 1600);
    } catch (_) {
      throw const FormatException('That picture cannot be opened. Try another one.');
    } finally {
      unawaited(forgetPicked());
    }
    if (!c.mounted) return;
    final data = await go<Uint8List>(c, _Crop(picture, group: group), full: true);
    picture.dispose();
    if (data != null) await e.setPhoto(id, data);
  });
}

/// Shows someone's photo large.
Future<void> viewPhoto(BuildContext c, String id, String name) async {
  final data = App.i.engine.photo(id);
  if (data == null) return;
  await showDialog<void>(
    context: c, barrierColor: const Color(0xD9000000), //
    builder: (c) => GestureDetector(
      onTap: () => Navigator.pop(c),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(s24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400, maxHeight: 400),
            child: ClipRRect(borderRadius: BorderRadius.circular(r20), child: AspectRatio(aspectRatio: 1, child: Image.memory(data, fit: BoxFit.cover, cacheWidth: 640, filterQuality: FilterQuality.medium, semanticLabel: name.isEmpty ? 'Photo' : 'Photo of $name'))),
          ),
        ),
      ),
    ),
  );
}

/// Move and zoom a picture under the shape it will have.
class _Crop extends StatefulWidget {
  const _Crop(this.picture, {required this.group});
  final ui.Image picture;
  final bool group;
  @override
  State<_Crop> createState() => _CropState();
}

class _CropState extends State<_Crop> {
  static const _out = 320;
  final _at = TransformationController();
  double _side = 0;
  bool _busy = false;

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  /// How large the picture is drawn so that its shorter side fills the frame.
  Size _drawn(double side) {
    final p = widget.picture, k = side / min(p.width, p.height);
    return Size(p.width * k, p.height * k);
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    final p = widget.picture, k = p.width / _drawn(_side).width;
    final a = _at.toScene(Offset.zero), b = _at.toScene(Offset(_side, _side));
    final rec = ui.PictureRecorder(), to = Rect.fromLTWH(0, 0, _out.toDouble(), _out.toDouble());
    Canvas(rec)
      ..drawRect(to, Paint()..color = Colors.white)
      ..drawImageRect(p, Rect.fromLTRB(a.dx * k, a.dy * k, b.dx * k, b.dy * k), to, Paint()..filterQuality = FilterQuality.high);
    final small = await rec.endRecording().toImage(_out, _out);
    // Redrawn from its pixels, so nothing hidden in the original comes along.
    final data = await jpegOf(small);
    small.dispose();
    if (mounted) Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) {
    final night = buildTheme(Brightness.dark, App.i.accent.value);
    return Theme(
      data: night,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, titleSpacing: 4, title: const Text('Move and zoom')),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: LayoutBuilder(builder: (c, k) {
                final side = max(120.0, min(min(k.maxWidth, k.maxHeight) - 32, 460.0));
                if (side != _side) {
                  _side = side;
                  final d = _drawn(side);
                  _at.value = Matrix4.translationValues((side - d.width) / 2, (side - d.height) / 2, 0);
                }
                final d = _drawn(side);
                return Center(
                  child: SizedBox.square(
                    dimension: side,
                    child: Stack(fit: StackFit.expand, children: [
                      InteractiveViewer(
                        transformationController: _at, constrained: false, minScale: 1, maxScale: 6, //
                        child: SizedBox(width: d.width, height: d.height, child: RawImage(image: widget.picture, fit: BoxFit.fill, filterQuality: FilterQuality.medium)),
                      ),
                      IgnorePointer(child: CustomPaint(painter: _Frame(widget.group))),
                    ]),
                  ),
                );
              }),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(s16, s12, s16, s24),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(width: 140, child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))),
                const SizedBox(width: s8),
                SizedBox(width: 140, child: FilledButton(onPressed: _busy ? null : _use, child: Text(_busy ? 'Saving…' : 'Use photo'))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Darkens what will be cut off.
/// Whether this is a small picture with nothing around its subject, as stickers
/// are. Photos and screenshots never are.
Future<bool> cutOut(Uint8List d) async {
  final n = photoPixels(d);
  if (n == 0 || n > 1024 * 1024) return false;
  final p = await decodeWithin(d, 256);
  try {
    final px = (await p.toByteData())!;
    var clear = 0;
    for (var i = 3; i < px.lengthInBytes; i += 4) {
      if (px.getUint8(i) < 16) clear++;
    }
    return clear * 20 > p.width * p.height;
  } finally {
    p.dispose();
  }
}

class _Frame extends CustomPainter {
  _Frame(this.group);
  final bool group;
  @override
  void paint(Canvas c, Size s) {
    final all = Offset.zero & s, hole = RRect.fromRectAndRadius(all.deflate(1), Radius.circular(group ? s.width * .26 : s.width / 2));
    c.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(all)
        ..addRRect(hole),
      Paint()..color = const Color(0x99000000),
    );
    c.drawRRect(
      hole,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: .8),
    );
  }

  @override
  bool shouldRepaint(_Frame o) => o.group != group;
}
