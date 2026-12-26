import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

  @override
  void initState() {
    super.initState();
    current = this;
    HardwareKeyboard.instance.addHandler(_key);
    App.i.onOpenChat = (c) {
      if (mounted) openChat(context, c);
    };
    Notices.launchChat().then((c) {
      if (c != null && c.isNotEmpty && mounted) openChat(context, c);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    if (current == this) current = null;
    super.dispose();
  }

  bool get wide => isWide(context);

  // Ctrl+K or Cmd+K, from anywhere on the main screen.
  bool _key(KeyEvent e) {
    final k = HardwareKeyboard.instance;
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.keyK || !(k.isControlPressed || k.isMetaPressed)) return false;
    if (ModalRoute.of(context)?.isCurrent ?? false) openCommands(context);
    return true;
  }

  void select(String? id) => setState(() => _selected = id);

  @override
  Widget build(BuildContext context) {
    if (!wide) return const Scaffold(body: SafeArea(bottom: false, child: ChatList()));
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Scaffold(
      body: Row(children: [
        Container(
          width: 320,
          decoration: BoxDecoration(color: t.side, border: Border(right: BorderSide(color: t.line))),
          child: Material(type: MaterialType.transparency, child: SafeArea(child: ChatList(selected: _selected, wide: true))),
        ),
        Expanded(
          child: _selected == null
              ? Center(
                  key: const ValueKey('empty'),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Mark(size: 36, color: t.line),
                    const SizedBox(height: 24),
                    Text('No chat open', style: x.titleMedium),
                    const SizedBox(height: 6),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('Choose one on the left, or press', style: x.bodySmall),
                      const SizedBox(width: 7),
                      Keycap(_shortcut),
                    ]),
                  ]),
                )
              : ChatScreen(_selected!, key: ValueKey(_selected), pane: true),
        ),
      ]),
    );
  }
}

String get _shortcut => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS ? '⌘ K' : 'Ctrl K';

/// Shows a chat beside the list on wide screens, or on top of it on phones.
void openChat(BuildContext c, String id) {
  final h = HomeState.current;
  final nav = Navigator.of(c);
  nav.popUntil((r) => r.isFirst);
  if (h != null && h.wide) return h.select(id);
  nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(id)));
}

/// Finds a chat or runs an action, all from the keyboard.
Future<void> openCommands(BuildContext c) async {
  final chats = [for (final k in await App.i.engine.chats()) if (k.peer?.state != 'in') k];
  if (!c.mounted) return;
  final dark = Theme.of(c).brightness == Brightness.dark;
  final all = <_Command>[
    for (final k in chats) _Command(k.title, () => openChat(c, k.id), chat: k),
    _Command('Add someone', () => go(c, const AddPerson()), icon: LucideIcons.userPlus),
    _Command('New group', () => go(c, const NewGroup()), icon: LucideIcons.users),
    _Command(dark ? 'Switch to light' : 'Switch to dark', () => App.i.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark), icon: dark ? LucideIcons.sun : LucideIcons.moon),
    _Command('Settings', () => go(c, const Settings()), icon: LucideIcons.settings),
  ];
  final pick = await showGeneralDialog<_Command>(
    context: c, barrierDismissible: true, barrierLabel: 'Close search', barrierColor: Color(dark ? 0x99000000 : 0x3318191B), transitionDuration: const Duration(milliseconds: 120), //
    transitionBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    pageBuilder: (_, _, _) => _Commands(all),
  );
  if (c.mounted) pick?.run();
}

class _Command {
  const _Command(this.label, this.run, {this.icon, this.chat});
  final String label;
  final VoidCallback run;
  final IconData? icon;
  final Chat? chat;
}

class _Commands extends StatefulWidget {
  const _Commands(this.all);
  final List<_Command> all;
  @override
  State<_Commands> createState() => _CommandsState();
}

class _CommandsState extends State<_Commands> {
  String _text = '';
  int _at = 0;

