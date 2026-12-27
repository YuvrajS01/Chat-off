import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/checks.dart' show maxChoices;
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// A question with its answers, how many chose each, and who.
class PollCard extends StatelessWidget {
  const PollCard(this.m, {super.key, required this.width, required this.names, required this.onVoters, required this.canVote});
  final Msg m;
  final double width;
  final Map<String, String> names;

  /// Opens the list of who chose what.
  final VoidCallback onVoters;
  final bool canVote;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, n = m.votes.length;
    return Container(
      width: width, padding: const EdgeInsets.fromLTRB(14, 13, 14, 4), //
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(m.text, style: x.titleMedium),
        const SizedBox(height: 3),
        Text(m.manyChoices ? 'Choose any' : 'Choose one', style: x.labelSmall),
        const SizedBox(height: 8),
        for (final (i, s) in m.choices.indexed) _choice(context, i, s, n),
        const SizedBox(height: 4),
        const Divider(),
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: n == 0 ? null : onVoters,
          child: SizedBox(
            height: 38,
            child: Row(children: [
              Expanded(child: Text(n == 0 ? 'No votes yet' : '$n ${n == 1 ? 'vote' : 'votes'}', style: x.labelSmall)),
              if (n > 0) Text('See who voted', style: x.labelMedium!.copyWith(color: t.ink)),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _choice(BuildContext context, int i, String s, int n) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, me = App.i.engine.uid;
    final who = [for (final v in m.votes.entries) if (v.value.contains(i)) v.key], ours = who.contains(me), square = m.manyChoices;
    final slow = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260);
    void vote() {
      HapticFeedback.selectionClick();
      attempt(context, () => App.i.engine.vote(m, i));
    }

    return Semantics(
      container: true, button: canVote, checked: ours, label: '$s, ${who.length} ${who.length == 1 ? 'vote' : 'votes'}', excludeSemantics: true, onTap: canVote ? vote : null, //
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: canVote ? vote : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            AnimatedContainer(
              duration: slow, width: 20, height: 20, //
              decoration: BoxDecoration(color: ours ? t.main : null, borderRadius: BorderRadius.circular(square ? 6 : 10), border: Border.all(color: ours ? t.main : t.quiet.withValues(alpha: .6), width: 1.4)),
              child: ours ? Icon(LucideIcons.check, size: 13, color: t.onMain) : null,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(s, style: x.bodyMedium!.copyWith(height: 1.43))),
                  const SizedBox(width: 8),
                  for (final u in who.take(3)) Padding(padding: const EdgeInsets.only(left: 2, top: 1), child: Avatar(u == me ? App.i.engine.name : names[u] ?? '', id: u, size: 18)),
                  SizedBox(width: 24, child: Text('${who.length}', textAlign: TextAlign.right, style: x.labelMedium!.copyWith(height: 1.54, color: who.isEmpty ? t.quiet : t.ink, fontFeatures: const [FontFeature.tabularFigures()]))),
                ]),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: TweenAnimationBuilder(
                    tween: Tween<double>(end: n == 0 ? 0 : who.length / n), duration: slow, curve: Curves.easeOutCubic, //
                    builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 4, color: ours ? t.main : t.quiet.withValues(alpha: .65), backgroundColor: t.fill),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Writes a new poll. A fresh line for one more answer appears by itself.
class NewPoll extends StatefulWidget {
  const NewPoll(this.chat, {super.key});
  final String chat;
  @override
  State<NewPoll> createState() => _NewPollState();
}

class _NewPollState extends State<NewPoll> {
  final _ask = TextEditingController();
  final _all = <(TextEditingController, FocusNode)>[];
  bool _many = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _ask.addListener(_tidy);
    _more();
    _more();
  }

  void _more() => _all.add((TextEditingController()..addListener(_tidy), FocusNode()));

  void _tidy() => setState(() {
    if (_all.last.$1.text.trim().isNotEmpty && _all.length < maxChoices) _more();
  });

  @override
  void dispose() {
    _ask.dispose();
    for (final (c, f) in _all) {
      c.dispose();
      f.dispose();
    }
    super.dispose();
  }

  List<String> get _given => [for (final (c, _) in _all) if (c.text.trim().isNotEmpty) c.text.trim()];
  bool get _twice => _given.toSet().length != _given.length;

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () => App.i.engine.sendPoll(widget.chat, _ask.text, _given, many: _many));
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    final ready = !_busy && _ask.text.trim().isNotEmpty && _given.length > 1 && !_twice;
    InputDecoration look(String hint, [Widget? end]) => InputDecoration(hintText: hint, counterText: '', suffixIcon: end);
    return Panel(title: 'New poll', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Question', style: x.labelLarge),
          const SizedBox(height: 8),
          TextField(controller: _ask, autofocus: true, maxLength: 300, minLines: 1, maxLines: 4, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, onSubmitted: (_) => _all.first.$2.requestFocus(), decoration: look('Ask something')),
          const SizedBox(height: 22),
          Text('Answers', style: x.labelLarge),
          const SizedBox(height: 8),
          for (final (i, (c, f)) in _all.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: c, focusNode: f, maxLength: 100, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, //
                onSubmitted: (_) => i + 1 < _all.length ? _all[i + 1].$2.requestFocus() : null,
                decoration: look('Answer ${i + 1}'),
              ),
            ),
          if (_twice) Text('Two answers are the same.', style: x.bodySmall!.copyWith(color: t.danger)),
        ]),
      ),
      const SizedBox(height: 16),
      Group(children: [SwitchListTile(value: _many, onChanged: (v) => setState(() => _many = v), title: const Text('Allow more than one answer'))]),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: FilledButton(onPressed: ready ? _send : null, child: Text(_busy ? 'Sending…' : 'Send poll'))),
      const SizedBox(height: 10),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('Everyone in the chat can see who voted for what.', textAlign: TextAlign.center, style: x.bodySmall)),
    ]);
  }
}
