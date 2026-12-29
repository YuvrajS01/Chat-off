import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ring/ring.dart';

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
    Tool('Voice call $name', LucideIcons.phone, () => ring(context, chat, video: false), color: Tone.of(context).ink), //
    Tool('Video call $name', LucideIcons.video, () => ring(context, chat, video: true), color: Tone.of(context).ink),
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
      empty: TabFrame('Calls', wide: wide),
      query: () async => (await App.i.engine.callLog(), {for (final k in await App.i.engine.chats()) k.id: k}),
      parts: (d) => [d.$1, d.$2],
      builder: (c, d) {
        final (log, chats) = d;
        final runs = <List<Msg>>[];
        for (final m in log) {
          if (!chats.containsKey(m.chat) || (_missed && !_what(m).missed)) continue;
          final last = runs.lastOrNull?.last;
          final joins = last != null && last.chat == m.chat && _what(last).text == _what(m).text && dayLabel(last.ts) == dayLabel(m.ts);
          joins ? runs.last.add(m) : runs.add([m]);
        }
        return TabFrame(
          'Calls', wide: wide, //
          tools: [
            if (log.isNotEmpty) Tool('More', LucideIcons.ellipsis, () => _more(c), color: t.ink),
            if (wide) Tool('New call', LucideIcons.phoneCall, () => go(c, const NewCall()), color: t.ink),
          ],
          above: [
            const LightUp(once: true),
            if (log.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(margin(c), 0, margin(c), s4),
                child: Row(children: [
                  Pill('All', on: !_missed, onTap: () => setState(() => _missed = false)), const SizedBox(width: s8), //
                  Pill('Missed', on: _missed, onTap: () => setState(() => _missed = true)),
                ]),
              ),
          ],
          empty: runs.isNotEmpty
              ? null
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Pals(size: 96, emoji: _missed && log.isNotEmpty ? '🎉' : '📞'),
                  const SizedBox(height: s24),
                  Text(_missed && log.isNotEmpty ? 'No missed calls' : 'No calls yet', style: x.titleLarge),
                  const SizedBox(height: s4),
                  if (log.isEmpty) Text('Ring someone you have added. Calls are encrypted, and only your own devices remember them.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
                ]),
          list: runs.isEmpty ? null : SliverList.builder(itemCount: runs.length, itemBuilder: (c, i) => _Entry(runs[i], chats[runs[i].first.chat]!, wide: wide)),
        );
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
      borderRadius: BorderRadius.circular(r12),
      onTap: () => go(context, CallDetails(chat.id)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(s8, wide ? s8 : s12, 0, wide ? s8 : s12),
        child: Row(children: [
          Avatar(chat.title, id: chat.id, size: wide ? 36 : s48, group: chat.isGroup),
          SizedBox(width: s12),
          Expanded(
            child: MergeSemantics(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${chat.title}${run.length > 1 ? ' (${run.length})' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(fontWeight: FontWeight.w500, color: w.missed ? t.danger : null)),
                const SizedBox(height: s2),
                Row(children: [
                  Icon(w.icon, size: i16, color: w.missed ? t.danger : t.quiet),
                  const SizedBox(width: s8),
                  Expanded(child: Text([w.text, if (secs > 0 && run.length == 1) span(secs), shortTime(m.ts)].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall)),
                ]),
              ]),
            ),
          ),
          if (canRing(chat)) Tool('${video ? 'Video call' : 'Call'} ${chat.title}', video ? LucideIcons.video : LucideIcons.phone, () => ring(context, chat.id, video: video), color: t.ink),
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
    parts: (d) => [d.$1, d.$2],
    builder: (c, d) {
      final (chat, log) = d;
      if (chat == null) return const Scaffold();
      final t = Tone.of(c), x = Theme.of(c).textTheme, days = <String, List<Msg>>{};
      for (final m in log) {
        (days[dayLabel(m.ts)] ??= []).add(m);
      }
      return Panel(title: 'Calls', children: [
        ProfileTop(id, group: chat.isGroup, child: Avatar(chat.title, id: id, size: 96, group: chat.isGroup)),
        const SizedBox(height: s16),
        Text(chat.title, textAlign: TextAlign.center, style: x.headlineSmall),
        const SizedBox(height: s24),
        Padding(
          padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
          child: Row(children: [
            Expanded(child: Quick(LucideIcons.messageCircle, 'Message', () => openChat(c, id))),
            if (canRing(chat)) ...[
              const SizedBox(width: s8), Expanded(child: Quick(LucideIcons.phone, 'Call', () => ring(c, id, video: false))), //
              const SizedBox(width: s8), Expanded(child: Quick(LucideIcons.video, 'Video', () => ring(c, id, video: true))),
            ],
          ]),
        ),
        if (log.isEmpty) Text('No calls left here', textAlign: TextAlign.center, style: x.bodySmall),
        for (final e in days.entries)
          Group(title: e.key, children: [
            for (final m in e.value)
              ListTile(
                leading: Icon(_what(m).icon, size: i20, color: _what(m).missed ? t.danger : t.quiet),
                title: Text('${_what(m).text}${m.body['video'] == 1 ? ' video call' : ' call'}'.replaceFirst('No answer video call', 'Video call, no answer').replaceFirst('No answer call', 'Call, no answer')),
                subtitle: Text(clock(m.ts)),
                trailing: (m.body['secs'] as int? ?? 0) == 0 ? null : Text(span(m.body['secs'] as int), style: x.bodyMedium!.copyWith(color: t.quiet)),
              ),
          ]),
        if (log.isNotEmpty)
          Group(children: [
            ListTile(
              leading: Icon(LucideIcons.trash2, size: i20, color: t.danger), title: Text('Remove these calls', style: TextStyle(color: t.danger)), //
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
                    contentPadding: const EdgeInsets.only(left: s16, right: s8),
                    leading: Avatar(k.title, id: k.id, size: 36, group: k.isGroup), title: Text(k.title, maxLines: 1, overflow: TextOverflow.ellipsis), //
                    subtitle: k.isGroup ? Text('${k.group!.members.length} members') : (k.peer!.about.isEmpty ? null : Text(k.peer!.about, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    trailing: RingButtons(k.id, k.title),
                  ),
              ]),
        ]);
      },
    ),
  ]);
}

/// Only there while Android keeps calls from lighting up a locked phone.
class LightUp extends StatefulWidget {
  const LightUp({super.key, this.once = false});

  /// Gone for good once they have looked at it.
  final bool once;
  @override
  State<LightUp> createState() => _LightUpState();
}

class _LightUpState extends State<LightUp> {
  bool _show = false;
  late final _back = AppLifecycleListener(onResume: _look);

  @override
  void initState() {
    super.initState();
    _back;
    _look();
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final show = !await Ring.mayLightUp() && !(widget.once && await App.i.engine.db.get('light_up') != null);
    if (mounted && show != _show) setState(() => _show = show);
  }

  Future<void> _ask() async {
    await App.i.engine.db.set('light_up', '1');
    if (!await Ring.askLightUp() && mounted) toast(context, 'Allow it in Android’s settings, under “Full screen notifications”');
    await _look();
  }

  @override
  Widget build(BuildContext context) => !_show
      ? const SizedBox.shrink()
      : ListTile(
          leading: const Icon(LucideIcons.smartphone, size: i20), title: const Text('Let calls light up your phone'), //
          subtitle: const Text('Until you allow it, Android shows only a small notice while your phone is locked'),
          trailing: const Icon(LucideIcons.chevronRight, size: i16), onTap: _ask,
        );
}
