import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'draw.dart';
import 'photo.dart' show decodeWithin;
import 'theme.dart';
import 'widgets.dart';

enum _Mode { hide, draw, crop }

/// Something done to a photo: a line, or squares that hide what is below.
sealed class _Mark {
  void paint(Canvas c);
}

class _Line extends _Mark {
  _Line(this.stroke);
  final Stroke stroke;
  @override
  void paint(Canvas c) => paintStroke(c, stroke);
}

/// The colours of the squares are drawn by lot. Averaging or blurring what is
/// below would look the same, but can sometimes be worked back to a face or a
/// number.
class _Blocks extends _Mark {
  _Blocks(this.side, this.tint);
  final double side;
  final Color tint;
  final cells = <(int, int), Color>{};
  static final _lot = Random.secure();

  void rub(Offset from, Offset to) {
    final steps = max(1, ((to - from).distance / (side / 2)).ceil());
    for (var i = 0; i <= steps; i++) {
      final p = Offset.lerp(from, to, i / steps)!, r = side * 1.1;
      for (var x = ((p.dx - r) / side).floor(); x <= ((p.dx + r) / side).floor(); x++) {
        for (var y = ((p.dy - r) / side).floor(); y <= ((p.dy + r) / side).floor(); y++) {
          cells.putIfAbsent((x, y), () => Color.lerp(tint, _lot.nextBool() ? Colors.black : Colors.white, _lot.nextDouble() * .38)!);
        }
      }
    }
  }

  @override
  void paint(Canvas c) {
    for (final MapEntry(key: (x, y), value: color) in cells.entries) {
      // A little larger than their place, or the photo shines through the seams.
      c.drawRect(Rect.fromLTWH(x * side - .5, y * side - .5, side + 1, side + 1), Paint()..color = color);
    }
  }
}

typedef _Version = ({ui.Image picture, List<_Mark> marks});

/// Hide parts of a photo, draw on it, cut it or turn it, before it is sent.
/// Gives back a new picture made from the pixels that are left.
class Retouch extends StatefulWidget {
  const Retouch(this.picture, {super.key, required this.png});

  /// Ours from here on.
  final ui.Image picture;

  /// For screenshots, whose letters a JPEG would smudge.
  final bool png;

  static Future<Uint8List?> open(BuildContext c, Uint8List data, {required bool png}) async {
    final ui.Image p;
    try {
      p = await decodeWithin(data, 2048);
    } catch (_) {
      throw const FormatException('That picture cannot be opened here. You can still send it.');
    }
    if (!c.mounted) return null;
    return go<Uint8List>(c, Retouch(p, png: png), full: true);
  }

  @override
  State<Retouch> createState() => _RetouchState();
}

class _RetouchState extends State<Retouch> {
  static const _inks = [
    ('Red', Color(0xFFE11D48)), ('Yellow', Color(0xFFFACC15)), ('Green', Color(0xFF16A34A)), //
    ('Blue', Color(0xFF2563EB)), ('White', Color(0xFFFFFFFF)), ('Black', Color(0xFF171717)),
  ];
  late var _picture = widget.picture;
  var _marks = <_Mark>[];

  /// How it was before it was cut or turned.
  final _past = <_Version>[];
  ui.Picture? _kept;
  final _now = ValueNotifier(0);
  final _zoom = TransformationController();
  var _mode = _Mode.hide;
  Color _ink = _inks.first.$2, _tint = const Color(0xFF808080);
  _Mark? _mark;
  final _fingers = <int>{};
  Offset _last = Offset.zero;

  /// Points on the screen for each pixel, when not zoomed in.
  double _fit = 1;
  Rect? _cut;

  /// Which sides of the frame move with the finger.
  ({bool l, bool t, bool r, bool b})? _pull;
  bool _busy = false;

