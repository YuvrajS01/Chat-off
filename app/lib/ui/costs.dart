import 'dart:ui' show PlatformDispatcher;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/costs.dart';
import '../core/models.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// What to call person [i] here: our own name for them, if we have one.
String _who(Msg m, Map<String, String> names, int i) {
  final p = m.sharing[i];
  return p.uid == App.i.engine.uid ? 'You' : names[p.uid] ?? (p.name.isEmpty ? 'Someone' : p.name);
}

/// How we stand, in words.
String _standing(int ours, String unit) => ours == 0 ? 'You are even' : ours > 0 ? 'You get back ${money(ours, unit)}' : 'You owe ${money(ours, unit)}';

/// Who paid what, and what that means for us.
class CostsCard extends StatelessWidget {
  const CostsCard(this.m, {super.key, required this.width, required this.names, required this.canChange});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool canChange;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, people = m.sharing, me = people.indexWhere((p) => p.uid == App.i.engine.uid);
    final all = m.costs, stand = balances(all, people.length), spent = all.where((c) => !c.back), total = spent.fold(0, (a, c) => a + c.cents);
    return Paper(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        InkWell(
          onTap: () => go(context, CostsPage(m.id, canChange: canChange)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Patch(LucideIcons.receiptText, 166),
                const SizedBox(width: 11),
                Expanded(child: Text(m.text, style: x.titleMedium)),
              ]),
              const SizedBox(height: 12),
              Text(all.isEmpty ? 'Nothing paid yet' : me < 0 ? '${money(total, m.unit)} so far' : _standing(stand[me], m.unit), style: x.titleLarge),
              const SizedBox(height: 2),
              Text(all.isEmpty ? 'Write down what someone paid, and see who owes whom.' : '${spent.length} ${spent.length == 1 ? 'cost' : 'costs'}, ${money(total, m.unit)} in all', style: x.bodySmall),
              if (all.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final c in all.reversed.take(3))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Avatar(_who(m, names, c.payer), id: people[c.payer].uid, size: 18),
                      const SizedBox(width: 8),
                      Expanded(child: Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium)),
                      Text(money(c.cents, m.unit), style: x.labelMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    ]),
                  ),
              ],
            ]),
          ),
        ),
        if (canChange) ...[
          const Divider(),
          InkWell(
            onTap: () => go(context, AddCost(m, names)),
            child: SizedBox(height: 42, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(LucideIcons.plus, size: 15, color: t.ink), const SizedBox(width: 7), Text('Add a cost', style: x.labelMedium)])),
          ),
        ],
      ]),
    );
  }
}

/// Everything that was paid, how each person stands, and how to get even.
class CostsPage extends StatelessWidget {
  const CostsPage(this.id, {super.key, required this.canChange});
  final String id;
  final bool canChange;

