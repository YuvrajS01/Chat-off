import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'add.dart';
import 'appearance.dart' show ProfileTop;
import 'calls.dart';
import 'chat.dart' show FileCard;
import 'pictures.dart';
import 'starred.dart';
import 'home.dart';
import 'lock.dart';
import 'photo.dart';
import 'play.dart' show Poke;
import 'theme.dart';
import 'widgets.dart';

const _timers = {0: 'Off', 60: '1 minute', 3600: '1 hour', 86400: '1 day', 604800: '1 week', 2419200: '4 weeks'};

/// How long new messages last in [chat].
Future<void> pickTimer(BuildContext c, Chat chat) async {
  final v = await showDialog<int>(
    context: c,
    builder: (c) => SimpleDialog(title: const Text('Disappearing messages'), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s24, 0, s24, s8),
        child: Text('New messages are erased for everyone this long after being read. Someone could still take a screenshot.', style: Theme.of(c).textTheme.bodySmall),
      ),
      for (final e in _timers.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, e.key),
          child: Row(children: [Expanded(child: Text(e.value)), if (e.key == chat.timer) const Icon(LucideIcons.check, size: i16)]),
        ),
    ]),
  );
  if (v != null && v != chat.timer && c.mounted) await attempt(c, () => App.i.engine.setTimer(chat.id, v));
}

