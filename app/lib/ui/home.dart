import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'add.dart';
import 'chat.dart';
import 'settings.dart';
import 'theme.dart';
import 'widgets.dart';

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => HomeState();
}

class HomeState extends State<Home> {
  static HomeState? current;
  String? _selected;

  bool get wide => MediaQuery.sizeOf(context).width >= 840;

  @override
  void initState() {
    super.initState();
    current = this;
    App.i.onOpenChat = (c) {
      if (mounted) openChat(context, c);
    };
    Notices.launchChat().then((c) {
      if (c != null && c.isNotEmpty && mounted) openChat(context, c);
    });
  }

  @override
  void dispose() {
    if (current == this) current = null;
    super.dispose();
  }

  void select(String? id) => setState(() => _selected = id);

  @override
  Widget build(BuildContext context) {
    if (!wide) return const Scaffold(body: SafeArea(bottom: false, child: ChatList()), floatingActionButton: _NewButton());
    final t = Tone.of(context);
    return Scaffold(
      body: Row(children: [
        SizedBox(
          width: 372,
          child: Scaffold(
            backgroundColor: t.surface,
            body: SafeArea(child: ChatList(selected: _selected, wide: true)),
            floatingActionButton: const _NewButton(),
          ),
        ),
        Expanded(
          child: _selected == null
              ? Center(
                  key: const ValueKey('empty'),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Mark(size: 96),
                    const SizedBox(height: 28),
                    Text('Pick up where you left off', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Text('Choose a chat on the left.', style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: t.quiet)),
                  ]),
                )
              : ChatScreen(_selected!, key: ValueKey(_selected), pane: true),
        ),
      ]),
    );
  }
}

/// Shows a chat beside the list on wide screens, or on top of it on phones.
void openChat(BuildContext c, String id) {
  final h = HomeState.current;
  final nav = Navigator.of(c);
  nav.popUntil((r) => r.isFirst);
  if (h != null && h.wide) return h.select(id);
  nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(id)));
}

class _NewButton extends StatelessWidget {
  const _NewButton();
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Tooltip(
      message: 'New',
      child: Material(
        color: t.brand,
        borderRadius: leaf(64, square: const {Corner.bottomRight}, tip: 6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            final v = await chooseOne(context, const [(Icons.person_add_alt_1_rounded, 'Add someone', 0), (Icons.group_add_rounded, 'New group', 1)]);
            if (v != null && context.mounted) await go(context, v == 0 ? const AddPerson() : const NewGroup());
          },
          child: SizedBox.square(dimension: 64, child: Icon(Icons.add_rounded, color: t.onBrand, size: 30)),
        ),
      ),
    );
  }
}