  @override
  Widget build(BuildContext context) => Live(
    query: () async {
      final e = App.i.engine, m = await e.message(id), chat = m == null ? null : await e.chat(m.chat);
      return (m, m == null || chat == null ? const <String, String>{} : await e.namesIn(chat, [m]));
    },
    empty: const Panel(title: 'Costs', children: []),
    builder: (c, d) {
      final (m, names) = d;
      final x = Theme.of(c).textTheme, t = Tone.of(c), e = App.i.engine;
      if (m == null || m.kind != 'costs') return Panel(title: 'Costs', children: [Padding(padding: const EdgeInsets.all(20), child: Text('This is gone.', style: x.bodyMedium))]);
      final people = m.sharing, stand = balances(m.costs, people.length), steps = settle(stand);
      const figures = [FontFeature.tabularFigures()];
      Future<void> paid(int from, int to, int cents) async {
        final a = _who(m, names, from), b = _who(m, names, to);
        if (!await confirm(c, title: 'Paid back?', body: '$a gave ${b == 'You' ? 'you' : b} ${money(cents, m.unit)}. Tacitly only writes this down. It cannot move money.', action: 'Write it down', danger: false) || !c.mounted) return;
        if (await attempt(c, () => e.addCost(m.id, '', cents, from, [to])) && c.mounted && steps.length == 1) burst(c, '🎉');
      }

      return Panel(title: m.text, children: [
        if (canChange) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), child: FilledButton.icon(onPressed: () => go(c, AddCost(m, names)), icon: const Icon(LucideIcons.plus, size: 17), label: const Text('Add a cost'))),
        Group(children: [
          for (final (i, p) in people.indexed)
            if (stand[i] != 0 || people.length <= 6 || p.uid == e.uid)
              ListTile(
                leading: Avatar(_who(m, names, i) == 'You' ? e.name : _who(m, names, i), id: p.uid, size: 34), title: Text(_who(m, names, i)), //
                trailing: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  if (stand[i] != 0) Text(money(stand[i], m.unit), style: x.titleMedium!.copyWith(fontFeatures: figures)),
                  Text(stand[i] == 0 ? 'Even' : stand[i] > 0 ? (p.uid == e.uid ? 'you get back' : 'gets back') : (p.uid == e.uid ? 'you owe' : 'owes'), style: x.labelSmall),
                ]),
              ),
        ]),
        if (steps.isNotEmpty)
          Group(title: 'To get even', note: 'Tacitly only keeps count. Pay each other however you like, then write it down here.', children: [
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                child: Row(children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: '${_who(m, names, s.from)} ${_who(m, names, s.from) == 'You' ? 'pay' : 'pays'} ${_who(m, names, s.to) == 'You' ? 'you' : _who(m, names, s.to)} '),
                      TextSpan(text: money(s.cents, m.unit), style: const TextStyle(fontWeight: FontWeight.w600)),
                    ]), style: x.bodyLarge),
                  ),
                  if (canChange) TextButton(onPressed: () => paid(s.from, s.to, s.cents), child: const Text('Paid')),
                ]),
              ),
          ]),
        if (m.costs.isNotEmpty)
          Group(title: 'Written down', children: [
            for (final k in m.costs.reversed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
                child: Row(children: [
                  Avatar(_who(m, names, k.payer) == 'You' ? e.name : _who(m, names, k.payer), id: people[k.payer].uid, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(k.label, style: x.bodyLarge),
                      Text(
                        [
                          '${_who(m, names, k.payer)} paid',
                          k.sharers.length == people.length ? 'for everyone' : '${k.back ? '' : 'for '}${[for (final i in k.sharers) _who(m, names, i) == 'You' ? 'you' : _who(m, names, i)].join(', ')}',
                          // Anyone can write that anyone paid, so it says who did.
                          if (k.by != people[k.payer].uid) '(written by ${k.by == e.uid ? 'you' : names[k.by] ?? 'someone'})',
                        ].join(' '),
                        style: x.bodySmall,
                      ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Text(money(k.cents, m.unit), style: x.labelLarge!.copyWith(fontFeatures: figures)),
                  if (canChange)
                    Tool('Take ${k.label} off', LucideIcons.x, () async {
                      if (await confirm(c, title: 'Take off “${k.label}”?', body: 'It no longer counts, for anyone.', action: 'Take off') && c.mounted) await attempt(c, () => e.changeList(m.id, set: {k.id: 2}));
                    }, size: 38, color: t.quiet)
                  else
                    const SizedBox(width: 12),
                ]),
              ),
          ]),
      ]);
    },
  );
}

/// Writes down one cost.
class AddCost extends StatefulWidget {
  const AddCost(this.m, this.names, {super.key});
  final Msg m;
  final Map<String, String> names;
  @override
  State<AddCost> createState() => _AddCostState();
}

