import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'add.dart';
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

const _timers = {0: 'Off', 60: '1 minute', 3600: '1 hour', 86400: '1 day', 604800: '1 week', 2419200: '4 weeks'};

Future<void> editNick(BuildContext c, Peer p) async {
  final n = await askText(
    c, title: 'Nickname', initial: p.nick, hint: p.name, action: 'Save', //
    note: 'A name for ${p.name.isEmpty ? 'this person' : p.name} that only you see. Leave it empty to use the name they chose.',
  );
  if (n != null && c.mounted) await attempt(c, () => App.i.engine.setNick(p.uid, n));
}

/// Points out a second person with the same name, since a name proves nothing.
class Namesake extends StatelessWidget {
  const Namesake(this.p, {super.key, this.padding = EdgeInsets.zero});
  final Peer p;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Live(
    id: p.label,
    query: () => App.i.engine.namesake(p.uid, p.label),
    builder: (c, twin) => twin == null
        ? const SizedBox.shrink()
        : Padding(
            padding: padding,
            child: Notice(LucideIcons.usersRound, 'You already have a contact called ${twin.label}. This is a different account, so check who it is.'),
          ),
  );
}

class Details extends StatelessWidget {
  const Details(this.id, {super.key});
  final String id;

  Future<void> _timer(BuildContext c, int now) async {
    final v = await showDialog<int>(
      context: c,
      builder: (c) => SimpleDialog(title: const Text('Disappearing messages'), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
          child: Text('New messages are erased for everyone this long after being read. Someone could still take a screenshot.', style: Theme.of(c).textTheme.bodySmall),
        ),
        for (final e in _timers.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, e.key),
            child: Row(children: [Expanded(child: Text(e.value)), if (e.key == now) const Icon(LucideIcons.check, size: 17)]),
          ),
      ]),
    );
    if (v != null && v != now && c.mounted) await attempt(c, () => App.i.engine.setTimer(id, v));
  }

  @override
  Widget build(BuildContext context) => Live(
    empty: const Scaffold(),
    query: () => App.i.engine.chat(id),
    builder: (c, chat) {
      if (chat == null) return const Scaffold();
      final e = App.i.engine, x = Theme.of(c).textTheme, t = Tone.of(c);
      final g = chat.group, p = chat.peer;
      final inside = g == null || g.has(e.uid), admin = g?.isAdmin(e.uid) ?? false;
      Widget danger(IconData i, String s, Future<void> Function() f) => ListTile(leading: Icon(i, size: 18, color: t.danger), title: Text(s, style: TextStyle(color: t.danger)), onTap: f);
      void leavePage() => Navigator.of(c).popUntil((r) => r.isFirst);
      const more = Icon(LucideIcons.chevronRight, size: 17);
      final note = [
        if (p != null && p.nick.isNotEmpty && p.name.isNotEmpty) 'Calls themselves ${p.name}',
        if (p?.state == 'out') 'Has not accepted yet',
        if (p?.verified ?? false) 'Safety code checked',
      ].join('\n');

      return Panel(title: g == null ? 'Contact' : 'Group', children: [
        Center(child: Avatar(chat.title, id: chat.id, size: 80, group: chat.isGroup)),
        const SizedBox(height: 14),
        Text(chat.title, textAlign: TextAlign.center, style: x.headlineSmall),
        if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(note, textAlign: TextAlign.center, style: x.bodySmall)),
        const SizedBox(height: 26),
        if (p != null) Namesake(p, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16)),
        Group(children: [
          if (p != null)
            ListTile(
              leading: const Icon(LucideIcons.tag, size: 18), title: const Text('Nickname'), subtitle: const Text('Only you see it'), //
              trailing: Text(p.nick.isEmpty ? 'None' : p.nick, style: x.bodyMedium!.copyWith(color: t.quiet)), onTap: () => editNick(c, p),
            ),
          SwitchListTile(secondary: const Icon(LucideIcons.bellOff, size: 18), title: const Text('Mute notifications'), value: chat.muted, onChanged: (v) => e.setMuted(id, v)),
          if (inside)
            ListTile(leading: const Icon(LucideIcons.timer, size: 18), title: const Text('Disappearing messages'), trailing: Text(_timers[chat.timer] ?? '${chat.timer} s', style: x.bodyMedium!.copyWith(color: t.quiet)), onTap: () => _timer(c, chat.timer)),
          if (p != null) ListTile(leading: const Icon(LucideIcons.shieldCheck, size: 18), title: const Text('Safety code'), subtitle: const Text('Make sure this really is them'), trailing: more, onTap: () => go(c, Safety(p))),
          if (admin)
            ListTile(
              leading: const Icon(LucideIcons.pencil, size: 18),
              title: const Text('Rename group'),
              onTap: () async {
                final n = await askText(c, title: 'Group name', initial: g!.name, action: 'Save');
                if (n != null && n.isNotEmpty && c.mounted) await attempt(c, () => e.updateGroup(id, title: n));
              },
            ),
        ]),
        if (g != null)
          Group(title: '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}', children: [
            if (admin) ListTile(leading: const SizedBox(width: 36, child: Icon(LucideIcons.userPlus, size: 18)), title: const Text('Add people'), onTap: () => go(c, _AddMembers(g))),
            for (final m in g.members) _member(c, g, m, admin),
          ]),
        Group(children: [
          if (g != null && inside)
            danger(LucideIcons.logOut, 'Leave group', () async {
              if (await confirm(c, title: 'Leave ${g.name}?', body: 'You will stop getting its messages.', action: 'Leave') && c.mounted) await attempt(c, () => e.leaveGroup(id));
            }),
          danger(LucideIcons.trash2, inside && g != null ? 'Clear messages' : 'Delete chat', () async {
            if (!await confirm(c, title: 'Delete these messages?', body: 'They are erased from this device. Other people keep their copies.', action: 'Delete')) return;
            await e.deleteChat(id);
            HomeState.current?.select(null);
            leavePage();
          }),
          if (p != null)
            danger(LucideIcons.ban, p.state == 'blocked' ? 'Unblock' : 'Block', () async {
              final on = p.state != 'blocked';
              if (on && !await confirm(c, title: 'Block ${p.label}?', body: 'Their messages and calls will be ignored. They are not told.', action: 'Block')) return;
              await e.block(p.uid, on: on);
              HomeState.current?.select(null);
              leavePage();
            }),
        ]),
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
          leading: Avatar(me ? e.name : name, id: m.uid, size: 36),
          title: Text(name),
          subtitle: m.admin ? const Text('Admin') : null,
          trailing: me
              ? null
              : PopupMenuButton<int>(
                  tooltip: 'Options for $name',
                  icon: const Icon(LucideIcons.ellipsis, size: 18),
                  onSelected: (v) => attempt(c, () async {
                    switch (v) {
                      case 0:
                        // Being in a group is enough to know their key.
                        await e.addContact(Invite(m.uid, p?.name ?? m.name, '${e.server}', ''));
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
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Names can be copied, but this code cannot. Ask ${widget.p.label} to open this same page, then compare the numbers in person or on a call.\n\nIf they match, you are talking to the right person and nobody else can read this chat.', style: x.bodyLarge),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
            decoration: BoxDecoration(color: Tone.of(context).raised, borderRadius: BorderRadius.circular(12), border: Border.all(color: Tone.of(context).line)),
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
