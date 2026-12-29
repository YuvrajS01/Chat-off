import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets.dart' show lastPointer;

/// Lets a change of look spread from where it was asked for. A picture of the
/// old look lies on top, with a hole in it that grows.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child});
  final Widget child;

  static _RevealState? _here;
  static Future<void> change(FutureOr<void> Function() f) async => _here == null ? f() : _here!._run(f);

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  final _key = GlobalKey();
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  late final _grow = CurvedAnimation(parent: _a, curve: Curves.easeInOutCubic);
  ui.Image? _old;
  Offset _from = Offset.zero;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Reveal._here = this;
  }

  @override
  void dispose() {
    if (Reveal._here == this) Reveal._here = null;
    _grow.dispose();
    _a.dispose();
    _old?.dispose();
    super.dispose();
  }

  Future<void> _run(FutureOr<void> Function() f) async {
    if (_busy || MediaQuery.disableAnimationsOf(context)) return f();
    _busy = true;
    try {
      final from = lastPointer == Offset.zero ? MediaQuery.sizeOf(context).center(Offset.zero) : lastPointer, page = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final shot = await page.toImage(pixelRatio: min(2, MediaQuery.devicePixelRatioOf(context)));
      if (!mounted) return shot.dispose();
      _a.value = 0;
      setState(() {
        _old = shot;
        _from = from;
      });
    } catch (e) {
      debugPrint('reveal: $e'); // Then it simply changes at once.
    }
    try {
      await f();
      if (mounted && _old != null) await _a.forward();
    } on TickerCanceled {
      // Closed meanwhile.
    } finally {
      _busy = false;
      if (mounted) {
        setState(() {
          _old?.dispose();
          _old = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
    RepaintBoundary(key: _key, child: widget.child),
    if (_old != null)
      IgnorePointer(
        child: ExcludeSemantics(
          child: ClipPath(
            clipper: _Hole(_from, _grow),
            child: RawImage(image: _old, fit: BoxFit.fill),
          ),
        ),
      ),
  ]);
}

class _Hole extends CustomClipper<Path> {
  _Hole(this.at, this.grow) : super(reclip: grow);
  final Offset at;
  final Animation<double> grow;
  @override
  Path getClip(Size s) {
    // Far enough to reach the corner furthest away.
    final r = Offset(max(at.dx, s.width - at.dx), max(at.dy, s.height - at.dy)).distance * grow.value;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & s)
      ..addOval(Rect.fromCircle(center: at, radius: r));
  }

  @override
  bool shouldReclip(_Hole o) => o.at != at || o.grow != grow;
}