class ChatList extends StatefulWidget {
  const ChatList({super.key, this.selected, this.wide = false});
  final String? selected;
  final bool wide;
  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text('Chats', style: x.displaySmall))),
          Tooltip(
            message: 'Settings',
            child: InkWell(
              borderRadius: leaf(44, square: const {Corner.bottomRight}),
              onTap: () => go(context, const Settings()),
              child: Live(query: () async => App.i.engine.name, builder: (_, n) => Avatar(n, size: 44)),
            ),
          ),
        ]),
      ),
      const _StatusLine(),
      Expanded(
        child: Live(
          query: () async => (await App.i.engine.chats(), await App.i.engine.peers('in')),
          builder: (c, d) {
            final (all, requests) = d;
            final chats = [for (final k in all) if (k.peer?.state != 'in') k];
            if (chats.isEmpty && requests.isEmpty) return const _Empty();
            final want = _find.trim().toLowerCase();
            final shown = [for (final k in chats) if (k.title.toLowerCase().contains(want)) k];
            return ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 104), children: [
              // Only worth the space once the list outgrows a screen.
              if (chats.length > 7)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: TextField(
                    onChanged: (v) => setState(() => _find = v),
                    decoration: InputDecoration(hintText: 'Find a chat', isDense: true, prefixIcon: const Icon(Icons.search_rounded), fillColor: widget.wide ? t.paper : null),
                  ),
                ),
              for (final r in requests) _Request(r),
              for (final k in shown) _Row(k, selected: k.id == widget.selected),
              if (shown.isEmpty && want.isNotEmpty) Padding(padding: const EdgeInsets.all(24), child: Text('No chat called “${_find.trim()}”.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet))),
            ]);
          },
        ),
      ),
    ]);
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine();
  @override
  Widget build(BuildContext context) => Live(
    query: () async => (App.i.engine.online, App.i.engine.problem),
    builder: (c, d) => ValueListenableBuilder(
      valueListenable: App.i.meshState,
      builder: (c, mesh, _) {
        final (online, problem) = d;
        final near = mesh.near == 1 ? '1 phone nearby' : '${mesh.near} phones nearby';
        final text = problem == 'join_code'
            ? 'This relay needs a join code. Tap to enter it.'
            : problem == 'rate' || problem == 'internal' || problem == 'full' || problem == 'timeout'
            ? 'The relay is busy. Trying again shortly.'
            : problem != null
            ? 'The relay refused this account ($problem).'
            : online
            ? (mesh.on && mesh.near > 0 ? near : null)
            : (mesh.on ? 'Offline, $near' : 'Offline. Messages will send when you reconnect.');
        if (text == null) return const SizedBox.shrink();
        return InkWell(
          onTap: problem == 'join_code'
              ? () async {
                  final v = await askText(c, title: 'Join code', action: 'Continue', max: 100);
                  if (v == null) return;
                  await App.i.engine.db.set('code', v);
                  App.i.engine.reconnect();
                }
              : null,
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(color: Tone.of(c).line, borderRadius: BorderRadius.circular(20)),
            child: Text(text, style: Theme.of(c).textTheme.bodySmall!.copyWith(color: Tone.of(c).ink)),
          ),
        );
      },
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 80),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Mark(size: 120, apart: .5),
          const SizedBox(height: 32),
          Text('Who do you want to talk to?', textAlign: TextAlign.center, style: x.headlineSmall),
          const SizedBox(height: 8),
          Text('Let them scan your code, or send them your link.', textAlign: TextAlign.center, style: x.bodyLarge!.copyWith(color: Tone.of(context).quiet)),
          const SizedBox(height: 28),
          FilledButton(onPressed: () => go(context, const AddPerson()), child: const Text('Add someone')),
        ]),
      ),
    );
  }
}

class _Request extends StatelessWidget {
  const _Request(this.p);
  final Peer p;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), hue = Hue.of(p.uid), x = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: hue.fill(t), borderRadius: BorderRadius.circular(28)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${p.label} wants to chat', style: x.titleMedium!.copyWith(color: hue.on(t))),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: hue.on(t), side: BorderSide(color: hue.on(t).withValues(alpha: .35), width: 1.5), minimumSize: const Size(0, 48)),
              onPressed: () => attempt(context, () => App.i.engine.block(p.uid)),
              child: const Text('Block'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: hue.on(t), foregroundColor: hue.fill(t), minimumSize: const Size(0, 48)),
              onPressed: () => attempt(context, () => App.i.engine.accept(p.uid)),
              child: const Text('Accept'),
            ),
          ),
        ]),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.c, {required this.selected});
  final Chat c;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final p = c.preview, unread = c.unread > 0;
    final mine = p != null && p.sender == App.i.engine.uid && p.kind != 'info';
    final waiting = c.peer?.state == 'out';
    final line = p == null ? (waiting ? 'Waiting for them to accept' : 'Say hello') : '${mine ? 'You: ' : ''}${p.summary}';
    return Material(
      color: selected ? t.paper : Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openChat(context, c.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            Avatar(c.title, id: c.id, size: 56, group: c.isGroup),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Expanded(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(fontWeight: unread ? FontWeight.w700 : null))),
                  const SizedBox(width: 10),
                  Text(p == null ? '' : shortTime(p.ts), style: x.labelSmall!.copyWith(color: unread ? t.ink : null)),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  Expanded(
                    child: Text(line.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium!.copyWith(color: unread ? t.ink : t.quiet, height: 1.35)),
                  ),
                  if (c.muted) Padding(padding: const EdgeInsets.only(left: 8), child: Icon(Icons.notifications_off_rounded, size: 16, color: t.quiet)),
                  if (unread)
                    Semantics(
                      label: '${c.unread} unread',
                      excludeSemantics: true,
                      child: Container(
                        height: 22, constraints: const BoxConstraints(minWidth: 22), margin: const EdgeInsets.only(left: 8), padding: const EdgeInsets.symmetric(horizontal: 7), //
                        decoration: BoxDecoration(color: c.muted ? t.line : Tone.accent, borderRadius: leaf(22)),
                        child: Center(
                          widthFactor: 1,
                          child: Text('${c.unread}', style: x.labelSmall!.copyWith(height: 1, color: c.muted ? t.ink : Tone.onAccent, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
