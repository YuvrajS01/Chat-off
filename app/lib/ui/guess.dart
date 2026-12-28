import 'dart:math';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/guess.dart';
import '../core/models.dart';
import 'effects.dart';
import 'glass.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// Told apart by shape as well, for whoever cannot tell the colours apart: a
/// letter that is in the wrong place stands in a circle.
({Color back, double round}) _look(Hit h, Tone t) => switch (h) {
  Hit.yes => (back: const Color(0xFF2E7D4F), round: .26),
  Hit.near => (back: const Color(0xFFB45309), round: .5),
  Hit.no => (back: Color(t.dark ? 0xFF52525B : 0xFF71717A), round: .26),
};

const _spoken = {Hit.yes: 'right', Hit.near: 'in another place', Hit.no: 'not in it'};

String _tries(int n) => n == 1 ? '1 try' : '$n tries';

/// How somebody did, for everyone who may know.
String _went(Msg m, String u) {
  final n = m.guesses(u).length;
  return m.found(u) ? 'Found it in ${_tries(n)}' : m.solved(u) ? 'Did not find it' : 'Tried ${n == 1 ? 'once' : '$n times'} so far';
}

/// A word to guess, with how everyone is doing in colours alone.
class WordCard extends StatelessWidget {
  const WordCard(this.m, {super.key, required this.width, required this.names, required this.canPlay});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool canPlay;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine, me = e.uid;
    final mine = m.sender == me, ours = m.guesses(me).length, done = m.solved(me), left = maxTries - ours;
    final players = [if (ours > 0) me, for (final u in m.votes.keys) if (u != me && m.guesses(u).isNotEmpty) u];
    final say = mine
        ? 'Your word is ${m.secret.toUpperCase()}'
        : m.found(me) ? 'You found it in ${_tries(ours)}' : done ? 'It was ${m.secret.toUpperCase()}' : ours == 0 ? '${m.secret.length} letters, $maxTries tries' : '${_tries(left)} left';
    return Paper(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(mine ? 'Guess my word' : 'Guess the word', style: x.titleMedium),
          const SizedBox(height: s4),
          Semantics(liveRegion: true, child: Text(say, style: x.labelSmall!.copyWith(color: m.found(me) ? t.signal : t.quiet, fontWeight: FontWeight.w500))),
          if (players.isEmpty)
            // As many empty places as there are letters.
            Padding(
              padding: const EdgeInsets.only(top: s16),
              child: Row(children: [for (var i = 0; i < m.secret.length; i++) Container(width: 30, height: 30, margin: const EdgeInsets.only(right: s4), decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r8)))]),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: s16),
              child: Wrap(spacing: s16, runSpacing: s16, children: [
                for (final u in players)
                  Semantics(
                    container: true, label: '${u == me ? 'You' : names[u] ?? 'Someone'}: ${_went(m, u)}', excludeSemantics: true, //
                    child: Column(children: [
                      _Small(m, u),
                      const SizedBox(height: s8),
                      Avatar(u == me ? e.name : names[u] ?? '', id: u, size: 24),
                    ]),
                  ),
              ]),
            ),
          if (!mine || players.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: s16),
              child: done || !canPlay
                  ? OutlinedButton(onPressed: () => go(context, GuessPage(m.id, names)), child: const Text('See the guesses'))
                  : FilledButton(onPressed: () => go(context, GuessPage(m.id, names)), child: Text(ours == 0 ? 'Guess' : 'Keep guessing')),
            )
          else
            Padding(padding: const EdgeInsets.only(top: s12), child: Text('Nobody has tried yet.', style: x.bodySmall)),
        ]),
      ),
    );
  }
}

/// Someone's guesses without their letters.
class _Small extends StatelessWidget {
  const _Small(this.m, this.uid);
  final Msg m;
  final String uid;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), all = m.guesses(uid);
    return Column(children: [
      for (var j = 0; j < (m.solved(uid) ? all.length : maxTries); j++)
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < m.secret.length; i++)
            Builder(builder: (_) {
              final l = j < all.length ? _look(compare(all[j], m.secret)[i], t) : null;
              return Container(width: 10, height: 10, margin: const EdgeInsets.all(s2), decoration: BoxDecoration(color: l?.back ?? t.fill, borderRadius: BorderRadius.circular(full * (l?.round ?? .26))));
            }),
        ]),
    ]);
  }
}

