import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/relay.dart';
import 'theme.dart';

/// Rebuilds from local data whenever the engine reports a change.
class Live<T> extends StatefulWidget {
  const Live({super.key, required this.query, required this.builder, this.id});
  final Future<T> Function() query;
  final Widget Function(BuildContext, T) builder;

  /// A new value means a different question, so the query runs again.
  final Object? id;
  @override
  State<Live<T>> createState() => _LiveState<T>();
}

class _LiveState<T> extends State<Live<T>> {
  T? _data;
  bool _has = false, _busy = false, _again = false;
  late final StreamSubscription _sub;

  @override
  void initState() {
    super.initState();
    _sub = App.i.engine.changes.listen((_) => _load());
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
        setState(() {
          _data = d;
          _has = true;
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _has ? widget.builder(context, _data as T) : const SizedBox.shrink();
}

/// The mark: a speech bubble holding a closed mouth. Said without saying it.
class Mark extends StatelessWidget {
  const Mark({super.key, this.size = 48});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Tacitly',
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter(Tone.of(context).ink)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink);
  final Color ink;
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 24;
    final p = Path()
      ..moveTo(12 * k, 2 * k)
      ..arcToPoint(Offset(17.1 * k, 20.6 * k), radius: Radius.circular(10 * k), largeArc: true, clockwise: false)
      ..lineTo(22 * k, 22 * k)
      ..lineTo(20.6 * k, 17.1 * k)
      ..arcToPoint(Offset(12 * k, 2 * k), radius: Radius.circular(10 * k), clockwise: false)
      ..close();
    c.drawPath(p, Paint()..color = ink);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(7 * k, 10.7 * k, 17 * k, 13.3 * k), Radius.circular(1.3 * k)), Paint()..color = Tone.accent);
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.ink != ink;
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 46, this.group = false});
  final String name;
  final double size;
  final bool group;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size, height: size, alignment: Alignment.center, //
        decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(group ? size * .32 : size)),
        child: Text(letter, textScaler: TextScaler.noScaling, style: TextStyle(fontFamily: 'Instrument Sans', fontSize: size * .4, fontWeight: FontWeight.w600, color: t.ink)),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 6),
    child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Tone.of(context).quiet))),
  );
}

/// Keeps settings-style pages at a readable width on large screens.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.title, required this.children, this.actions});
  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: children),
        ),
      ),
    ),
  );
}

String explain(Object e) => switch (e) {
  FormatException f when f.message.isNotEmpty => f.message,
  RelayError r => switch (r.code) {
    'offline' || 'timeout' => 'You are offline. Try again when connected.',
    'gone' => 'This file is no longer available.',
    'too_large' => 'That file is too large for the relay.',
    'full' => 'The relay is out of space. Try again later.',
    'rate' => 'Too many requests. Wait a minute and try again.',
    _ => 'The relay refused the request (${r.code}).',
  },
  _ => 'Something went wrong. Try again.',
};

void toast(BuildContext c, String text) => ScaffoldMessenger.of(c)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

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
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action, style: danger ? TextStyle(color: Tone.of(c).danger) : null),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> askText(BuildContext c, {required String title, String initial = '', required String action, int max = 40, int lines = 1}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
    context: c,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: TextField(controller: t, autofocus: true, maxLength: max, maxLines: lines, minLines: 1, decoration: const InputDecoration(counterText: ''), onSubmitted: lines == 1 ? (v) => Navigator.pop(c, v.trim()) : null),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, t.text.trim()), child: Text(action)),
      ],
    ),
  );
}

Future<T?> go<T>(BuildContext c, Widget w) => Navigator.of(c).push<T>(MaterialPageRoute(builder: (_) => w));

String clock(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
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

String shortTime(int ts) => dayLabel(ts) == 'Today' ? clock(ts) : dayLabel(ts);

String fileSize(int n) => n < 1024 ? '$n B' : (n < 1 << 20 ? '${n >> 10} KB' : '${(n / (1 << 20)).toStringAsFixed(1)} MB');

String span(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