Future<void> saveText(BuildContext c, Chat chat) => attempt(c, () async {
  final s = await App.i.engine.transcript(chat);
  final name = chat.title.replaceAll(RegExp(r'[^\p{L}\p{N} _-]', unicode: true), '').trim();
  final done = await FilePicker.saveFile(fileName: '${name.isEmpty ? 'chat' : name}.txt', bytes: utf8.encode(s));
  if (done != null && c.mounted) toast(c, 'Saved');
});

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
  const Details(this.id, {super.key, this.onClose, this.first});
  final String id;

  /// The chat as the page that leads here knows it.
  final Chat? first;

  /// Set when this stands beside the chat rather than on its own.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Shut(id, alone: onClose == null, child: Live(
    empty: const Scaffold(),
    first: first,
    query: () => App.i.engine.chat(id),
    builder: (c, chat) {
      if (chat == null) return const Scaffold();
      final e = App.i.engine, x = Theme.of(c).textTheme, t = Tone.of(c);
      final g = chat.group, p = chat.peer;
      final inside = g == null || g.has(e.uid), admin = g?.isAdmin(e.uid) ?? false;
      Widget danger(IconData i, String s, Future<void> Function() f) => ListTile(leading: Icon(i, size: i20, color: t.danger), title: Text(s, style: TextStyle(color: t.danger)), onTap: f);
      void leavePage() => Navigator.of(c).popUntil((r) => r.isFirst);
      const more = Icon(LucideIcons.chevronRight, size: i16);
      final note = [
        if (p != null && p.nick.isNotEmpty && p.name.isNotEmpty) 'Calls themselves ${p.name}',
        if (p?.state == 'out') 'Has not accepted yet',
        if (p?.verified ?? false) 'Safety code checked',
      ].join('\n');

      final canCall = canRing(chat);

      return Panel(title: chat.isNotes ? 'Notes to self' : g == null ? 'Contact' : 'Group', onClose: onClose, children: [
        ProfileTop(
          id, group: chat.isGroup, //
          child: Semantics(
            container: true, button: admin || e.photo(id) != null, label: admin ? 'Change group photo' : 'View photo', //
            child: InkWell(
              customBorder: g == null ? const CircleBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(r24)),
              onTap: admin ? () => changePhoto(c, id, group: true) : (e.photo(id) == null ? null : () => viewPhoto(c, id, chat.title)),
              child: Stack(clipBehavior: Clip.none, children: [
                if (admin || e.photo(id) != null) FaceHero(chat, size: 96, on: onClose == null && !isWide(c)) else Poke(builder: (_, s) => FaceHero(chat, size: 96, on: onClose == null && !isWide(c), startled: s)),
                if (admin) const Positioned(right: -4, bottom: -4, child: EditBadge()),
              ]),
            ),
          ),
        ),
        const SizedBox(height: s16),
        Text(chat.title, textAlign: TextAlign.center, style: x.headlineSmall),
        if (p != null && p.about.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(s32, s8, s32, 0), child: Text(p.about, textAlign: TextAlign.center, style: x.bodyLarge)),
        if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: s4), child: Text(note, textAlign: TextAlign.center, style: x.bodySmall)),
        const SizedBox(height: s24),
        Padding(
          padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
          child: Row(children: [
            for (final (i, (icon, label, tap)) in [
              if (canCall) (LucideIcons.phone, 'Call', () => ring(c, id, video: false)),
              if (canCall) (LucideIcons.video, 'Video', () => ring(c, id, video: true)),
              (LucideIcons.search, 'Search', () => openCommands(c, within: chat)),
              (LucideIcons.images, 'Media', () => go(c, Media(chat))),
              (LucideIcons.star, 'Starred', () => go(c, Starred(within: chat))),
            ].indexed) ...[if (i > 0) const SizedBox(width: s8), Expanded(child: Quick(icon, label, tap))],
          ]),
        ),
        if (p != null) Namesake(p, padding: const EdgeInsets.fromLTRB(s16, 0, s16, s16)),
        Group(children: [
          if (p != null && !p.isSelf)
            ListTile(
              leading: const Icon(LucideIcons.tag, size: i20), title: const Text('Nickname'), subtitle: const Text('Only you see it'), //
              trailing: Text(p.nick.isEmpty ? 'None' : p.nick, style: x.bodyMedium!.copyWith(color: t.quiet)), onTap: () => editNick(c, p),
            ),
          SwitchListTile(secondary: const Icon(LucideIcons.pin, size: i20), title: const Text('Pin to top'), value: chat.pinned, onChanged: (v) => e.setPinned(id, v)),
          if (!chat.isNotes) SwitchListTile(secondary: const Icon(LucideIcons.bellOff, size: i20), title: const Text('Mute notifications'), subtitle: chat.mutedUntil > 0 ? Text('Until ${untilTime(chat.mutedUntil)}') : null, value: chat.muted, onChanged: (_) => toggleMute(c, chat)),
          if (isAndroid)
            ValueListenableBuilder(
              valueListenable: App.i.shut,
              builder: (c, all, _) => SwitchListTile(
                secondary: const Icon(LucideIcons.lockKeyhole, size: i20), title: const Text('Lock this chat'), subtitle: const Text('Ask for your fingerprint, face or screen lock to open it. Notices and the list of chats stop showing what is in it'), //
                value: all.contains(id),
                onChanged: (v) async {
                  if (await App.i.setShut(id, v) == null && c.mounted) toast(c, 'Set up a screen lock on this phone first');
                },
              ),
            ),
          if (inside)
            ListTile(leading: const Icon(LucideIcons.timer, size: i20), title: const Text('Disappearing messages'), trailing: Text(_timers[chat.timer] ?? '${chat.timer} s', style: x.bodyMedium!.copyWith(color: t.quiet)), onTap: () => pickTimer(c, chat)),
          if (p != null && !p.isSelf) ListTile(leading: const Icon(LucideIcons.shieldCheck, size: i20), title: const Text('Safety code'), subtitle: const Text('Make sure this really is them'), trailing: more, onTap: () => go(c, Safety(p))),
          if (admin)
            ListTile(
              leading: const Icon(LucideIcons.pencil, size: i20),
              title: const Text('Rename group'),
              onTap: () async {
                final n = await askText(c, title: 'Group name', initial: g!.name, action: 'Save');
                if (n != null && n.isNotEmpty && c.mounted) await attempt(c, () => e.updateGroup(id, title: n));
              },
            ),
        ]),
        if (g != null)
          Group(title: '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}', children: [
            if (admin) ListTile(leading: const SizedBox(width: 36, child: Icon(LucideIcons.userPlus, size: i20)), title: const Text('Add people'), onTap: () => go(c, _AddMembers(g))),
            for (final m in g.members) _member(c, g, m, admin),
          ]),
        if (p != null && !p.isSelf)
          Live(
            query: () => e.groupsWith(id),
            builder: (c, all) => all.isEmpty
                ? const SizedBox.shrink()
                : Group(title: 'Groups you share', children: [
                    for (final k in all) ListTile(leading: Avatar(k.title, id: k.id, size: 36, group: true), title: Text(k.title), subtitle: Text('${k.group!.members.length} members'), onTap: () => openChat(c, k.id)),
                  ]),
          ),
        Group(children: [
          ListTile(leading: const Icon(LucideIcons.fileText, size: i20), title: const Text('Save as text'), subtitle: const Text('A copy anyone can open, so keep it somewhere safe'), onTap: () => saveText(c, chat)),
          if (g != null && inside)
            danger(LucideIcons.logOut, 'Leave group', () async {
              if (await confirm(c, title: 'Leave ${g.name}?', body: 'You will stop getting its messages.', action: 'Leave') && c.mounted) await attempt(c, () => e.leaveGroup(id));
            }),
          danger(LucideIcons.trash2, inside && g != null ? 'Clear messages' : 'Delete chat', () async {
            if (!await confirm(c, title: 'Delete these messages?', body: chat.isNotes ? 'They are erased from this device. Linked devices keep their copies.' : 'They are erased from this device. Other people keep their copies.', action: 'Delete')) return;
            await e.deleteChat(id);
            HomeState.current?.select(null);
            leavePage();
          }),
          if (p != null && !p.isSelf)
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
  ));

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
                  icon: const Icon(LucideIcons.ellipsis, size: i20),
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