class _AddCostState extends State<AddCost> {
  final _what = TextEditingController(), _much = TextEditingController();
  late int _payer = widget.m.sharing.indexWhere((p) => p.uid == App.i.engine.uid).clamp(0, 1 << 20);
  late final _for = {for (var i = 0; i < widget.m.sharing.length; i++) i};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _what.addListener(() => setState(() {}));
    _much.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _what.dispose();
    _much.dispose();
    super.dispose();
  }

  Future<void> _add(int cents) async {
    setState(() => _busy = true);
    final ok = await attempt(context, () => App.i.engine.addCost(widget.m.id, _what.text, cents, _payer, [..._for]));
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), m = widget.m, cents = centsOf(_much.text);
    Widget people(bool Function(int) on, void Function(int) tap) => Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < m.sharing.length; i++)
        Pill(_who(m, widget.names, i), on: on(i), onTap: () {
          feel();
          setState(() => tap(i));
        }),
    ]);
    final note = _much.text.trim().isNotEmpty && cents == null
        ? 'Write an amount, such as 12.50.'
        : _for.isEmpty
        ? 'Choose at least one person.'
        : cents == null || _for.length < 2
        ? ''
        : 'About ${money((cents / _for.length).round(), m.unit)} each';
    return Panel(title: 'Add a cost', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('What for', style: x.labelLarge),
          const SizedBox(height: 8),
          TextField(controller: _what, autofocus: true, maxLength: 100, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Fuel', counterText: '')),
          const SizedBox(height: 18),
          Text('How much', style: x.labelLarge),
          const SizedBox(height: 8),
          TextField(
            controller: _much, keyboardType: const TextInputType.numberWithOptions(decimal: true), maxLength: 14, style: x.headlineSmall, //
            decoration: InputDecoration(hintText: '0', counterText: '', prefixText: '${m.unit} '),
          ),
          const SizedBox(height: 18),
          Text('Who paid', style: x.labelLarge),
          const SizedBox(height: 8),
          people((i) => i == _payer, (i) => _payer = i),
          const SizedBox(height: 18),
          Text('Shared by', style: x.labelLarge),
          const SizedBox(height: 8),
          people(_for.contains, (i) => _for.contains(i) ? _for.remove(i) : _for.add(i)),
          const SizedBox(height: 14),
          Text(note, style: x.bodySmall!.copyWith(color: note.startsWith('About') ? null : t.danger)),
          const SizedBox(height: 14),
          FilledButton(onPressed: _busy || cents == null || _for.isEmpty || _what.text.trim().isEmpty ? null : () => _add(cents), child: const Text('Add')),
        ]),
      ),
    ]);
  }
}

/// Starts writing down costs.
class NewCosts extends StatefulWidget {
  const NewCosts(this.chat, {super.key});
  final String chat;
  @override
  State<NewCosts> createState() => _NewCostsState();
}

class _NewCostsState extends State<NewCosts> {
  final _title = TextEditingController();
  late String _unit = switch (PlatformDispatcher.instance.locale.countryCode) { 'IN' => '₹', 'GB' => '£', 'US' || 'CA' || 'AU' || 'NZ' || 'SG' => r'$', 'JP' || 'CN' => '¥', _ => '€' };
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
    App.i.engine.db.get('money').then((v) => v != null && mounted ? setState(() => _unit = v) : null);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _other() async {
    final s = await askText(context, title: 'Which currency?', hint: 'CHF', action: 'Use it', max: 4);
    if (s != null && s.trim().isNotEmpty && mounted) setState(() => _unit = s.trim());
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () async {
      await App.i.engine.db.set('money', _unit);
      await App.i.engine.sendCosts(widget.chat, _title.text, _unit);
    });
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    const usual = ['€', r'$', '£', '₹', '¥'];
    return Panel(title: 'Share costs', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('For a trip, a flat or a dinner. Everyone writes down what they paid, and it shows who owes whom.', style: x.bodyMedium),
          const SizedBox(height: 18),
          TextField(controller: _title, autofocus: true, maxLength: 300, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Weekend at the lake', counterText: '')),
          const SizedBox(height: 18),
          Text('Currency', style: x.labelLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final u in usual) Pill(u, on: u == _unit, onTap: () => setState(() => _unit = u)),
            Pill(usual.contains(_unit) ? 'Other' : _unit, on: !usual.contains(_unit), onTap: _other),
          ]),
          const SizedBox(height: 22),
          FilledButton(onPressed: _busy || _title.text.trim().isEmpty ? null : _send, child: Text(_busy ? 'Sending…' : 'Start')),
          const SizedBox(height: 10),
          Text('Everyone who is in the chat now takes part.', textAlign: TextAlign.center, style: x.bodySmall),
        ]),
      ),
    ]);
  }
}
