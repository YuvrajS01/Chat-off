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
    if (!wide) return const Scaffold(body: SafeArea(child: ChatList()), floatingActionButton: _NewButton());
    return Scaffold(
      body: Row(children: [
        SizedBox(width: 340, child: Scaffold(body: SafeArea(child: ChatList(selected: _selected)), floatingActionButton: const _NewButton())),
        const VerticalDivider(),
        Expanded(
          child: _selected == null
              ? Center(child: Opacity(opacity: .25, child: Mark(key: const ValueKey('empty'), size: 72)))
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
    return PopupMenuButton<int>(
      tooltip: 'New',
      position: PopupMenuPosition.over,
      offset: const Offset(0, -116),
      onSelected: (v) => go(context, v == 0 ? const AddPerson() : const NewGroup()),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 0, child: Text('Add someone')),
        PopupMenuItem(value: 1, child: Text('New group')),
      ],
      child: Container(
        width: 58, height: 58, //
        decoration: BoxDecoration(color: t.ink, borderRadius: BorderRadius.circular(18)),
        child: Icon(Icons.add, color: t.paper, size: 26),
      ),
    );
  }
}

class ChatList extends StatelessWidget {
  const ChatList({super.key, this.selected});
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
        child: Row(children: [
          Expanded(child: Text('Chats', style: x.headlineSmall)),
          IconButton(tooltip: 'Settings', onPressed: () => go(context, const Settings()), icon: const Icon(Icons.tune)),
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
            return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
              for (final r in requests) _Request(r),
              for (final k in chats) _Row(k, selected: k.id == selected),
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
            : (mesh.on ? 'Offline · $near' : 'Offline. Messages will send when you reconnect.');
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
            margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: Tone.of(c).surface, borderRadius: BorderRadius.circular(12)),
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
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('It is quiet here', style: x.titleLarge),
          const SizedBox(height: 6),
          Text('Add someone by scanning their code or sending them your link.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: Tone.of(context).quiet)),
          const SizedBox(height: 20),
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
  Widget build(BuildContext context) => ListTile(
    leading: Avatar(p.label),
    title: Text(p.label, style: Theme.of(context).textTheme.titleMedium),
    subtitle: const Text('Wants to chat with you'),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: 'Block', onPressed: () => attempt(context, () => App.i.engine.block(p.uid)), icon: const Icon(Icons.close)),
      const SizedBox(width: 4),
      IconButton.filled(
        tooltip: 'Accept',
        style: IconButton.styleFrom(backgroundColor: Tone.accent, foregroundColor: Tone.onAccent),
        onPressed: () => attempt(context, () => App.i.engine.accept(p.uid)),
        icon: const Icon(Icons.check),
      ),
    ]),
    onTap: () => openChat(context, p.uid),
  );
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
      color: selected ? t.surface : Colors.transparent,
      child: InkWell(
        onTap: () => openChat(context, c.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: Row(children: [
            Avatar(c.title, group: c.isGroup),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                const SizedBox(height: 2),
                Text(line.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium!.copyWith(color: unread ? t.ink : t.quiet, height: 1.3)),
              ]),
            ),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(p == null ? '' : shortTime(p.ts), style: x.labelSmall),
              const SizedBox(height: 6),
              if (unread)
                Semantics(
                  label: '${c.unread} unread',
                  excludeSemantics: true,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 20), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), alignment: Alignment.center, //
                    decoration: BoxDecoration(color: c.muted ? t.line : Tone.accent, borderRadius: BorderRadius.circular(10)),
                    child: Text('${c.unread}', style: x.labelSmall!.copyWith(color: c.muted ? t.ink : Tone.onAccent, fontWeight: FontWeight.w600)),
                  ),
                )
              else if (c.muted)
                Icon(Icons.notifications_off_outlined, size: 15, color: t.quiet)
              else
                const SizedBox(height: 18),
            ]),
          ]),
        ),
      ),
    );
  }
}
