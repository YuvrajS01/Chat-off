import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

typedef _Stroke = ({Color color, double width, List<Offset> points});

/// A sheet of paper to draw on. Gives back a picture, made on this device.
class DrawPad extends StatefulWidget {
  const DrawPad({super.key});
  @override
  State<DrawPad> createState() => _DrawPadState();
}

class _DrawPadState extends State<DrawPad> {
  static const _inks = [
    ('Black', Color(0xFF171717)), ('Blue', Color(0xFF2563EB)), ('Violet', Color(0xFF7C3AED)), ('Rose', Color(0xFFE11D48)), //
    ('Orange', Color(0xFFF97316)), ('Yellow', Color(0xFFFACC15)), ('Green', Color(0xFF16A34A)), ('White', Color(0xFFFFFFFF)),
  ];
  static const _widths = [('Thin', 3.0), ('Medium', 7.0), ('Thick', 16.0)];

  /// Finished lines are kept as one recording, so a long drawing stays as quick
  /// as a short one.
  final _done = <_Stroke>[];
  ui.Picture? _kept;
  final _now = ValueNotifier<int>(0);
  _Stroke? _line;
  int? _finger;
  Color _ink = _inks.first.$2;
  double _width = _widths[1].$2;
  Size _size = Size.zero;

  void _keep() {
    _kept?.dispose();
    final r = ui.PictureRecorder(), c = Canvas(r);
    for (final s in _done) {
      _paintStroke(c, s);
    }
    _kept = r.endRecording();
  }

  void _end() {
    if (_line == null) return;
    setState(() {
      _done.add(_line!);
      _line = null;
      _finger = null;
      _keep();
    });
  }

  @override
  void dispose() {
    _kept?.dispose();
    _now.dispose();
    super.dispose();
  }

  /// The part of the sheet that was drawn on, with some room around it.
  Rect _area() {
    var a = _done.first.points.first & Size.zero;
    for (final s in _done) {
      for (final p in s.points) {
        a = a.expandToInclude(Rect.fromCircle(center: p, radius: s.width / 2 + 24));
      }
    }
    // A single dot still makes a picture of a sensible size.
    a = Rect.fromCenter(center: a.center, width: max(a.width, 140), height: max(a.height, 140));
    return a.intersect(Offset.zero & _size);
  }

  Future<void> _send() async {
    final a = _area(), k = min(3.0, 1280 / max(a.width, a.height)), r = ui.PictureRecorder();
    Canvas(r)
      ..scale(k)
      ..translate(-a.left, -a.top)
      ..drawRect(a, Paint()..color = Colors.white)
      ..drawPicture(_kept!);
    final p = r.endRecording(), img = await p.toImage((a.width * k).ceil(), (a.height * k).ceil());
    final Uint8List png;
    try {
      png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    } finally {
      img.dispose();
      p.dispose();
    }
    if (mounted) Navigator.pop(context, png);
  }

  Future<void> _leave() async {
    if (await confirm(context, title: 'Throw this drawing away?', body: 'It has not been sent.', action: 'Throw away') && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), empty = _done.isEmpty;
    Widget dot(String label, bool on, VoidCallback pick, Widget child) => Semantics(
      button: true, selected: on, label: label, excludeSemantics: true, onTap: pick, //
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: pick,
        child: Container(
          width: 38, height: 38, alignment: Alignment.center, //
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? t.ink : Colors.transparent, width: 2)),
          child: child,
        ),
      ),
    );
    return PopScope(
      canPop: empty,
      onPopInvokedWithResult: (done, _) => done ? null : _leave(),
      child: Scaffold(
        appBar: panelBar(context, const Text('Draw')),
        body: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12), clipBehavior: Clip.antiAlias, //
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line)),
                child: Semantics(
                  label: empty ? 'Empty drawing' : 'Your drawing',
                  child: LayoutBuilder(builder: (c, box) {
                    // Keeps the first size, so turning the phone does not cut lines off.
                    if (empty && _line == null) _size = box.biggest;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) {
                        if (_finger != null) return;
                        _finger = e.pointer;
                        _line = (color: _ink, width: _width, points: [e.localPosition]);
                        _now.value++;
                      },
                      onPointerMove: (e) {
                        final l = _line;
                        if (l == null || e.pointer != _finger || (l.points.last - e.localPosition).distance < 1.5) return;
                        l.points.add(e.localPosition);
                        _now.value++;
                      },
                      onPointerUp: (e) => e.pointer == _finger ? _end() : null,
                      onPointerCancel: (e) => e.pointer == _finger ? _end() : null,
                      // Takes the drag, or a window or page could move with it.
                      child: GestureDetector(
                        onPanStart: (_) {},
                        child: RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _Paper(this))),
                      ),
                    );
                  }),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(alignment: WrapAlignment.center, children: [
                for (final (name, ink) in _inks)
                  dot(name, ink == _ink, () => setState(() => _ink = ink), Container(width: 24, height: 24, decoration: BoxDecoration(color: ink, shape: BoxShape.circle, border: Border.all(color: t.line)))),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 16, 16),
              child: Row(children: [
                for (final (name, w) in _widths)
                  dot('$name pen', w == _width, () => setState(() => _width = w), Container(width: w + 2, height: w + 2, decoration: BoxDecoration(color: t.ink, shape: BoxShape.circle))),
                const Spacer(),
                Tool('Undo', LucideIcons.undo2, () => empty ? null : setState(() {
                  _done.removeLast();
                  _keep();
                }), color: empty ? t.quiet : t.ink),
                const SizedBox(width: 8),
                FilledButton(onPressed: empty ? null : () => attempt(context, _send), child: const Text('Next')),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

void _paintStroke(Canvas c, _Stroke s) {
  final p = s.points, paint = Paint()
    ..color = s.color
    ..strokeWidth = s.width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  if (p.length < 3) {
    c.drawPoints(p.length == 1 ? ui.PointMode.points : ui.PointMode.lines, p, paint);
    return;
  }
  // Curves through the middle of each step, which smooths out a shaky hand.
  final path = Path()..moveTo(p.first.dx, p.first.dy);
  for (var i = 1; i < p.length - 1; i++) {
    final m = (p[i] + p[i + 1]) / 2;
    path.quadraticBezierTo(p[i].dx, p[i].dy, m.dx, m.dy);
  }
  path.lineTo(p.last.dx, p.last.dy);
  c.drawPath(path, paint);
}

class _Paper extends CustomPainter {
  _Paper(this.pad) : kept = pad._kept, super(repaint: pad._now);
  final _DrawPadState pad;
  final ui.Picture? kept;
  @override
  void paint(Canvas c, Size s) {
    if (kept != null) c.drawPicture(kept!);
    if (pad._line case final l?) _paintStroke(c, l);
  }

  @override
  bool shouldRepaint(_Paper o) => o.kept != kept;
}
