import 'dart:math';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// What a chat adds up to, counted on this device.
class NumbersPage extends StatelessWidget {
  const NumbersPage(this.chat, {super.key});
  final Chat chat;

  static String _count(int n) => '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  static String _hour(int h) => use24 ? '${'$h'.padLeft(2, '0')}:00' : '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'am' : 'pm'}';

  @override
  Widget build(BuildContext context) => Panel(title: 'In numbers', children: [
    Live(
      query: () async => (await App.i.engine.numbers(chat.id), await App.i.engine.namesIn(chat, const [])),
      builder: (c, d) {
        final (n, names) = d;
        final t = Tone.of(c), x = Theme.of(c).textTheme, e = App.i.engine;
        String who(String u) => u == e.uid ? 'You' : names[u] ?? 'Someone who left';
        if (n.total == 0) return const Padding(padding: EdgeInsets.all(32), child: Column(children: [Pals(), SizedBox(height: 18), Text('Nothing to count yet. Say something first.', textAlign: TextAlign.center)]));
        final slow = MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 900);
        final since = DateTime.fromMillisecondsSinceEpoch(n.first), most = n.hours.reduce(max), peak = n.hours.indexOf(most);
        final by = n.by.entries.toList()..sort((a, b) => b.value - a.value);
        Widget fact(IconData i, String title, String value) => MergeSemantics(child: ListTile(leading: Icon(i, size: 18), title: Text(title), trailing: Text(value, style: x.titleMedium)));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 26),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(
                label: _count(n.total), excludeSemantics: true, //
                child: TweenAnimationBuilder(tween: IntTween(begin: 0, end: n.total), duration: slow, curve: Curves.easeOutCubic, builder: (_, v, _) => Text(_count(v), style: x.displaySmall!.copyWith(fontSize: 52, fontFeatures: const [FontFeature.tabularFigures()]))),
              ),
              const SizedBox(height: 4),
              Text('messages since ${since.day} ${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][since.month - 1]} ${since.year}', style: x.bodySmall),
            ]),
          ),
          if (!chat.isNotes)
            Group(title: 'Who said how much', children: [
              for (final p in by.take(8))
                MergeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
                    child: Row(children: [
                      Avatar(p.key == e.uid ? e.name : who(p.key), id: p.key, size: 32), const SizedBox(width: 12), //
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [Expanded(child: Text(who(p.key), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge)), Text(_count(p.value), style: x.labelMedium)]),
                          const SizedBox(height: 7),
                          ExcludeSemantics(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: TweenAnimationBuilder(tween: Tween(begin: 0.0, end: p.value / by.first.value), duration: slow, curve: Curves.easeOutCubic, builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, color: t.signal, backgroundColor: t.fill)),
                            ),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ),
            ]),
          Group(title: 'Time of day', note: 'Most is said around ${_hour(peak)}.', children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
              child: ExcludeSemantics(
                child: Column(children: [
                  SizedBox(
                    height: 92,
                    child: TweenAnimationBuilder(
                      tween: Tween(begin: 0.0, end: 1.0), duration: slow, curve: Curves.easeOutCubic, //
                      builder: (_, v, _) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        for (final (h, k) in n.hours.indexed)
                          Expanded(
                            child: Tooltip(
                              message: '${_hour(h)}, ${_count(k)}',
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 1.5), height: k == 0 ? 3 : 5 + 87 * v * k / most, //
                                decoration: BoxDecoration(color: k == 0 ? t.line : t.signal.withValues(alpha: h == peak ? 1 : .45), borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
                              ),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Row(children: [for (final h in const [0, 6, 12, 18]) Expanded(child: Text(_hour(h), style: x.labelSmall))]),
                ]),
              ),
            ),
          ]),
          Group(note: 'Counted on this device from the messages it has. Nobody else sees this.', children: [
            fact(LucideIcons.calendarDays, 'Days you talked', _count(n.days)),
            fact(LucideIcons.flame, 'Most days in a row', _count(n.streak)),
            if (n.reaction != null) fact(LucideIcons.heart, 'Favourite reaction', '${n.reaction} ${_count(n.reactions)}'),
            if (n.photos > 0) fact(LucideIcons.image, 'Photos', _count(n.photos)),
            if (n.voice > 0) fact(LucideIcons.mic, 'Voice messages', _count(n.voice)),
            for (final w in n.wins.entries) fact(LucideIcons.trophy, w.key == e.uid ? 'Games you won' : 'Games ${who(w.key)} won', _count(w.value)),
          ]),
        ]);
      },
    ),
  ]);
}
