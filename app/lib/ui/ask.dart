import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/engine.dart' show maxAnswer;
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// A question. The answers of others are covered until we have given ours.
class AskCard extends StatelessWidget {
  const AskCard(this.m, {super.key, required this.width, required this.names, required this.group, required this.canAnswer});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool group, canAnswer;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine;
    final others = [for (final u in m.given.keys) if (u != e.uid) u], ours = m.given.containsKey(e.uid);
    String who(String u) => names[u] ?? 'Someone who left';
    final said = others.length == 1 ? '${who(others.single)} has answered' : '${others.length} people have answered';
    return Container(
      width: width, padding: const EdgeInsets.all(14), //
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(18), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(m.text, style: x.titleMedium),
        const SizedBox(height: 4),
        if (!ours) ...[
          Text(others.isEmpty ? 'Answer first, then read each other’s answers.' : '$said. Yours opens it.', style: x.bodySmall),
          for (final u in others.take(3)) Padding(padding: const EdgeInsets.only(top: 12), child: _Said(u, who(u), null)),
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: canAnswer ? () => popover<void>(context, (_) => _Answer(m), width: 380, padding: EdgeInsets.zero) : null, child: const Text('Answer'))),
        ] else ...[
          for (final u in [e.uid, ...others]) Padding(padding: const EdgeInsets.only(top: 12), child: _Said(u, u == e.uid ? 'You' : who(u), m.given[u])),
          if (others.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(group ? 'The others can read yours once they have answered.' : 'They can read yours once they have answered.', style: x.bodySmall)),
        ],
      ]),
    );
  }
}

/// One person and what they said, or a blur in its place.
class _Said extends StatelessWidget {
  const _Said(this.uid, this.name, this.text);
  final String uid, name;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, me = App.i.engine;
    final still = MediaQuery.disableAnimationsOf(context);
    // Never the real length: that would be a hint.
    final covered = Semantics(
      label: 'Covered',
      child: Row(key: const ValueKey('covered'), mainAxisSize: MainAxisSize.min, children: [
        for (final w in const [46.0, 70.0, 28.0]) Container(width: w, height: 9, margin: const EdgeInsets.fromLTRB(0, 6, 6, 6), decoration: BoxDecoration(color: t.quiet.withValues(alpha: .28), borderRadius: BorderRadius.circular(5))),
      ]),
    );
    return MergeSemantics(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Avatar(uid == me.uid ? me.name : name, id: uid, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: x.labelSmall!.copyWith(fontWeight: FontWeight.w500)),
            const SizedBox(height: 1),
            AnimatedSize(
              duration: still ? Duration.zero : const Duration(milliseconds: 260), curve: Curves.easeOutCubic, alignment: Alignment.topLeft, //
              child: AnimatedSwitcher(
                duration: still ? Duration.zero : const Duration(milliseconds: 420),
                layoutBuilder: (now, before) => Stack(children: [for (final w in before) Positioned(left: 0, top: 0, child: w), ?now]),
                // Comes into focus, like something wiped clean.
                transitionBuilder: (w, a) => AnimatedBuilder(
                  animation: a, child: w, //
                  builder: (_, w) => Opacity(opacity: a.value, child: a.isCompleted ? w : ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 9 * (1 - a.value), sigmaY: 9 * (1 - a.value)), child: w)),
                ),
                child: text == null ? covered : Text(text!, key: const ValueKey('said'), style: x.bodyLarge!.copyWith(height: 1.4)),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Answer extends StatefulWidget {
  const _Answer(this.m);
  final Msg m;
  @override
  State<_Answer> createState() => _AnswerState();
}

class _AnswerState extends State<_Answer> {
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () => App.i.engine.answer(widget.m.id, _text.text));
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.m.text, style: x.titleMedium),
        const SizedBox(height: 14),
        TextField(controller: _text, autofocus: true, maxLength: maxAnswer, minLines: 2, maxLines: 6, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Your answer', counterText: '')),
        const SizedBox(height: 10),
        Text('You cannot change it afterwards. Only people who have answered can read it.', style: x.bodySmall),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy || _text.text.trim().isEmpty ? null : _send, child: Text(_busy ? 'Sending…' : 'Send answer')),
      ]),
    );
  }
}

/// For when nothing comes to mind.
const askIdeas = [
  'What made you smile this week?',
  'What should we do this weekend?',
  'What is your favourite memory of us?',
  'If we could leave tomorrow, where would we go?',
  'What song is stuck in your head?',
  'What are you looking forward to?',
  'What is the best thing you ate lately?',
  'What did you want to be when you were ten?',
  'Which film could you watch every year?',
  'What small thing would make your day better?',
  'What do you think I will answer?',
  'What have you changed your mind about?',
  'Who in this chat would survive on a desert island?',
  'What is a rule you like to break?',
  'What are you secretly good at?',
  'What would you do with one extra hour a day?',
  'What is the kindest thing someone did for you?',
  'Which smell takes you back to childhood?',
  'What is worth getting up early for?',
  'What should we have for dinner?',
  'What did you learn the hard way?',
  'What is one thing you would like to do more?',
  'Which place feels like home to you?',
  'What are you proud of this month?',
];

/// Writes a new question.
class NewAsk extends StatefulWidget {
  const NewAsk(this.chat, {super.key});
  final String chat;
  @override
  State<NewAsk> createState() => _NewAskState();
}

class _NewAskState extends State<NewAsk> {
  final _ask = TextEditingController();
  int _idea = Random().nextInt(askIdeas.length);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ask.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ask.dispose();
    super.dispose();
  }

  void _shuffle() {
    _idea = (_idea + 1 + Random().nextInt(askIdeas.length - 1)) % askIdeas.length;
    _ask.value = TextEditingValue(text: askIdeas[_idea], selection: TextSelection.collapsed(offset: askIdeas[_idea].length));
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    final ok = await attempt(context, () => App.i.engine.askFirst(widget.chat, _ask.text));
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Panel(title: 'Answer first', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Ask something. Nobody can read an answer before giving their own, and that includes you.', style: x.bodyMedium),
          const SizedBox(height: 18),
          TextField(controller: _ask, autofocus: true, maxLength: 300, minLines: 2, maxLines: 5, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Your question', counterText: '')),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _shuffle, icon: const Icon(LucideIcons.shuffle, size: 16), label: const Text('Suggest one'))),
          const SizedBox(height: 14),
          FilledButton(onPressed: _busy || _ask.text.trim().isEmpty ? null : _send, child: Text(_busy ? 'Sending…' : 'Send question')),
        ]),
      ),
    ]);
  }
}
