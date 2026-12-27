import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import '../core/models.dart';
import 'appearance.dart' show ProfileTop;
import 'home.dart';
import 'people.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// Whether this person or group can be rung.
bool canRing(Chat c) {
  final g = c.group;
  return g == null ? c.peer!.state == 'contact' : g.has(App.i.engine.uid) && g.members.length > 1 && g.members.length <= Calls.maxPeople;
}

void ring(BuildContext c, String chat, {required bool video}) {
  final k = App.i.calls;
  if (k.phase != CallPhase.idle) {
    if (k.chat != chat) return toast(c, 'You are already in a call.');
    App.i.callAside.value = false;
    return;
  }
  if (!App.i.engine.online) return toast(c, 'Calls need a connection.');
  k.start(chat, withVideo: video);
}

/// Both ways to ring someone, side by side.
class RingButtons extends StatelessWidget {
  const RingButtons(this.chat, this.name, {super.key});
  final String chat, name;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Tool('Voice call $name', LucideIcons.phone, () => ring(context, chat, video: false), size: 44, color: Tone.of(context).ink), //
    Tool('Video call $name', LucideIcons.video, () => ring(context, chat, video: true), size: 44, color: Tone.of(context).ink),
  ]);
}

({IconData icon, String text, bool missed}) _what(Msg m) {
  final mine = m.sender == App.i.engine.uid, none = m.body['missed'] == 1;
  return mine
      ? (icon: LucideIcons.phoneOutgoing, text: none ? 'No answer' : 'Outgoing', missed: false)
      : none
      ? (icon: LucideIcons.phoneMissed, text: 'Missed', missed: true)
      : (icon: LucideIcons.phoneIncoming, text: 'Incoming', missed: false);
}

/// Every call, with the same person's calls in a row as one entry.
class CallsPage extends StatefulWidget {
  const CallsPage({super.key, required this.wide, this.selected});
  final bool wide;
  final String? selected;
  @override
  State<CallsPage> createState() => _CallsPageState();
}

class _CallsPageState extends State<CallsPage> {
  bool _missed = false;

  Future<void> _more(BuildContext c) async {
    final v = await pickOne(c, const [Pick(LucideIcons.trash2, 'Clear call history', 1, danger: true)]);
    if (v == null || !c.mounted) return;
    if (!await confirm(c, title: 'Clear your call history?', body: 'Calls are removed from this list and from your chats, on this device only.', action: 'Clear') || !c.mounted) return;
    await attempt(c, App.i.engine.forgetCalls);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), wide = widget.wide;
    return Live(
      query: () async => (await App.i.engine.callLog(), {for (final k in await App.i.engine.chats()) k.id: k}),
      builder: (c, d) {
        final (log, chats) = d;
        final runs = <List<Msg>>[];
        for (final m in log) {
          if (!chats.containsKey(m.chat) || (_missed && !_what(m).missed)) continue;
          final last = runs.lastOrNull?.last;
          final joins = last != null && last.chat == m.chat && _what(last).text == _what(m).text && dayLabel(last.ts) == dayLabel(m.ts);
          joins ? runs.last.add(m) : runs.add([m]);
        }
        return Column(children: [
          TopBar('Calls', wide: wide, tools: [
            if (log.isNotEmpty) Tool('More', LucideIcons.ellipsis, () => _more(c), color: t.ink),
            if (wide) Tool('New call', LucideIcons.phoneCall, () => go(c, const NewCall()), color: t.ink),
          ]),
          if (log.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(children: [
                Pill('All', on: !_missed, small: wide, onTap: () => setState(() => _missed = false)), const SizedBox(width: 6), //
                Pill('Missed', on: _missed, small: wide, onTap: () => setState(() => _missed = true)),
              ]),
            ),
          Expanded(
            child: runs.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 0, 28, 72),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Pals(size: 84, emoji: _missed && log.isNotEmpty ? '🎉' : '📞'),
                        const SizedBox(height: 20),
                        Text(_missed && log.isNotEmpty ? 'No missed calls' : 'No calls yet', style: x.titleLarge),
                        const SizedBox(height: 6),
                        if (log.isEmpty) Text('Ring someone you have added. Calls are encrypted, and only your own devices remember them.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
                      ]),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(8, 0, 8, wide ? 24 : 96),
                    itemCount: runs.length,
                    itemBuilder: (c, i) => _Entry(runs[i], chats[runs[i].first.chat]!, wide: wide),
                  ),
          ),
        ]);
      },
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.run, this.chat, {required this.wide});
  final List<Msg> run;
  final Chat chat;
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, m = run.first, w = _what(m), video = m.body['video'] == 1;
    final secs = m.body['secs'] as int? ?? 0;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => go(context, CallDetails(chat.id)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(wide ? 10 : 12, wide ? 8 : 11, wide ? 2 : 4, wide ? 8 : 11),
        child: Row(children: [
          Avatar(chat.title, id: chat.id, size: wide ? 36 : 44, group: chat.isGroup),
          SizedBox(width: wide ? 11 : 13),
          Expanded(
            child: MergeSemantics(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${chat.title}${run.length > 1 ? ' (${run.length})' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.labelLarge! : x.titleMedium!).copyWith(height: 1.3, fontWeight: FontWeight.w500, color: w.missed ? t.danger : null)),
                const SizedBox(height: 3),
                Row(children: [
                  Icon(w.icon, size: 14, color: w.missed ? t.danger : t.quiet),
                  const SizedBox(width: 6),
                  Expanded(child: Text([w.text, if (secs > 0 && run.length == 1) span(secs), shortTime(m.ts)].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(height: 1.35))),
                ]),
              ]),
            ),
          ),
          if (canRing(chat)) Tool('${video ? 'Video call' : 'Call'} ${chat.title}', video ? LucideIcons.video : LucideIcons.phone, () => ring(context, chat.id, video: video), size: 44, color: t.ink),
        ]),
      ),
    );
  }
}

