import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'home.dart' show openChat;
import 'keep.dart' show untilWords;
import 'list.dart' show Progress;
import 'plan.dart';
import 'theme.dart';
import 'widgets.dart';

typedef _Coming = ({List<({int at, Msg m})> soon, List<Msg> lists});

/// What is ahead, without anything from chats that are locked.
Future<_Coming> _ahead({bool plans = false}) async {
  final a = await App.i.engine.agenda(plans: plans), shut = App.i.shut.value;
  return (soon: [for (final s in a.soon) if (!shut.contains(s.m.chat)) s], lists: [for (final m in a.lists) if (!shut.contains(m.chat)) m]);
}

/// Plans, reminders, capsules and unfinished lists from every chat.
class Agenda extends StatelessWidget {
  const Agenda({super.key});

  @override
  Widget build(BuildContext context) => Live(
    query: () async => (await _ahead(), {for (final k in await App.i.engine.chats()) k.id: k}),
    parts: (d) => [d.$1.soon, d.$1.lists, d.$2],
    empty: const Panel(title: 'Coming up', children: []),
    builder: (c, d) {
      final (up, chats) = d;
      final x = Theme.of(c).textTheme, days = <String, List<({int at, Msg m})>>{};
      for (final s in up.soon) {
        (days[whichDay(s.at)] ??= []).add(s);
      }
      Widget row(Widget lead, String title, String sub, Msg m, [Widget? end]) => ListTile(leading: lead, title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis), subtitle: Text(sub), trailing: end, onTap: () => openChat(c, m.chat, at: m.id));
      String where(Msg m) => chats[m.chat]?.title ?? '';
      return Panel(title: 'Coming up', children: [
        if (up.soon.isEmpty && up.lists.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(s32, s40, s32, s24),
            child: Column(children: [
              const Patch(LucideIcons.calendarHeart, 8),
              const SizedBox(height: s16),
              Text('Nothing planned', style: x.titleMedium),
              const SizedBox(height: s4),
              Text('Make a plan or a list with the plus in any chat, or hold a message and choose “Remind me”. It all comes together here.', textAlign: TextAlign.center, style: x.bodySmall),
            ]),
          ),
        for (final MapEntry(key: day, value: all) in days.entries)
          Group(title: day, children: [
            for (final (:at, :m) in all)
              if (m.planned == at)
                row(const Patch(LucideIcons.calendarHeart, 8), m.text, [clock(at), if (m.place.isNotEmpty) m.place, where(m)].join(', '), m, switch (m.votes[App.i.engine.uid]?.firstOrNull) { 0 => const Icon(LucideIcons.check, size: i16, semanticLabel: 'You are going'), 1 => Text('Maybe', style: x.labelSmall), _ => Text('Answer?', style: x.labelMedium!.copyWith(color: Tone.of(c).signal)) })
              else if (m.sealed)
                row(const Patch(LucideIcons.hourglass, 258), 'Time capsule', 'Opens at ${clock(at)}, ${where(m)}', m)
              else
                row(Patch(m.ring > 0 ? LucideIcons.phoneIncoming : LucideIcons.bell, 43), m.summary, '${m.ring > 0 ? 'Calls you' : 'Reminder'} at ${clock(at)}, ${where(m)}', m),
          ]),
        if (up.lists.isNotEmpty)
          Group(title: 'Lists with something left', children: [
            for (final m in up.lists) row(const Patch(LucideIcons.listChecks, 140), m.text, where(m), m, Progress(m.entries.where((i) => i.done).length, m.entries.length)),
          ]),
      ]);
    },
  );
}

/// The next plan within two days, above the list of chats.
class NextUp extends StatelessWidget {
  const NextUp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: App.i.shut,
    builder: (_, shut, _) => Live(
      id: shut.join(),
      query: () async {
        final hidden = await App.i.engine.db.get('hid_plan'), end = DateTime.now().millisecondsSinceEpoch + 48 * 3600000;
        return [for (final s in (await _ahead(plans: true)).soon) if (s.m.planned == s.at && s.at < end && s.m.id != hidden) s.m];
      },
      builder: (c, all) {
        final m = all.firstOrNull;
        if (m == null) return const SizedBox.shrink();
        final x = Theme.of(c).textTheme, t = Tone.of(c), left = m.planned - DateTime.now().millisecondsSinceEpoch;
        return Padding(
          padding: EdgeInsets.fromLTRB(margin(c), 0, margin(c), s8),
          child: Material(
            color: t.raised, clipBehavior: Clip.antiAlias, //
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)),
            child: InkWell(
              onTap: () => all.length > 1 ? go(c, const Agenda()) : openChat(c, m.chat, at: m.id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(s12, s8, s4, s8),
                child: Row(children: [
                  DayTile(m.planned),
                  const SizedBox(width: s12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(m.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                      const SizedBox(height: s2),
                      Text('${whichDay(m.planned)} at ${clock(m.planned)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall),
                      Text([left <= 0 ? 'Happening now' : 'In ${untilWords(left)}', if (all.length > 1) '${all.length - 1} more'].join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: t.signal)),
                    ]),
                  ),
                  Tool('Hide this', LucideIcons.x, () async {
                    await App.i.engine.db.set('hid_plan', m.id);
                    App.i.engine.refresh();
                  }, color: t.quiet),
                ]),
              ),
            ),
          ),
        );
      },
    ),
  );
}