/// Rows of letters.
class _Board extends StatelessWidget {
  const _Board(this.m, this.guesses, {required this.side, this.typing = '', this.rows = maxTries});
  final Msg m;
  final List<String> guesses;
  final double side;
  final String typing;
  final int rows;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), n = m.secret.length;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (var j = 0; j < rows; j++)
        Builder(builder: (_) {
          final word = j < guesses.length ? guesses[j] : j == guesses.length ? typing : '', hits = j < guesses.length ? compare(word, m.secret) : null;
          return Semantics(
            container: true, excludeSemantics: true, //
            label: hits != null ? 'Guess ${j + 1}: ${[for (var i = 0; i < n; i++) '${word[i]} ${_spoken[hits[i]]}'].join(', ')}' : word.isEmpty ? 'Empty row' : 'Your letters: ${word.split('').join(' ')}',
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < n; i++)
                Padding(
                  padding: const EdgeInsets.all(s4),
                  child: Spring(on: hits != null ? 2 : i < word.length ? 1 : null, from: .8, child: _tile(t, i < word.length ? word[i] : '', hits?[i])),
                ),
            ]),
          );
        }),
    ]);
  }

  Widget _tile(Tone t, String letter, Hit? h) {
    final l = h == null ? null : _look(h, t);
    return Container(
      width: side, height: side, alignment: Alignment.center, //
      decoration: BoxDecoration(color: l?.back ?? (letter.isEmpty ? t.fill : t.raised), borderRadius: BorderRadius.circular(side * (l?.round ?? .26)), border: h == null && letter.isNotEmpty ? Border.all(color: t.ink, width: 1.6) : null),
      child: Text(letter.toUpperCase(), textScaler: TextScaler.noScaling, style: TextStyle(fontSize: side * .5, height: 1, fontWeight: FontWeight.w700, color: h == null ? t.ink : Colors.white)),
    );
  }
}

/// Where the guessing happens, with keys that remember what we learned.
class GuessPage extends StatefulWidget {
  const GuessPage(this.id, this.names, {super.key});
  final String id;
  final Map<String, String> names;
  @override
  State<GuessPage> createState() => _GuessPageState();
}

class _GuessPageState extends State<GuessPage> {
  String _typing = '';
  final _new = <String>[];

  void _put(Msg m, String c) {
    if (_typing.length >= m.secret.length) return;
    feel();
    setState(() => _typing += c);
  }

  void _back() => _typing.isEmpty ? null : setState(() => _typing = _typing.substring(0, _typing.length - 1));

  /// Ours, with those still being stored, so there is nothing to wait for.
  List<String> _ours(Msg m) {
    final had = m.guesses(App.i.engine.uid);
    return [...had, for (final g in _new) if (!had.contains(g)) g];
  }

  bool _done(Msg m) => m.sender == App.i.engine.uid || _ours(m).lastOrNull == m.secret || _ours(m).length >= maxTries;

  Future<void> _try(Msg m) async {
    if (_typing.length < m.secret.length || _done(m)) return;
    if (_ours(m).contains(_typing)) return toast(context, 'You tried that one already');
    final word = _typing;
    setState(() {
      _new.add(word);
      _typing = '';
    });
    if (word == m.secret) celebrate(context, 'confetti');
    if (!await attempt(context, () => App.i.engine.guess(m.id, word)) && mounted) setState(() => _new.remove(word));
  }