/// Someone's picture, which grows from the top of the chat into their page.
class FaceHero extends StatelessWidget {
  const FaceHero(this.c, {super.key, required this.size, required this.on, this.startled = false});
  final Chat c;
  final double size;
  final bool on, startled;
  @override
  Widget build(BuildContext context) {
    final face = Avatar(c.title, id: c.id, size: size, group: c.isGroup, startled: startled);
    if (!on || MediaQuery.disableAnimationsOf(context)) return face;
    return Hero(
      tag: 'face${c.id}',
      // The picture already on screen, so there is no wait for another size of it.
      flightShuttleBuilder: (_, _, _, from, _) => FittedBox(child: (from.widget as Hero).child),
      child: face,
    );
  }
}

/// A small pencil on a photo that can be changed.
class EditBadge extends StatelessWidget {
  const EditBadge({super.key, this.size = s32});
  final double size;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Container(
      width: size, height: size, //
      decoration: BoxDecoration(color: t.ink, shape: BoxShape.circle, border: Border.all(color: t.paper, width: 2.5)),
      child: Icon(LucideIcons.camera, size: size * .45, color: t.paper),
    );
  }
}

/// Every photo and file in a chat.
class Media extends StatelessWidget {
  const Media(this.chat, {super.key});
  final Chat chat;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: panelBar(
          context, 'Photos and files',
          below: TabBar(
            tabs: const [Tab(text: 'Photos', height: reach), Tab(text: 'Files', height: reach)], //
            labelStyle: x.labelLarge, unselectedLabelStyle: x.labelLarge, labelColor: t.ink, unselectedLabelColor: t.quiet, indicatorColor: t.ink, indicatorSize: TabBarIndicatorSize.label, dividerColor: t.line,
          ),
        ),
        body: Live(
          query: () => App.i.engine.media(chat.id),
          builder: (c, all) {
            final photos = [for (final m in all) if (m.isImage && !m.isSticker) m], files = [for (final m in all) if (!m.isImage && !m.isVoice) m];
            Widget none(IconData i, String s) => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: i24, color: t.quiet), const SizedBox(height: s12), Text(s, style: x.bodyMedium!.copyWith(color: t.quiet))]));
            return TabBarView(children: [
              photos.isEmpty
                  ? none(LucideIcons.image, 'No photos yet')
                  : GridView.builder(
                      padding: const EdgeInsets.all(s4),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 150, mainAxisSpacing: s4, crossAxisSpacing: s4),
                      itemCount: photos.length,
                      itemBuilder: (_, i) => Photo(photos[i], key: ValueKey(photos[i].id), shape: PhotoShape.tile),
                    ),
              files.isEmpty
                  ? none(LucideIcons.fileText, 'No files yet')
                  : ListView.separated(
                      padding: const EdgeInsets.all(s16), itemCount: files.length, separatorBuilder: (_, _) => const SizedBox(height: s8), //
                      itemBuilder: (_, i) => FileCard(files[i], note: dayLabel(files[i].ts)),
                    ),
            ]);
          },
        ),
      ),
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
      padding: const EdgeInsets.all(s16),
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
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Names can be copied, but this code cannot. Ask ${widget.p.label} to open this same page, then compare the numbers in person or on a call.\n\nIf they match, you are talking to the right person and nobody else can read this chat.', style: x.bodyLarge),
          const SizedBox(height: s24),
          Container(
            padding: const EdgeInsets.symmetric(vertical: s24, horizontal: s12),
            decoration: BoxDecoration(color: Tone.of(context).raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: Tone.of(context).line)),
            child: Column(children: [
              for (var r = 0; r < 4; r++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: s4),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    for (var i = 0; i < 3; i++) Text(_code[r * 3 + i], style: x.titleLarge!.copyWith(letterSpacing: 2, fontWeight: FontWeight.w500, fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: s24),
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
