import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app.dart';

/// Rebuilds when people start or stop writing in [chat], without asking the
/// database again.
class Typing extends StatefulWidget {
  const Typing(this.chat, {super.key, required this.builder});
  final String chat;
  final Widget Function(BuildContext, List<String> who) builder;
  @override
  State<Typing> createState() => _TypingState();
}

class _TypingState extends State<Typing> {
  late final StreamSubscription _sub = App.i.engine.typing.listen((c) => c == widget.chat && mounted ? setState(() {}) : null);

  @override
  void initState() {
    super.initState();
    _sub;
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, App.i.engine.typingIn(widget.chat));
}

/// "Asha is typing", or as much of it as is useful.
String typingText(List<String> who, Map<String, String> names, {required bool group}) {
  if (!group) return 'typing';
  final n = [for (final u in who) names[u] ?? 'Someone'];
  return switch (n.length) { 1 => '${n[0]} is typing', 2 => '${n[0]} and ${n[1]} are typing', _ => '${n.length} people are typing' };
}

/// Three dots that rise in turn, sized to sit in a line of text.
class Dots extends StatefulWidget {
  const Dots({super.key, required this.color, this.size = 3.5});
  final Color color;
  final double size;
  @override
  State<Dots> createState() => _DotsState();
}

class _DotsState extends State<Dots> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _a.stop() : _a.repeat();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: RepaintBoundary(child: CustomPaint(size: Size(widget.size * 5, widget.size * 2.4), painter: _DotsPainter(_a, widget.color))));
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.a, this.color) : super(repaint: a);
  final Animation<double> a;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final d = s.width / 5;
    for (var i = 0; i < 3; i++) {
      final v = (1 - ((a.value * 3 - i * .55 - .5).abs() * 2)).clamp(0.0, 1.0), up = Curves.easeInOut.transform(v);
      c.drawCircle(Offset(d * (.5 + i * 2), s.height - d / 2 - up * d * 1.1), d / 2, Paint()..color = color.withValues(alpha: .45 + .55 * up));
    }
  }

  @override
  bool shouldRepaint(_DotsPainter o) => o.color != color;
}