  Rect get _all => Rect.fromLTWH(0, 0, _picture.width.toDouble(), _picture.height.toDouble());
  bool get _touched => _marks.isNotEmpty || _past.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _mix();
  }

  @override
  void dispose() {
    _kept?.dispose();
    _picture.dispose();
    for (final p in _past) {
      p.picture.dispose();
    }
    _now.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// The colour of the photo as a whole, so the squares do not stick out.
  Future<void> _mix() async {
    final r = ui.PictureRecorder();
    Canvas(r).drawImageRect(_picture, _all, const Rect.fromLTWH(0, 0, 8, 8), Paint()..filterQuality = FilterQuality.medium);
    final p = r.endRecording(), small = await p.toImage(8, 8), d = await small.toByteData();
    p.dispose();
    small.dispose();
    if (d == null || !mounted) return;
    final sum = [0, 0, 0];
    for (var i = 0; i < d.lengthInBytes; i += 4) {
      for (var k = 0; k < 3; k++) {
        sum[k] += d.getUint8(i + k);
      }
    }
    int part(int k) => (sum[k] ~/ 64) & 0xf0 | 8;
    _tint = Color.fromARGB(255, part(0), part(1), part(2));
  }

  void _keep() {
    _kept?.dispose();
    final r = ui.PictureRecorder(), c = Canvas(r);
    for (final m in _marks) {
      m.paint(c);
    }
    _kept = r.endRecording();
    _now.value++;
  }

  void _down(PointerDownEvent e) {
    _fingers.add(e.pointer);
    // Two fingers zoom. What the first began is not meant as a line then.
    if (_fingers.length > 1 || _busy) {
      _mark = null;
      _pull = null;
      _now.value++;
      return;
    }
    final p = _last = e.localPosition, k = _fit * _zoom.value.getMaxScaleOnAxis();
    switch (_mode) {
      case _Mode.hide:
        _mark = _Blocks(max(_picture.width, _picture.height) / 56, _tint)..rub(p, p);
      case _Mode.draw:
        _mark = _Line((color: _ink, width: 5 / k, points: [p]));
      case _Mode.crop:
        final f = _cut!, near = 32 / _fit;
        final l = (p.dx - f.left).abs() < near, r = !l && (p.dx - f.right).abs() < near, t = (p.dy - f.top).abs() < near, b = !t && (p.dy - f.bottom).abs() < near;
        _pull = l || r || t || b ? (l: l, t: t, r: r, b: b) : (l: true, t: true, r: true, b: true);
    }
    _now.value++;
  }

  void _move(PointerMoveEvent e) {
    final p = e.localPosition;
    if (_pull case final s?) {
      final by = p - _last, f = _cut!, least = min(80 / _fit, min(_all.width, _all.height));
      if (s.l && s.r) {
        _cut = f.shift(Offset(by.dx.clamp(-f.left, _all.width - f.right), by.dy.clamp(-f.top, _all.height - f.bottom)));
      } else {
        _cut = Rect.fromLTRB(
          s.l ? (f.left + by.dx).clamp(0, f.right - least) : f.left, s.t ? (f.top + by.dy).clamp(0, f.bottom - least) : f.top, //
          s.r ? (f.right + by.dx).clamp(f.left + least, _all.width) : f.right, s.b ? (f.bottom + by.dy).clamp(f.top + least, _all.height) : f.bottom,
        );
      }
    } else if (_mark case final _Blocks b) {
      b.rub(_last, p);
    } else if (_mark case _Line(:final stroke)) {
      stroke.points.add(p);
    } else {
      return;
    }
    _last = p;
    _now.value++;
  }

  void _up(PointerEvent e) {
    _fingers.remove(e.pointer);
    _pull = null;
    if (_mark == null) return;
    setState(() {
      _marks.add(_mark!);
      _mark = null;
      _keep();
    });
  }

  /// The photo as it is now, or a part of it, or on its side.
  Future<ui.Image> _render(Rect part, {bool turn = false}) async {
    final w = max(1, part.width.round()), h = max(1, part.height.round()), r = ui.PictureRecorder(), c = Canvas(r);
    if (turn) {
      c
        ..translate(h.toDouble(), 0)
        ..rotate(pi / 2);
    }
    c
      ..drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = Colors.white)
      ..translate(-part.left, -part.top)
      ..drawImage(_picture, Offset.zero, Paint());
    for (final m in _marks) {
      m.paint(c);
    }
    final p = r.endRecording();
    try {
      return await p.toImage(turn ? h : w, turn ? w : h);
    } finally {
      p.dispose();
    }
  }

  Future<void> _remake(Rect part, {bool turn = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final next = await _render(part, turn: turn);
      if (!mounted) return next.dispose();
      setState(() {
        _past.add((picture: _picture, marks: _marks));
        // Each is a whole picture in memory.
        if (_past.length > 5) _past.removeAt(0).picture.dispose();
        _picture = next;
        _marks = [];
        _cut = _mode == _Mode.crop ? _all : null;
        _zoom.value = Matrix4.identity();
        _keep();
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _pick(_Mode m) async {
    if (_mode == _Mode.crop) await _applyCut();
    if (!mounted) return;
    setState(() {
      _mode = m;
      _cut = m == _Mode.crop ? _all : null;
      if (m == _Mode.crop) _zoom.value = Matrix4.identity();
    });
  }

  Future<void> _applyCut() async {
    if (_cut case final f? when f != _all) await _remake(f);
  }

  void _undo() => setState(() {
    if (_marks.isNotEmpty) {
      _marks.removeLast();
    } else if (_past.isNotEmpty) {
      _picture.dispose();
      final before = _past.removeLast();
      _picture = before.picture;
      _marks = before.marks;
      if (_mode == _Mode.crop) _cut = _all;
      _zoom.value = Matrix4.identity();
    }
    _keep();
  });

  Future<void> _done() async {
    if (_mode == _Mode.crop) await _applyCut();
    if (!mounted) return;
    if (!_touched) return Navigator.pop(context);
    setState(() => _busy = true);
    try {
      final p = await _render(_all);
      final Uint8List out;
      try {
        out = widget.png ? (await p.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List() : await compute(_jpeg, (p.width, p.height, (await p.toByteData())!.buffer.asUint8List()));
      } finally {
        p.dispose();
      }
      if (mounted) Navigator.pop(context, out);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Uint8List _jpeg((int, int, Uint8List) p) => img.encodeJpg(img.Image.fromBytes(width: p.$1, height: p.$2, bytes: p.$3.buffer, numChannels: 4), quality: 90);

  Future<void> _leave() async {
    if (await confirm(context, title: 'Throw away your changes?', body: 'The photo stays as it was.', action: 'Throw away') && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    Widget tool(String label, IconData icon, {bool on = false, VoidCallback? tap}) {
      final color = tap == null ? Colors.white38 : on ? Colors.black : Colors.white;
      return Expanded(
        child: Semantics(
          button: true, selected: on, enabled: tap != null, label: label, excludeSemantics: true, onTap: tap, //
          child: InkWell(
            borderRadius: BorderRadius.circular(r20),
            onTap: tap,
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(vertical: s8), //
              decoration: BoxDecoration(color: on ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(r20)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: i20, color: color),
                const SizedBox(height: s4),
                Text(label, maxLines: 1, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: color)),
              ]),
            ),
          ),
        ),
      );
    }

    return Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value),
      child: PopScope(
        canPop: !_touched,
        onPopInvokedWithResult: (done, _) => done ? null : _leave(),
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo, const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undo},
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              appBar: AppBar(
                backgroundColor: Colors.black, foregroundColor: Colors.white, titleSpacing: 4, title: const Text('Edit photo'), //
                actions: [
                  FilledButton(onPressed: _busy ? null : () => attempt(context, _done), child: Text(_busy ? 'Saving…' : 'Done')),
                  const SizedBox(width: s12),
                ],
              ),
              body: SafeArea(
                child: Column(children: [
                  Expanded(
                    child: LayoutBuilder(builder: (c, box) {
                      final room = Size(max(1, box.maxWidth - 40), max(1, box.maxHeight - 24));
                      _fit = min(room.width / _picture.width, room.height / _picture.height);
                      return InteractiveViewer(
                        transformationController: _zoom, panEnabled: false, scaleEnabled: _mode != _Mode.crop, maxScale: 8, //
                        child: SizedBox.expand(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: s16, vertical: s12),
                            child: FittedBox(
                              child: SizedBox(
                                width: _all.width, height: _all.height, //
                                child: Listener(
                                  behavior: HitTestBehavior.opaque,
                                  onPointerDown: _down, onPointerMove: _move, onPointerUp: _up, onPointerCancel: _up, //
                                  child: Semantics(label: 'Your photo', image: true, child: RepaintBoundary(child: CustomPaint(painter: _Sheet(this)))),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  SizedBox(
                    height: s64,
                    child: Center(
                      child: _mode == _Mode.draw
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              for (final (name, ink) in _inks)
                                Semantics(
                                  button: true, selected: ink == _ink, label: name, excludeSemantics: true, onTap: () => setState(() => _ink = ink), //
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () => setState(() => _ink = ink),
                                    child: Container(
                                      width: reach, height: reach, alignment: Alignment.center, //
                                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink == _ink ? Colors.white : Colors.transparent, width: 2)),
                                      child: Container(width: s24, height: s24, decoration: BoxDecoration(color: ink, shape: BoxShape.circle, border: Border.all(color: Colors.white24))),
                                    ),
                                  ),
                                ),
                            ])
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: s24),
                              child: Text(
                                _mode == _Mode.hide ? 'Rub over faces, names or numbers. What was there is gone for good, not just blurred.' : 'Drag the corners. What you cut off is not sent.',
                                textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall!.copyWith(color: Colors.white70),
                              ),
                            ),
                    ),
                  ),
                  Container(
                    constraints: const BoxConstraints(maxWidth: 440), margin: const EdgeInsets.fromLTRB(s16, s4, s16, s16), padding: const EdgeInsets.all(s4), //
                    decoration: BoxDecoration(color: const Color(0xFF1F1F1F), borderRadius: BorderRadius.circular(r24)),
                    child: Row(children: [
                      tool('Hide', LucideIcons.grid2x2, on: _mode == _Mode.hide, tap: () => _pick(_Mode.hide)),
                      tool('Draw', LucideIcons.pencil, on: _mode == _Mode.draw, tap: () => _pick(_Mode.draw)),
                      tool('Crop', LucideIcons.crop, on: _mode == _Mode.crop, tap: () => _pick(_Mode.crop)),
                      tool('Turn', LucideIcons.rotateCw, tap: () => _remake(_cut ?? _all, turn: true)),
                      tool('Undo', LucideIcons.undo2, tap: _touched ? _undo : null),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Sheet extends CustomPainter {
  _Sheet(this.s) : picture = s._picture, super(repaint: s._now);
  final _RetouchState s;
  final ui.Image picture;

  @override
  void paint(Canvas c, Size size) {
    c
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawImage(picture, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    if (s._kept case final k?) c.drawPicture(k);
    s._mark?.paint(c);
    if (s._cut case final f?) {
      final k = 1 / s._fit, line = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke;
      c.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRect(f),
        Paint()..color = const Color(0x99000000),
      );
      c.drawRect(f, line..strokeWidth = 1.5 * k);
      line
        ..strokeWidth = .5 * k
        ..color = Colors.white60;
      for (final n in const [1 / 3, 2 / 3]) {
        c
          ..drawLine(Offset(f.left + f.width * n, f.top), Offset(f.left + f.width * n, f.bottom), line)
          ..drawLine(Offset(f.left, f.top + f.height * n), Offset(f.right, f.top + f.height * n), line);
      }
      final grip = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4 * k;
      final arm = min(22 * k, min(f.width, f.height) / 3), g = f.deflate(2 * k);
      for (final (at, x, y) in [(g.topLeft, 1, 1), (g.topRight, -1, 1), (g.bottomLeft, 1, -1), (g.bottomRight, -1, -1)]) {
        c.drawPath(Path()..moveTo(at.dx + arm * x, at.dy)..lineTo(at.dx, at.dy)..lineTo(at.dx, at.dy + arm * y), grip);
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Sheet o) => true;
}
