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

/// The mark: two people's bubbles, and what they share lit up between them.
/// [apart] slides them away from each other, from 0 (together) to 1.
class Mark extends StatelessWidget {
  const Mark({super.key, this.size = 48, this.apart = 0, this.first, this.second = Tone.accent, this.shared});
  final double size, apart;
  final Color? first, shared;
  final Color second;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Tacitly',
    child: CustomPaint(size: Size(size, size * 58 / 70), painter: _MarkPainter(first ?? Tone.of(context).brand, second, shared ?? Tone.of(context).paper, apart)),
  );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.a, this.b, this.shared, this.apart);
  final Color a, b, shared;
  final double apart;
  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 70, d = 42 * k, move = apart * 26 * k;
    Path part(Offset o, Corner q) => Path()..addRRect(leaf(d, square: {q}, tip: 3 * k).toRRect(o & Size.square(d)));
    final p = part(Offset(-move, -move * .3), Corner.bottomLeft), q = part(Offset(28 * k + move, 16 * k + move * .3), Corner.bottomRight);
    c
      ..drawPath(p, Paint()..color = a)
      ..drawPath(q, Paint()..color = b)
      ..drawPath(Path.combine(PathOperation.intersect, p, q), Paint()..color = shared);
  }

  @override
  bool shouldRepaint(_MarkPainter o) => o.a != a || o.b != b || o.shared != shared || o.apart != apart;
}

/// [id] decides the colour. Without one it is the person using the app.
class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.id, this.size = 52, this.group = false});
  final String name;
  final String? id;
  final double size;
  final bool group;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), hue = id == null ? null : Hue.of(id!);
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: size, height: size, alignment: Alignment.center, //
        decoration: BoxDecoration(
          color: hue?.fill(t) ?? t.mine,
          borderRadius: leaf(size, tip: size * .08, square: hue == null ? const {Corner.bottomRight} : (group ? const {Corner.bottomLeft, Corner.topRight} : const {Corner.bottomLeft})),
        ),
        child: Text(letter, textScaler: TextScaler.noScaling, style: TextStyle(fontFamily: 'Gabarito', fontSize: size * .44, height: 1, fontWeight: FontWeight.w600, color: hue?.on(t) ?? t.onMine)),
      ),
    );
  }
}

/// A round-cornered choice with an icon, for sheets.
class Choice extends StatelessWidget {
  const Choice({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Material(
          color: t.surface,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 28, color: t.brand),
                const SizedBox(height: 10),
                Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelLarge),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

Future<int?> chooseOne(BuildContext c, List<(IconData, String, int)> options) => showModalBottomSheet<int>(
  context: c,
  constraints: const BoxConstraints(maxWidth: 480),
  builder: (c) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(15, 0, 15, 20),
      child: Row(children: [for (final (icon, label, id) in options) Choice(icon: icon, label: label, onTap: () => Navigator.pop(c, id))]),
    ),
  ),
);

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
    child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleLarge)),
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