  KeyEventResult _key(Msg m, KeyEvent e) {
    if (e is KeyUpEvent || HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed) return KeyEventResult.ignored;
    final c = e.character?.toLowerCase() ?? '';
    if (e.logicalKey == LogicalKeyboardKey.enter) {
      _try(m);
    } else if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
    } else if (RegExp(r'^[a-z]$').hasMatch(c)) {
      _put(m, c);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Live(
    empty: const Panel(title: 'Guess the word', children: []),
    query: () async {
      final m = await App.i.engine.message(widget.id), k = m == null ? null : await App.i.engine.chat(m.chat);
      return (m, k?.group == null || k!.group!.has(App.i.engine.uid));
    },
    builder: (c, d) {
      final (m, inside) = d;
      final x = Theme.of(c).textTheme, t = Tone.of(c), me = App.i.engine.uid;
      if (m == null || m.secret.isEmpty) return Panel(title: 'Guess the word', children: [Padding(padding: const EdgeInsets.all(s16), child: Text('This word is gone.', style: x.bodyMedium))]);
      final ours = _ours(m), over = _done(m), done = over || !inside;
      final others = [for (final u in m.votes.keys) if (u != me && m.guesses(u).isNotEmpty) u];
      final best = <String, Hit>{};
      for (final g in ours) {
        for (final (i, h) in compare(g, m.secret).indexed) {
          if (best[g[i]] == null || h.index > best[g[i]]!.index) best[g[i]] = h;
        }
      }
      return Focus(
        autofocus: true,
        onKeyEvent: done ? null : (_, e) => _key(m, e),
        child: Panel(title: m.sender == me ? 'Your word' : 'Guess the word', children: [
          LayoutBuilder(builder: (c, k) {
            final side = min(52.0, (k.maxWidth - 32) / m.secret.length - 6);
            return Column(children: [
              if (m.sender != me) _Board(m, ours, side: side, typing: _typing),
              const SizedBox(height: s16),
              if (done)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: s24),
                  child: Text(ours.lastOrNull == m.secret ? const ['Lucky!', 'Wow!', 'Brilliant!', 'Well done!', 'Got it!', 'Phew!'][ours.length - 1] : m.sender == me ? m.secret.toUpperCase() : over ? 'It was ${m.secret.toUpperCase()}' : 'You are no longer in this group.', textAlign: TextAlign.center, style: x.titleLarge),
                )
              else ...[
                _Keys(best, onKey: (s) => _put(m, s), onBack: _back, onTry: _typing.length == m.secret.length ? () => _try(m) : null),
                Padding(
                  padding: const EdgeInsets.fromLTRB(s24, s12, s24, 0),
                  child: Text('Green squares are right. Orange circles belong somewhere else in the word.', textAlign: TextAlign.center, style: x.bodySmall),
                ),
              ],
            ]);
          }),
          const SizedBox(height: s24),
          if (others.isNotEmpty)
            Group(title: m.sender == me ? 'How they are doing' : 'The others', children: [
              for (final u in others)
                Padding(
                  padding: const EdgeInsets.all(s16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Avatar(widget.names[u] ?? '', id: u, size: 36),
                      const SizedBox(width: s12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(widget.names[u] ?? 'Someone who left', style: x.titleMedium),
                          Text(_went(m, u), style: x.bodySmall),
                        ]),
                      ),
                      // Their letters would give it away while we still guess.
                      if (!done) ExcludeSemantics(child: _Small(m, u)),
                    ]),
                    if (done) Padding(padding: const EdgeInsets.only(top: s12), child: Align(alignment: Alignment.centerLeft, child: _Board(m, m.guesses(u), side: 30, rows: m.guesses(u).length))),
                  ]),
                ),
            ])
          else if (m.sender == me)
            Padding(padding: const EdgeInsets.all(s16), child: Text('Nobody has tried yet.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet))),
        ]),
      );
    },
  );
}

class _Keys extends StatelessWidget {
  const _Keys(this.known, {required this.onKey, required this.onBack, required this.onTry});
  final Map<String, Hit> known;
  final void Function(String) onKey;
  final VoidCallback onBack;
  final VoidCallback? onTry;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    Widget key(String label, Widget child, VoidCallback? tap, {int flex = 2, Color? back}) => Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(s2),
        child: Semantics(
          button: true, enabled: tap != null, label: label, excludeSemantics: true, onTap: tap, //
          child: Squish(to: .9, child: Material(
            color: back ?? t.fill, borderRadius: BorderRadius.circular(r12), clipBehavior: Clip.antiAlias, //
            child: InkWell(canRequestFocus: false, onTap: tap, child: SizedBox(height: s48, child: Center(child: child))),
          )),
        ),
      ),
    );
    Widget letter(String s) {
      final h = known[s];
      return key(h == null ? s : '$s, ${_spoken[h]}', Text(s.toUpperCase(), textScaler: TextScaler.noScaling, style: Theme.of(context).textTheme.titleMedium!.copyWith(color: h == null ? t.ink : h == Hit.no ? t.quiet.withValues(alpha: .7) : Colors.white)), () => onKey(s), back: h == null ? null : h == Hit.no ? t.fill.withValues(alpha: .35) : _look(h, t).back);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: s8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(children: [
          Row(children: [for (final s in 'qwertyuiop'.split('')) letter(s)]),
          Row(children: [const Spacer(), for (final s in 'asdfghjkl'.split('')) letter(s), const Spacer()]),
          Row(children: [
            key('Delete', Icon(LucideIcons.delete, size: i20, color: t.ink), onBack, flex: 3),
            for (final s in 'zxcvbnm'.split('')) letter(s),
            key('Try it', Icon(LucideIcons.check, size: i20, color: onTry == null ? t.quiet : t.onMain), onTry, flex: 3, back: onTry == null ? null : t.main),
          ]),
        ]),
      ),
    );
  }
}

/// Asks for a word the others have to guess. True once it was sent.
Future<bool> newWord(BuildContext c, String chat) async {
  var word = '';
  while (c.mounted) {
    final s = await askText(c, title: 'Pick a word', initial: word, hint: 'planet', note: 'Four to six letters, from A to Z. They get $maxTries tries.', action: 'Send', max: 6);
    if (s == null || !c.mounted) return false;
    if (isWord(word = s.toLowerCase())) return attempt(c, () => App.i.engine.sendWord(chat, word));
    toast(c, 'It has to be one word of four to six letters, from A to Z');
  }
  return false;
}
