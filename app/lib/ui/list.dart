import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/checks.dart' show maxItem, maxItems;
import '../core/models.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// A list everyone in the chat can tick off and add to. Shows the first few
/// things that are still open; all of it is a tap away.
class ListCard extends StatefulWidget {
  const ListCard(this.m, {super.key, required this.width, required this.names, required this.canChange});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool canChange;

  static const _few = 6;
  @override
  State<ListCard> createState() => _ListCardState();
}

class _ListCardState extends State<ListCard> {
  /// Stays the same while things are ticked, so nothing jumps away under a
  /// finger. The next few come once these are all done.
  Set<String> _seen = const {};

  List<Entry> _shown(List<Entry> all) {
    if (all.length <= ListCard._few) return all;
    var now = [for (final i in all) if (_seen.contains(i.id)) i];
    if (now.length < ListCard._few || now.every((i) => i.done)) {
      final ids = all.where((i) => !i.done).followedBy(all.where((i) => i.done)).take(ListCard._few).map((i) => i.id).toSet();
      now = [for (final i in all) if (ids.contains(i.id)) i];
      _seen = ids;
    }
    return now;
  }

  @override
  Widget build(BuildContext context) {
    final ListCard(:m, :width, :names, :canChange) = widget;
    final t = Tone.of(context), x = Theme.of(context).textTheme, all = m.entries, done = all.where((i) => i.done).length, shown = _shown(all);
    return Container(
      width: width, padding: const EdgeInsets.fromLTRB(0, 13, 0, 4), //
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(18), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Row(children: [
            Expanded(child: Text(m.text, style: x.titleMedium)),
            const SizedBox(width: 10),
            Progress(done, all.length),
          ]),
        ),
        for (final i in shown) ItemRow(m, i, names: names, canChange: canChange),
        if (all.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: Text('Nothing on it yet.', style: x.bodySmall)),
        const SizedBox(height: 4),
        const Divider(),
        InkWell(
          onTap: () => go(context, ListPage(m.id, canChange: canChange)),
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(children: [
                if (canChange) ...[Icon(LucideIcons.plus, size: 15, color: t.ink), const SizedBox(width: 7)],
                Expanded(child: Text(canChange ? 'Add or change' : 'Open the list', style: x.labelMedium)),
                if (all.length > shown.length) Text('${all.length - shown.length} more', style: x.labelSmall),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// How far along a list is: a ring that fills, and a tick once it is complete.
class Progress extends StatelessWidget {
  const Progress(this.done, this.all, {super.key});
  final int done, all;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, full = all > 0 && done == all;
    return Semantics(
      label: '$done of $all done', excludeSemantics: true, //
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!full) Text('$done/$all', style: x.labelSmall),
        const SizedBox(width: 7),
        Spring(
          on: full,
          child: SizedBox.square(
            dimension: 20,
            child: full
                ? DecoratedBox(decoration: BoxDecoration(color: t.main, shape: BoxShape.circle), child: Icon(LucideIcons.check, size: 13, color: t.onMain))
                : TweenAnimationBuilder(
                    tween: Tween<double>(end: all == 0 ? 0 : done / all), curve: Curves.easeOutCubic, //
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
                    builder: (_, v, _) => CircularProgressIndicator(value: v, strokeWidth: 3, color: t.main, backgroundColor: t.fill, strokeCap: StrokeCap.round),
                  ),
          ),
        ),
      ]),
    );
  }
}

/// One thing on a list, with a box to tick.
class ItemRow extends StatelessWidget {
  const ItemRow(this.m, this.i, {super.key, required this.names, required this.canChange, this.onRemove});
  final Msg m;
  final Entry i;
  final Map<String, String> names;
  final bool canChange;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, me = App.i.engine.uid;
    final who = i.by == me ? 'you' : names[i.by] ?? 'someone';
    final slow = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);
    void tick() {
      feel();
      final last = !i.done && m.entries.every((e) => e.done || e.id == i.id) && m.entries.length > 1;
      attempt(context, () => App.i.engine.changeList(m.id, set: {i.id: i.done ? 0 : 1}));
      if (last) burst(context, '🎉');
    }

    return Row(children: [
      Expanded(
        child: Semantics(
          container: true, button: canChange, checked: i.done, label: i.done ? '${i.text}, done by $who' : i.text, excludeSemantics: true, onTap: canChange ? tick : null, //
          child: InkWell(
            onTap: canChange ? tick : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AnimatedContainer(
                  duration: slow, width: 20, height: 20, //
                  decoration: BoxDecoration(color: i.done ? t.main : null, borderRadius: BorderRadius.circular(7), border: Border.all(color: i.done ? t.main : t.quiet.withValues(alpha: .6), width: 1.4)),
                  child: i.done ? Icon(LucideIcons.check, size: 13, color: t.onMain) : null,
                ),
                const SizedBox(width: 11),
                Expanded(child: Text(i.text, style: x.bodyMedium!.copyWith(height: 1.43, color: i.done ? t.quiet : t.ink, decoration: i.done ? TextDecoration.lineThrough : null, decorationColor: t.quiet))),
                if (i.done && m.chat != me) Padding(padding: const EdgeInsets.only(left: 8, top: 1), child: Avatar(i.by == me ? App.i.engine.name : names[i.by] ?? '', id: i.by, size: 18)),
              ]),
            ),
          ),
        ),
      ),
      if (onRemove != null) Padding(padding: const EdgeInsets.only(right: 4), child: Tool('Take ${i.text} off the list', LucideIcons.x, onRemove!, size: 38)),
    ]);
  }
}

