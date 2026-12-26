import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'add.dart';
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

const _timers = {0: 'Off', 60: '1 minute', 3600: '1 hour', 86400: '1 day', 604800: '1 week', 2419200: '4 weeks'};

class Details extends StatelessWidget {
  const Details(this.id, {super.key});
  final String id;

  Future<void> _timer(BuildContext c, int now) async {
    final v = await showDialog<int>(
      context: c,
      builder: (c) => SimpleDialog(title: const Text('Disappearing messages'), children: [
        for (final e in _timers.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, e.key),
            child: Row(children: [Expanded(child: Text(e.value)), if (e.key == now) const Icon(Icons.check_rounded, size: 20)]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
          child: Text('Applies to new messages, starting when each one is read. It cannot stop someone taking a screenshot.', style: Theme.of(c).textTheme.bodySmall),
        ),
      ]),
    );
    if (v != null && v != now && c.mounted) await attempt(c, () => App.i.engine.setTimer(id, v));
  }

  @override
  Widget build(BuildContext context) => Live(
    query: () => App.i.engine.chat(id),
    builder: (c, chat) {
      if (chat == null) return const Scaffold();
      final e = App.i.engine, x = Theme.of(c).textTheme, t = Tone.of(c);
      final g = chat.group, p = chat.peer;
      final inside = g == null || g.has(e.uid), admin = g?.isAdmin(e.uid) ?? false;
      Widget danger(String s, Future<void> Function() f) => ListTile(title: Text(s, style: TextStyle(color: t.danger)), onTap: f);
      void leavePage() => Navigator.of(c).popUntil((r) => r.isFirst);

      return Panel(title: '', children: [
        Center(child: Avatar(chat.title, id: chat.id, size: 112, group: chat.isGroup)),
        const SizedBox(height: 20),
        Text(chat.title, textAlign: TextAlign.center, style: x.displaySmall),
        if (p != null) Text(p.verified ? 'Verified' : (p.state == 'out' ? 'Has not accepted yet' : ''), textAlign: TextAlign.center, style: x.bodySmall),
        const SizedBox(height: 24),
        SwitchListTile(secondary: const Icon(Icons.notifications_off_rounded), title: const Text('Mute notifications'), contentPadding: const EdgeInsets.symmetric(horizontal: 20), value: chat.muted, onChanged: (v) => e.setMuted(id, v)),
        if (inside)
          ListTile(leading: const Icon(Icons.timer_rounded), title: const Text('Disappearing messages'), trailing: Text(_timers[chat.timer] ?? '${chat.timer} s', style: x.bodyMedium!.copyWith(color: t.quiet)), onTap: () => _timer(c, chat.timer)),
        if (p != null) ListTile(leading: const Icon(Icons.verified_user_rounded), title: const Text('Safety code'), subtitle: const Text('Check that nobody is in between'), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => go(c, Safety(p))),
        if (g != null) ...[
          if (admin)
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text('Rename group'),
              onTap: () async {
                final n = await askText(c, title: 'Group name', initial: g.name, action: 'Save');
                if (n != null && n.isNotEmpty && c.mounted) await attempt(c, () => e.updateGroup(id, title: n));
              },
            ),
          SectionTitle('${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}'),
          if (admin) ListTile(leading: const Icon(Icons.person_add_alt_1_rounded), title: const Text('Add people'), onTap: () => go(c, _AddMembers(g))),
          for (final m in g.members) _member(c, g, m, admin),
        ],
        const SizedBox(height: 20),
        if (g != null && inside)
          danger('Leave group', () async {
            if (await confirm(c, title: 'Leave ${g.name}?', body: 'You will stop getting its messages.', action: 'Leave') && c.mounted) await attempt(c, () => e.leaveGroup(id));
          }),
        danger(inside && g != null ? 'Clear messages' : 'Delete chat', () async {
          if (!await confirm(c, title: 'Delete these messages?', body: 'They are erased from this device. Other people keep their copies.', action: 'Delete')) return;
          await e.deleteChat(id);
          HomeState.current?.select(null);
          leavePage();
        }),
        if (p != null)
          danger(p.state == 'blocked' ? 'Unblock' : 'Block', () async {
            final on = p.state != 'blocked';
            if (on && !await confirm(c, title: 'Block ${p.label}?', body: 'Their messages and calls will be ignored. They are not told.', action: 'Block')) return;
            await e.block(p.uid, on: on);
            HomeState.current?.select(null);
            leavePage();
          }),
      ]);
    },
  );

  Widget _member(BuildContext c, GroupState g, Member m, bool admin) {
    final e = App.i.engine, me = m.uid == e.uid;
    return Live(
      query: () => e.peer(m.uid),
      builder: (c, p) {
        final name = me ? 'You' : (p?.label ?? m.name);
        return ListTile(
          leading: Avatar(me ? e.name : name, id: me ? null : m.uid, size: 44),
          title: Text(name),
          subtitle: m.admin ? const Text('Admin') : null,
          trailing: me
              ? null
              : PopupMenuButton<int>(
                  tooltip: 'Options for $name',
                  onSelected: (v) => attempt(c, () async {
                    switch (v) {
                      case 0:
                        // Being in a group is enough to know their key.
                        await e.addContact(Invite(m.uid, name, '${e.server}', ''));
                        if (c.mounted) openChat(c, m.uid);
                      case 1:
                        await e.updateGroup(g.id, promote: m.uid);
                      case 2:
                        await e.updateGroup(g.id, remove: [m.uid]);
                    }
                  }),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 0, child: Text('Message')),
                    if (admin && !m.admin) const PopupMenuItem(value: 1, child: Text('Make admin')),
                    if (admin) const PopupMenuItem(value: 2, child: Text('Remove from group')),
                  ],
                ),
        );
      },
    );
  }
}