/// All calls with one person or group.
class CallDetails extends StatelessWidget {
  const CallDetails(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) => Live(
    empty: const Scaffold(),
    query: () async => (await App.i.engine.chat(id), await App.i.engine.callLog(chat: id, limit: 100)),
    builder: (c, d) {
      final (chat, log) = d;
      if (chat == null) return const Scaffold();
      final t = Tone.of(c), x = Theme.of(c).textTheme, days = <String, List<Msg>>{};
      for (final m in log) {
        (days[dayLabel(m.ts)] ??= []).add(m);
      }
      return Panel(title: 'Calls', children: [
        ProfileTop(id, group: chat.isGroup, child: Avatar(chat.title, id: id, size: 96, group: chat.isGroup)),
        const SizedBox(height: 14),
        Text(chat.title, textAlign: TextAlign.center, style: x.headlineSmall),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Row(children: [
            Expanded(child: Quick(LucideIcons.messageCircle, 'Message', () => openChat(c, id))),
            if (canRing(chat)) ...[
              const SizedBox(width: 8), Expanded(child: Quick(LucideIcons.phone, 'Call', () => ring(c, id, video: false))), //
              const SizedBox(width: 8), Expanded(child: Quick(LucideIcons.video, 'Video', () => ring(c, id, video: true))),
            ],
          ]),
        ),
        if (log.isEmpty) Text('No calls left here', textAlign: TextAlign.center, style: x.bodySmall),
        for (final e in days.entries)
          Group(title: e.key, children: [
            for (final m in e.value)
              ListTile(
                leading: Icon(_what(m).icon, size: 18, color: _what(m).missed ? t.danger : t.quiet),
                title: Text('${_what(m).text}${m.body['video'] == 1 ? ' video call' : ' call'}'.replaceFirst('No answer video call', 'Video call, no answer').replaceFirst('No answer call', 'Call, no answer')),
                subtitle: Text(clock(m.ts)),
                trailing: (m.body['secs'] as int? ?? 0) == 0 ? null : Text(span(m.body['secs'] as int), style: x.bodyMedium!.copyWith(color: t.quiet)),
              ),
          ]),
        if (log.isNotEmpty)
          Group(children: [
            ListTile(
              leading: Icon(LucideIcons.trash2, size: 18, color: t.danger), title: Text('Remove these calls', style: TextStyle(color: t.danger)), //
              onTap: () async {
                if (await confirm(c, title: 'Remove these calls?', body: 'Only from this device.', action: 'Remove') && c.mounted) await attempt(c, () => App.i.engine.forgetCalls(id));
              },
            ),
          ]),
      ]);
    },
  );
}

/// Who to ring.
class NewCall extends StatelessWidget {
  const NewCall({super.key});
  @override
  Widget build(BuildContext context) => Panel(title: 'New call', children: [
    Live(
      query: App.i.engine.chats,
      builder: (c, all) {
        final can = [for (final k in all) if (!k.isNotes && canRing(k)) k]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        if (can.isEmpty) return const NobodyYet();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (title, some) in [('People', [for (final k in can) if (!k.isGroup) k]), ('Groups', [for (final k in can) if (k.isGroup) k])])
            if (some.isNotEmpty)
              Group(title: title, children: [
                for (final k in some)
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 16, right: 6),
                    leading: Avatar(k.title, id: k.id, size: 38, group: k.isGroup), title: Text(k.title, maxLines: 1, overflow: TextOverflow.ellipsis), //
                    subtitle: k.isGroup ? Text('${k.group!.members.length} members') : (k.peer!.about.isEmpty ? null : Text(k.peer!.about, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    trailing: RingButtons(k.id, k.title),
                  ),
              ]),
        ]);
      },
    ),
  ]);
}