  List<_Command> get _shown {
    final w = _text.trim().toLowerCase();
    if (w.isEmpty) return [...widget.all.where((k) => k.chat != null).take(6), ...widget.all.where((k) => k.chat == null)];
    // Names that start with the text come first.
    final hits = [for (final k in widget.all) if (k.label.toLowerCase().contains(w)) k];
    return [...hits.where((k) => k.label.toLowerCase().startsWith(w)), ...hits.where((k) => !k.label.toLowerCase().startsWith(w))].take(9).toList();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final n = _shown.length;
    final step = e.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : (e.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 0);
    if (step == 0 || n == 0) return KeyEventResult.ignored;
    setState(() => _at = (_at + step) % n);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, shown = _shown, h = MediaQuery.sizeOf(context).height;
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          margin: EdgeInsets.fromLTRB(12, isWide(context) ? h * .16 : 12, 12, 12),
          constraints: const BoxConstraints(maxWidth: 560),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(16), border: Border.all(color: t.line), boxShadow: t.shadow),
          child: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Focus(
                onKeyEvent: _key,
                child: TextField(
                  autofocus: true,
                  style: x.bodyLarge!.copyWith(fontSize: 16),
                  onChanged: (v) => setState(() {
                    _text = v;
                    _at = 0;
                  }),
                  onSubmitted: (_) => shown.isEmpty ? null : Navigator.pop(context, shown[_at]),
                  decoration: const InputDecoration(
                    hintText: 'Find a chat or an action', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, //
                    contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 18),
                  ),
                ),
              ),
              const Divider(),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (shown.isEmpty) Padding(padding: const EdgeInsets.all(18), child: Text('Nothing matches “${_text.trim()}”.', style: x.bodyMedium!.copyWith(color: t.quiet))),
                    for (final (i, k) in shown.indexed) ...[
                      if (i > 0 && k.chat == null && shown[i - 1].chat != null) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Divider()),
                      MouseRegion(
                        onEnter: (_) => setState(() => _at = i),
                        child: InkWell(
                          onTap: () => Navigator.pop(context, k),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            height: 46, padding: const EdgeInsets.symmetric(horizontal: 12), //
                            decoration: BoxDecoration(color: i == _at ? t.fill : null, borderRadius: BorderRadius.circular(10)),
                            child: Row(children: [
                              SizedBox(width: 28, child: Center(child: k.chat != null ? Avatar(k.label, size: 28, group: k.chat!.isGroup) : Icon(k.icon, size: 18, color: t.quiet))),
                              const SizedBox(width: 12),
                              Expanded(child: Text(k.label, overflow: TextOverflow.ellipsis, style: x.bodyMedium!.copyWith(fontWeight: FontWeight.w500))),
                              if (i == _at) Icon(LucideIcons.cornerDownLeft, size: 15, color: t.quiet),
                            ]),
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class ChatList extends StatelessWidget {
  const ChatList({super.key, this.selected, this.wide = false});
  final String? selected;
  final bool wide;

  Future<void> _new(BuildContext c) async {
    final v = await pickOne(c, const [Pick(LucideIcons.userPlus, 'Add someone', 0), Pick(LucideIcons.users, 'New group', 1)]);
    if (v != null && c.mounted) await go(c, v == 0 ? const AddPerson() : const NewGroup());
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(wide ? 18 : 20, wide ? 8 : 12, wide ? 10 : 12, wide ? 6 : 8),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text('Chats', style: wide ? x.titleMedium : x.headlineSmall))),
          Tool('New', LucideIcons.squarePen, () => _new(context), color: t.ink),
          const SizedBox(width: 2),
          Tooltip(
            message: 'Settings',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => go(context, const Settings()),
              child: Padding(padding: const EdgeInsets.all(5), child: Live(query: () async => App.i.engine.name, builder: (_, n) => Avatar(n, size: 30))),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Semantics(
          button: true, label: 'Search', excludeSemantics: true, onTap: () => openCommands(context), //
          child: Material(
            color: wide ? t.raised : t.fill,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: wide ? BorderSide(color: t.line) : BorderSide.none),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => openCommands(context),
              child: SizedBox(
                height: wide ? 36 : 42,
                child: Row(children: [
                  const SizedBox(width: 11),
                  Icon(LucideIcons.search, size: 16, color: t.quiet),
                  const SizedBox(width: 9),
                  Expanded(child: Text('Search', style: x.bodyMedium!.copyWith(color: t.quiet))),
                  if (wide) Keycap(_shortcut),
                  const SizedBox(width: 7),
                ]),
              ),
            ),
          ),
        ),
      ),
      const _StatusLine(),
      Expanded(
        child: Live(
          query: () async => (await App.i.engine.chats(), await App.i.engine.peers('in')),
          builder: (c, d) {
            final (all, requests) = d;
            final chats = [for (final k in all) if (k.peer?.state != 'in') k];
            if (chats.isEmpty && requests.isEmpty) return const _Empty();
            return ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 24), children: [
              for (final r in requests) _Request(r),
              for (final k in chats) _Row(k, selected: k.id == selected, wide: wide),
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
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: Tone.of(c).fill, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(problem == 'join_code' ? LucideIcons.keyRound : (online && problem == null ? LucideIcons.bluetooth : LucideIcons.cloudOff), size: 16, color: Tone.of(c).quiet),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: Theme.of(c).textTheme.bodySmall!.copyWith(color: Tone.of(c).ink))),
            ]),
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
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 72),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 52, height: 52, //
            decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line), boxShadow: [t.shadow.last]),
            child: Icon(LucideIcons.userPlus, size: 22, color: t.ink),
          ),
          const SizedBox(height: 20),
          Text('Add your first contact', textAlign: TextAlign.center, style: x.titleLarge),
          const SizedBox(height: 6),
          Text('Let them scan your code, or send them your link.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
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
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final small = ButtonStyle(minimumSize: const WidgetStatePropertyAll(Size(0, 40)));
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Avatar(p.label, size: 32),
          const SizedBox(width: 11),
          Expanded(child: Text('${p.label} wants to chat', style: x.labelLarge)),
        ]),
        const SizedBox(height: 13),
        Row(children: [
          Expanded(child: OutlinedButton(style: small, onPressed: () => attempt(context, () => App.i.engine.block(p.uid)), child: const Text('Block'))),
          const SizedBox(width: 8),
          Expanded(child: FilledButton(style: small, onPressed: () => attempt(context, () => App.i.engine.accept(p.uid)), child: const Text('Accept'))),
        ]),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.c, {required this.selected, required this.wide});
  final Chat c;
  final bool selected, wide;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final p = c.preview, unread = c.unread > 0;
    final mine = p != null && p.sender == App.i.engine.uid && p.kind != 'info' && p.kind != 'call';
    final line = p == null ? (c.peer?.state == 'out' ? 'Waiting for them to accept' : 'No messages yet') : p.summary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Material(
        color: selected ? t.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openChat(context, c.id),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 10 : 12, vertical: wide ? 9 : 12),
            child: Row(children: [
              Avatar(c.title, size: wide ? 36 : 44, group: c.isGroup),
              SizedBox(width: wide ? 11 : 13),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.labelLarge! : x.titleMedium!).copyWith(height: 1.3, fontWeight: unread ? FontWeight.w600 : FontWeight.w500))),
                    if (c.muted) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(LucideIcons.bellOff, size: 13, color: t.quiet, semanticLabel: 'Muted')),
                    const SizedBox(width: 8),
                    Text(p == null ? '' : shortTime(p.ts), style: x.labelSmall),
                  ]),
                  const SizedBox(height: 2),
                  Row(children: [
                    if (mine) Padding(padding: const EdgeInsets.only(right: 5), child: Tick(p.status)),
                    Expanded(child: Text(line.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.bodySmall! : x.bodyMedium!).copyWith(height: 1.4, color: unread ? t.ink : t.quiet))),
                    if (unread)
                      Semantics(
                        label: '${c.unread} unread',
                        excludeSemantics: true,
                        child: Container(
                          height: 18, constraints: const BoxConstraints(minWidth: 18), margin: const EdgeInsets.only(left: 8), padding: const EdgeInsets.symmetric(horizontal: 5), //
                          decoration: BoxDecoration(color: c.muted ? t.fill : const Color(0xFF2563EB), borderRadius: BorderRadius.circular(9)),
                          child: Center(widthFactor: 1, child: Text('${c.unread}', style: x.labelSmall!.copyWith(fontSize: 11, height: 1, color: c.muted ? t.quiet : Colors.white, fontWeight: FontWeight.w600))),
                        ),
                      ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