/// All of a list, with room to add to it.
class ListPage extends StatefulWidget {
  const ListPage(this.id, {super.key, required this.canChange});
  final String id;
  final bool canChange;
  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> {
  final _new = TextEditingController(), _focus = FocusNode();
  final e = App.i.engine;

  @override
  void dispose() {
    _new.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Several lines, as from a pasted list, are several things.
  Future<void> _add() async {
    final all = [for (final s in _new.text.split('\n')) if (s.trim().isNotEmpty) s.trim()];
    if (all.isEmpty) return;
    if (await attempt(context, () => e.changeList(widget.id, add: all)) && mounted) {
      _new.clear();
      _focus.requestFocus();
    }
  }

  Future<void> _set(Iterable<Entry> all, int state) async {
    feel();
    await attempt(context, () => e.changeList(widget.id, set: {for (final i in all) i.id: state}));
  }

  @override
  Widget build(BuildContext context) => Live(
    query: () async {
      final m = await e.message(widget.id), chat = m == null ? null : await e.chat(m.chat);
      return (m, m == null || chat == null ? const <String, String>{} : await e.namesIn(chat, [m]));
    },
    empty: const Panel(title: 'List', children: []),
    builder: (c, d) {
      final (m, names) = d;
      final x = Theme.of(c).textTheme;
      if (m == null || m.kind != 'list') return Panel(title: 'List', children: [Padding(padding: const EdgeInsets.all(20), child: Text('This list is gone.', style: x.bodyMedium))]);
      final open = [for (final i in m.entries) if (!i.done) i], done = [for (final i in m.entries) if (i.done) i];
      Widget row(Entry i) => ItemRow(m, i, key: ValueKey(i.id), names: names, canChange: widget.canChange, onRemove: widget.canChange ? () => _set([i], 2) : null);
      return Panel(title: m.text, children: [
        if (widget.canChange)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _new, focusNode: _focus, autofocus: isWide(c) || m.entries.isEmpty, minLines: 1, maxLines: 5, textInputAction: TextInputAction.done, textCapitalization: TextCapitalization.sentences, //
                  onSubmitted: (_) => _add(), decoration: const InputDecoration(hintText: 'Add something'),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder(valueListenable: _new, builder: (_, v, _) => FilledButton(onPressed: v.text.trim().isEmpty ? null : _add, child: const Text('Add'))),
            ]),
          ),
        if (open.isNotEmpty) Group(children: [for (final i in open) row(i)]),
        if (open.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 30),
            child: Text(done.isEmpty ? 'Nothing on it yet.' : 'All done. Nice.', textAlign: TextAlign.center, style: x.titleMedium),
          ),
        if (done.isNotEmpty) Group(title: 'Done', children: [for (final i in done) row(i)]),
        if (done.isNotEmpty && widget.canChange)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              OutlinedButton.icon(onPressed: () => _set(done, 0), icon: const Icon(LucideIcons.rotateCcw, size: 16), label: const Text('Untick all')),
              OutlinedButton.icon(onPressed: () => _set(done, 2), icon: const Icon(LucideIcons.listX, size: 16), label: const Text('Take off what is done')),
            ]),
          ),
      ]);
    },
  );
}

/// Writes a new list. A line for one more thing appears by itself.
class NewList extends StatefulWidget {
  const NewList(this.chat, {super.key, this.own = false});
  final String chat;

  /// In our notes, where nobody else sees it.
  final bool own;
  @override
  State<NewList> createState() => _NewListState();
}

class _NewListState extends State<NewList> {
  final _title = TextEditingController();
  final _all = <(TextEditingController, FocusNode)>[];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_tidy);
    _more();
    _more();
    _more();
  }

  void _more() => _all.add((TextEditingController()..addListener(_tidy), FocusNode()));

  void _tidy() => setState(() {
    if (_all.last.$1.text.trim().isNotEmpty && _all.length < maxItems) _more();
  });

  @override
  void dispose() {
    _title.dispose();
    for (final (c, f) in _all) {
      c.dispose();
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () => App.i.engine.sendList(widget.chat, _title.text, [for (final (c, _) in _all) if (c.text.trim().isNotEmpty) c.text.trim()]));
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Panel(title: 'New list', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Name', style: x.labelLarge),
          const SizedBox(height: 8),
          TextField(controller: _title, autofocus: true, maxLength: 300, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, onSubmitted: (_) => _all.first.$2.requestFocus(), decoration: InputDecoration(hintText: widget.own ? 'To do' : 'Shopping', counterText: '')),
          const SizedBox(height: 22),
          Text('What is on it', style: x.labelLarge),
          const SizedBox(height: 8),
          for (final (i, (c, f)) in _all.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: c, focusNode: f, maxLength: maxItem, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, //
                onSubmitted: (_) => i + 1 < _all.length ? _all[i + 1].$2.requestFocus() : null,
                decoration: InputDecoration(hintText: i == 0 ? 'First thing' : 'Another', counterText: ''),
              ),
            ),
          const SizedBox(height: 14),
          FilledButton(onPressed: _busy || _title.text.trim().isEmpty ? null : _send, child: Text(_busy ? 'Sending…' : widget.own ? 'Save list' : 'Send list')),
          const SizedBox(height: 10),
          Text(widget.own ? 'You can add more later.' : 'Everyone in the chat can tick things off and add more.', textAlign: TextAlign.center, style: x.bodySmall),
        ]),
      ),
    ]);
  }
}
