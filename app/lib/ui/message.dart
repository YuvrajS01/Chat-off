import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/crypto.dart' show newId;
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Who has a message, who read it, and who reacted.
class MessageInfo extends StatelessWidget {
  const MessageInfo(this.id, this.chat, {super.key});
  final String id;
  final Chat chat;

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), e = App.i.engine;
    return Panel(title: 'Message info', children: [
      Live(
        query: () async {
          final m = await e.message(id);
          return (m, await e.progress(id), m == null ? const <String, String>{} : await e.namesIn(chat, [m]), await e.readReceipts);
        },
        builder: (c, d) {
          final (m, far, names, receipts) = d;
          if (m == null) return Padding(padding: const EdgeInsets.all(20), child: Text('This message is gone.', style: x.bodyMedium));
          final mine = m.sender == e.uid;
          String who(String u) => u == e.uid ? 'You' : names[u] ?? 'Someone who left';
          Widget person(String u, {Widget? end}) => ListTile(leading: Avatar(u == e.uid ? e.name : who(u), id: u, size: 34), title: Text(who(u)), trailing: end);
          List<Widget> at(int from, int to) => [for (final p in far.entries) if (p.value >= from && p.value <= to) person(p.key)];
          final read = at(3, 4), there = at(2, 2), sent = at(0, 1);
          final left = m.expires == null ? null : m.expires! - DateTime.now().millisecondsSinceEpoch;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Group(children: [
              ListTile(title: Text(m.summary, maxLines: 4, overflow: TextOverflow.ellipsis)),
              ListTile(leading: const Icon(LucideIcons.clock, size: 18), title: Text(mine ? 'Sent' : 'Sent by ${who(m.sender)}'), trailing: Text('${dayLabel(m.ts)}, ${clock(m.ts)}', style: x.bodySmall)),
              if (m.nearby)
                ListTile(leading: const Icon(LucideIcons.bluetooth, size: 18), title: Text(mine ? 'Delivered nearby' : 'Came through phones nearby'), subtitle: const Text('Over Bluetooth, not the server'))
              else if (mine && m.passed > 0)
                ListTile(leading: const Icon(LucideIcons.bluetooth, size: 18), title: Text('Passed to ${m.passed == 1 ? '1 phone' : '${m.passed} phones'} nearby'), subtitle: const Text('They carry it, locked, until it arrives')),
              if (left != null) ListTile(leading: const Icon(LucideIcons.timer, size: 18), title: const Text('Disappears'), trailing: Text(left < 60000 ? 'in a moment' : 'in ${_about(left ~/ 60000)}', style: x.bodySmall)),
            ]),
            for (final (i, s) in m.choices.indexed)
              Group(title: s, children: [
                for (final v in m.votes.entries) if (v.value.contains(i)) person(v.key),
                if (!m.votes.values.any((v) => v.contains(i))) ListTile(title: Text('Nobody', style: x.bodyMedium!.copyWith(color: t.quiet))),
              ]),
            if (m.reacts.isNotEmpty)
              Group(title: 'Reactions', children: [for (final r in m.reacts.entries) person(r.key, end: Text(r.value, style: const TextStyle(fontSize: 20)))]),
            if (mine && read.isNotEmpty) Group(title: 'Read', children: read),
            if (mine && there.isNotEmpty) Group(title: 'Delivered', note: chat.isGroup || receipts ? 'They have not opened it yet, or have read receipts turned off.' : 'You will not see this change to “Read” unless they share read receipts.', children: there),
            if (mine && sent.isNotEmpty) Group(title: 'Waiting', note: 'It arrives once their device is connected.', children: sent),
            if (!mine && m.reacts.isEmpty && m.kind != 'poll' && m.kind != 'plan') Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('Nobody has reacted yet.', style: x.bodySmall!.copyWith(color: t.quiet))),
          ]);
        },
      ),
    ]);
  }

  static String _about(int min) => min < 60 ? '$min min' : min < 2880 ? '${(min / 60).round()} hours' : '${(min / 1440).round()} days';
}

/// Chooses where a message goes.
class ForwardTo extends StatefulWidget {
  const ForwardTo(this.all, {super.key});

  /// In the order they should arrive.
  final List<Msg> all;
  @override
  State<ForwardTo> createState() => _ForwardToState();
}

class _ForwardToState extends State<ForwardTo> {
  final _to = <String>{};
  final _sent = <String, Set<String>>{};
  String _find = '';
  bool _busy = false;

  Future<void> _send() async {
    final count = _to.length;
    setState(() => _busy = true);
    final ok = await attempt(context, () async {
      for (final id in _to.toList()) {
        // Photos that belong together stay together, under a new link of their own.
        final albums = <String, String>{}, sent = _sent[id] ??= {};
        for (final m in widget.all) {
          if (sent.contains(m.id)) continue; // Trying again must not send it twice.
          await App.i.engine.forward(m, id, album: m.album == null ? null : albums[m.album!] ??= newId());
          sent.add(m.id);
        }
        _to.remove(id);
      }
    });
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    toast(context, count == 1 ? 'Forwarded' : 'Forwarded to $count chats');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: panelBar(context, 'Forward to'),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: TextField(autofocus: isWide(context), onChanged: (v) => setState(() => _find = v.trim().toLowerCase()), decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(LucideIcons.search, size: 16))),
            ),
            Expanded(
              child: Live(
                query: () => App.i.engine.chats(),
                builder: (c, d) {
                  final me = App.i.engine.uid;
                  final chats = [
                    for (final k in d)
                      if (!k.isNotes && (k.group?.has(me) ?? k.peer!.isContact) && k.title.toLowerCase().contains(_find)) k,
                  ];
                  return ListView(children: [
                    // Always first, and offered even before it was first used.
                    if (notesTitle.toLowerCase().contains(_find)) _row(me, notesTitle, false),
                    for (final k in chats) _row(k.id, k.title, k.isGroup),
                  ]);
                },
              ),
            ),
            Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _to.isEmpty || _busy ? null : _send, child: Text(_busy ? 'Sending…' : _to.length < 2 ? 'Forward' : 'Forward to ${_to.length} chats'))),
          ]),
        ),
      ),
    ),
  );

  Widget _row(String id, String title, bool group) => CheckboxListTile(
    value: _to.contains(id), secondary: Avatar(title, id: id, size: 36, group: group), title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis), //
    onChanged: (v) async {
      if (id == App.i.engine.uid) await App.i.engine.notes();
      if (mounted) setState(() => v! ? _to.add(id) : _to.remove(id));
    },
  );
}
