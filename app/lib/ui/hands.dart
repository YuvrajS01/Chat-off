import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/games.dart';
import '../core/models.dart';
import 'effects.dart';
import 'glass.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

const _signs = ['✊', '✋', '✌️'];

/// Rock, paper, scissors. What the others chose is covered until we have too.
class HandsCard extends StatefulWidget {
  const HandsCard(this.m, {super.key, required this.width, required this.names, required this.canPlay});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool canPlay;
  @override
  State<HandsCard> createState() => _HandsCardState();
}

class _HandsCardState extends State<HandsCard> {
  /// Whose hand won, of those we can see. Empty when nobody did.
  static Set<String> _winners(Msg m) {
    final open = {for (final u in m.given.keys) u: ?m.hand(u)}, kinds = open.values.toSet().toList();
    if (kinds.length != 2) return const {};
    final best = beats(kinds[0], kinds[1]) > 0 ? kinds[0] : kinds[1];
    return {for (final h in open.entries) if (h.value == best) h.key};
  }

  @override
  void didUpdateWidget(HandsCard old) {
    super.didUpdateWidget(old);
    final me = App.i.engine.uid;
    if (old.m.id == widget.m.id && !_winners(old.m).contains(me) && _winners(widget.m).contains(me)) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? celebrate(context, 'confetti') : null);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m, t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine, me = e.uid;
    final ours = m.given.containsKey(me), others = [for (final u in m.given.keys) if (u != me) u], won = _winners(m), open = [for (final u in m.given.keys) if (m.hand(u) != null) u];
    String who(String u) => u == me ? 'You' : widget.names[u] ?? 'Someone who left';
    final say = !ours
        ? (others.isEmpty ? 'Pick one. Nobody sees it before they have picked too.' : others.length == 1 ? '${who(others.single)} has picked. Your turn.' : '${others.length} have picked. Your turn.')
        : open.length < 2 ? 'Waiting for ${others.isEmpty ? 'someone to pick' : 'the others'}' : won.isEmpty ? 'A draw' : won.length == 1 ? '${who(won.single)} won' : '${won.contains(me) ? 'You and ${won.length - 1} more' : '${won.length} people'} won';
    return Paper(
      width: widget.width,
      child: Padding(
        padding: const EdgeInsets.all(s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(m.text, style: x.titleMedium),
          const SizedBox(height: s4),
          Semantics(liveRegion: true, child: Text(say, style: x.labelSmall!.copyWith(color: won.contains(me) ? t.signal : t.quiet, fontWeight: FontWeight.w500))),
          const SizedBox(height: s16),
          if (!ours)
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (final (i, name) in hands.indexed)
                Semantics(
                  button: true, enabled: widget.canPlay, label: name, excludeSemantics: true, onTap: widget.canPlay ? () => _pick(i) : null, //
                  child: Tooltip(
                    message: name,
                    child: Squish(child: Material(
                      color: t.fill, shape: const CircleBorder(), clipBehavior: Clip.antiAlias, //
                      child: InkWell(onTap: widget.canPlay ? () => _pick(i) : null, child: SizedBox.square(dimension: 68, child: Center(child: Text(_signs[i], textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: i32, height: 1.2))))),
                    )),
                  ),
                ),
            ])
          else ...[
            Wrap(spacing: s8, runSpacing: s12, alignment: WrapAlignment.center, children: [
              for (final u in [me, ...others])
                Semantics(
                  container: true, label: '${who(u)}: ${m.hand(u) == null ? 'covered' : hands[m.hand(u)!]}', excludeSemantics: true, //
                  child: SizedBox(
                    width: 76,
                    child: Column(children: [
                      AnimatedOpacity(
                        opacity: won.isEmpty || won.contains(u) ? 1 : .45, duration: const Duration(milliseconds: 200), //
                        child: Container(
                          width: 68, height: 68, alignment: Alignment.center, //
                          decoration: BoxDecoration(color: t.fill, shape: BoxShape.circle, border: won.contains(u) ? Border.all(color: t.signal, width: 3) : null),
                          child: Spring(on: m.hand(u) != null, from: .4, child: Text(m.hand(u) == null ? '?' : _signs[m.hand(u)!], textScaler: TextScaler.noScaling, style: TextStyle(fontSize: m.hand(u) == null ? i24 : i32, height: 1.2, color: t.quiet))),
                        ),
                      ),
                      const SizedBox(height: s4),
                      Text(who(u), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall),
                    ]),
                  ),
                ),
            ]),
            if (open.length > 1 && widget.canPlay)
              Padding(padding: const EdgeInsets.only(top: s16), child: OutlinedButton(onPressed: () => attempt(context, () => e.sendHands(m.chat)), child: const Text('Play again'))),
          ],
        ]),
      ),
    );
  }

  void _pick(int i) {
    feel();
    attempt(context, () => App.i.engine.answer(widget.m.id, '$i'));
  }
}