class _AddMembers extends StatefulWidget {
  const _AddMembers(this.g);
  final GroupState g;
  @override
  State<_AddMembers> createState() => _AddMembersState();
}

class _AddMembersState extends State<_AddMembers> {
  final _picked = <String>{};
  @override
  Widget build(BuildContext context) => Panel(title: 'Add people', children: [
    PeoplePicker(picked: _picked, exclude: {for (final m in widget.g.members) m.uid}, onChanged: () => setState(() {})),
    Padding(
      padding: const EdgeInsets.all(20),
      child: FilledButton(
        onPressed: _picked.isEmpty
            ? null
            : () async {
                if (await attempt(context, () => App.i.engine.updateGroup(widget.g.id, add: _picked.toList())) && context.mounted) Navigator.pop(context);
              },
        child: const Text('Add to group'),
      ),
    ),
  ]);
}

class Safety extends StatefulWidget {
  const Safety(this.p, {super.key});
  final Peer p;
  @override
  State<Safety> createState() => _SafetyState();
}

class _SafetyState extends State<Safety> {
  late bool _ok = widget.p.verified;
  late final _code = App.i.engine.safetyCodeWith(widget.p.uid).split(' ');
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Panel(title: 'Safety code', children: [
      Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Compare these numbers with ${widget.p.label}, in person or on a call. If they match, only the two of you can read this chat.', style: x.bodyLarge),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
            decoration: BoxDecoration(color: Tone.of(context).surface, borderRadius: BorderRadius.circular(32)),
            child: Column(children: [
              for (var r = 0; r < 4; r++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    for (var i = 0; i < 3; i++) Text(_code[r * 3 + i], style: x.titleLarge!.copyWith(letterSpacing: 2, fontWeight: FontWeight.w500, fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () async {
              await App.i.engine.setVerified(widget.p.uid, !_ok);
              if (mounted) setState(() => _ok = !_ok);
            },
            child: Text(_ok ? 'Remove verification' : 'They match'),
          ),
        ]),
      ),
    ]);
  }
}
