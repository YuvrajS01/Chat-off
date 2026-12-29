import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide Shortcuts;

import '../app.dart';
import '../core/marks.dart';
import '../core/models.dart';
import '../platform/platform.dart';
import 'about.dart';
import 'add.dart';
import 'calls.dart';
import 'chat.dart';
import 'details.dart';
import 'glass.dart';
import 'nearby.dart';
import 'help.dart';
import 'people.dart';
import 'reveal.dart';
import 'agenda.dart';
import 'folders.dart';
import 'settings.dart';
import 'shortcuts.dart';
import 'starred.dart';
import 'play.dart';
import 'theme.dart';
import 'typing.dart';
import 'widgets.dart';

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => HomeState();
}

class HomeState extends State<Home> {
  static HomeState? current;
  String? _selected, _at;
  int _opened = 0;

  @override
  void initState() {
    super.initState();
    current = this;
    HardwareKeyboard.instance.addHandler(_key);
    App.i.onCover = () {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      if (App.i.covered(_selected ?? '')) select(null);
    };
    App.i.onOpenChat = (c) {
      App.i.whenFree(() => mounted ? openChat(context, c) : null);
    };
    Notices.launchChat().then((c) {
      if (c != null && c.isNotEmpty) App.i.whenFree(() => mounted ? openChat(context, c) : null);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    if (current == this) current = null;
    super.dispose();
  }

  bool get wide => isWide(context);
  bool _wasWide = false;

  // When the window shrinks, the chat beside the list comes to stand on top of it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final before = _wasWide;
    _wasWide = wide;
    if (!before || wide || _selected == null || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !wide && _selected != null) openChat(context, _selected!);
    });
  }

  Place _tab = Place.chats;
  final _seen = {Place.chats};

  void show(Place k) {
    // Looking at the list, or leaving it, is having seen what was missed.
    if (k == Place.calls || _tab == Place.calls) unawaited(App.i.engine.sawCalls().catchError((_) {}));
    if (k == _tab) return;
    feel();
    setState(() {
      _tab = k;
      _seen.add(k);
    });
  }

  /// The open tab. The others keep their place, and are not built until needed.
  Widget _pages(bool wide) => Stack(fit: StackFit.expand, children: [
    for (final k in Place.values)
      _Beside(
        side: k.index - _tab.index,
        child: !_seen.contains(k)
            ? const SizedBox.shrink()
            : switch (k) {
                Place.chats => ChatList(selected: wide ? _selected : null, wide: wide),
                Place.calls => CallsPage(wide: wide),
                Place.people => PeoplePage(wide: wide, selected: wide ? _selected : null),
              },
      ),
  ]);

  Widget _main() {
    final (tip, icon, go_) = switch (_tab) {
      Place.chats => ('New', LucideIcons.squarePen, () => _new(context)),
      Place.calls => ('New call', LucideIcons.phoneCall, () => go(context, const NewCall())),
      Place.people => ('Add someone', LucideIcons.userPlus, () => go(context, const AddPerson())),
    };
    return Squish(key: ValueKey(_tab), child: FloatingActionButton(heroTag: 'main', tooltip: tip, onPressed: go_, child: Icon(icon, size: i20)));
  }

  /// Whether the details of the open chat stand beside it.
  bool _info = false;

  /// Shows or hides the details beside the chat. False when there is no room.
  bool toggleInfo() {
    if (!isLarge(context)) return false;
    setState(() => _info = !_info);
    return true;
  }

  // From anywhere on the main screen. See [Shortcuts].
  bool _key(KeyEvent e) {
    final k = HardwareKeyboard.instance, ctrl = k.isControlPressed || k.isMetaPressed, here = ModalRoute.of(context)?.isCurrent ?? false;
    if (e is KeyUpEvent) return false;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.keyK when ctrl && e is KeyDownEvent:
        if (here) openCommands(context);
      case LogicalKeyboardKey.slash when ctrl && e is KeyDownEvent:
        if (here) go(context, const Shortcuts());
      case LogicalKeyboardKey.arrowDown when k.isAltPressed && wide:
        if (here) _step(1);
      case LogicalKeyboardKey.arrowUp when k.isAltPressed && wide:
        if (here) _step(-1);
      default:
        return false;
    }
    return true;
  }

  /// To the chat below or above the open one.
  Future<void> _step(int by) async {
    final all = [for (final k in await App.i.engine.chats()) if (!k.archived && k.peer?.state != 'in') k.id];
    if (!mounted || all.isEmpty) return;
    final at = _selected == null ? -1 : all.indexOf(_selected!);
    select(all[at < 0 ? (by > 0 ? 0 : all.length - 1) : (at + by).clamp(0, all.length - 1)]);
  }

  void select(String? id, {String? at}) => setState(() {
    _selected = id;
    _at = at;
    // Going to a certain message starts the chat view afresh.
    if (at != null) _opened++;
  });

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return PopScope(
        canPop: _tab == Place.chats,
        onPopInvokedWithResult: (done, _) => done ? null : show(Place.chats),
        child: Scaffold(
          extendBody: true, body: SafeArea(top: false, bottom: false, child: _pages(false)),
          floatingActionButton: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : steady, switchInCurve: lively, switchOutCurve: const Interval(.5, 1), //
            transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
            child: _main(),
          ),
          bottomNavigationBar: _Tabs(_tab, show),
        ),
      );
    }
    final t = Tone.of(context), x = Theme.of(context).textTheme, room = MediaQuery.sizeOf(context).width;
    final side = _info && _selected != null && isLarge(context);
    return Scaffold(
      body: Row(children: [
        Container(
          width: sideWidth,
          decoration: BoxDecoration(color: t.side, border: Border(right: BorderSide(color: t.line))),
          child: Pane(width: sideWidth, child: Scaffold(backgroundColor: t.side, extendBody: true, body: _pages(true), bottomNavigationBar: _Tabs(_tab, show))),
        ),
        Expanded(
          child: _selected == null
              ? Center(
                  key: const ValueKey('empty'),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Mark(size: 36, color: t.line),
                    const SizedBox(height: s24),
                    Text('No chat open', style: x.titleMedium),
                    const SizedBox(height: s4),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('Choose one on the left, or press', style: x.bodySmall),
                      const SizedBox(width: s8),
                      Keycap(searchKeys),
                    ]),
                  ]),
                )
              : Pane(width: room - sideWidth * (side ? 2 : 1), child: ChatScreen(_selected!, key: ValueKey((_selected, _opened)), at: _at, pane: true)),
        ),
        if (side)
          Container(
            width: sideWidth,
            decoration: BoxDecoration(border: Border(left: BorderSide(color: t.line))),
            child: Pane(width: sideWidth, child: Details(_selected!, key: ValueKey('info$_selected'), onClose: toggleInfo)),
          ),
      ]),
    );
  }
}

/// Shows a chat beside the list on wide screens, or on top of it on phones.
/// [at] is a message to go to.
void openChat(BuildContext c, String id, {String? at}) {
  final h = HomeState.current;
  final nav = Navigator.of(c);
  nav.popUntil((r) => r.isFirst);
  if (h != null && h.wide) return h.select(id, at: at);
  nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(id, at: at)));
}

/// Opens the chat with ourselves.
Future<void> openNotes(BuildContext c) async {
  final id = await App.i.engine.notes();
  if (c.mounted) openChat(c, id);
}

/// Finds a chat or runs an action, all from the keyboard.
/// Inside one chat with [within], it searches only the messages there.
Future<void> openCommands(BuildContext c, {Chat? within}) async {
  final chats = [for (final k in within != null ? [within] : await App.i.engine.chats()) if (k.peer?.state != 'in') k];
  if (!c.mounted) return;
  final dark = Theme.of(c).brightness == Brightness.dark;
  final all = within != null ? [_Command(within.title, () {}, chat: within)] : <_Command>[
    for (final k in chats) _Command(k.title, () => openChat(c, k.id), chat: k),
    _Command('Add someone', () => go(c, const AddPerson()), icon: LucideIcons.userPlus),
    _Command('New group', () => go(c, const NewGroup()), icon: LucideIcons.users),
    if (!chats.any((k) => k.isNotes)) _Command('Notes to self', () => openNotes(c), icon: LucideIcons.bookmark),
    _Command('New call', () => go(c, const NewCall()), icon: LucideIcons.phoneCall),
    _Command('About you', () => go(c, const AboutPage()), icon: LucideIcons.smile),
    _Command('Coming up', () => go(c, const Agenda()), icon: LucideIcons.calendarHeart),
    _Command('Starred messages', () => go(c, const Starred()), icon: LucideIcons.star),
    _Command(dark ? 'Switch to light' : 'Switch to dark', () => Reveal.change(() => App.i.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark)), icon: dark ? LucideIcons.sun : LucideIcons.moon),
    _Command('Settings', () => go(c, const Settings()), icon: LucideIcons.settings),
    if (hasKeyboard && isWide(c)) _Command('Keyboard shortcuts', () => go(c, const Shortcuts()), icon: LucideIcons.keyboard),
    _Command('How Tacitly works', () => go(c, const Help()), icon: LucideIcons.circleQuestionMark),
  ];
  final pick = await showGeneralDialog<_Command>(
    context: c, barrierDismissible: true, barrierLabel: 'Close search', barrierColor: Color(dark ? 0x99000000 : 0x3318191B), transitionDuration: swift, //
    transitionBuilder: (_, a, _, child) => FadeTransition(opacity: a.drive(CurveTween(curve: glide)), child: child),
    pageBuilder: (_, _, _) => _Commands(all, within: within),
  );
  if (c.mounted) pick?.run();
}

/// One of the tabs. It leaves towards the [side] it lies on while the next one
/// comes from its own, and either can turn round halfway.
class _Beside extends StatefulWidget {
  const _Beside({required this.side, required this.child});

  /// Nought is the open one.
  final int side;
  final Widget child;
  @override
  State<_Beside> createState() => _BesideState();
}

class _BesideState extends State<_Beside> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: steady, reverseDuration: const Duration(milliseconds: 160), value: widget.side == 0 ? 1 : 0);
  late final _move = _a.drive(CurveTween(curve: glide));
  late int _side = widget.side;

  @override
  void didUpdateWidget(_Beside old) {
    super.didUpdateWidget(old);
    if (widget.side != 0) _side = widget.side;
    if ((widget.side == 0) == (old.side == 0)) return;
    if (_side == 0) _side = old.side;
    if (MediaQuery.disableAnimationsOf(context)) {
      _a.value = widget.side == 0 ? 1 : 0;
    } else {
      unawaited(widget.side == 0 ? _a.forward() : _a.reverse());
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.side == 0;
    return AnimatedBuilder(
      animation: _a,
      // The others keep their place, and stand still.
      child: TickerMode(enabled: on, child: ExcludeFocus(excluding: !on, child: ExcludeSemantics(excluding: !on, child: IgnorePointer(ignoring: !on, child: widget.child)))),
      builder: (_, child) => Offstage(
        offstage: !on && _a.isDismissed,
        child: Transform.translate(offset: Offset(_side.sign * s24 * (1 - _move.value), 0), child: FadeTransition(opacity: _move, child: child)),
      ),
    );
  }
}

class _Command {
  const _Command(this.label, this.run, {this.icon, this.chat, this.msg});
  final String label;
  final VoidCallback run;
  final IconData? icon;
  final Chat? chat;

  /// A message that matched, in [chat].
  final Msg? msg;
}

class _Commands extends StatefulWidget {
  const _Commands(this.all, {this.within});
  final List<_Command> all;
  final Chat? within;
  @override
  State<_Commands> createState() => _CommandsState();
}

class _CommandsState extends State<_Commands> {
  String _text = '';
  int _at = 0;
  List<_Command> _found = const [];
  Timer? _wait;

  void _type(String v) {
    setState(() {
      _text = v;
      _at = 0;
      if (v.trim().length < 2) _found = const [];
    });
    _wait?.cancel();
    if (v.trim().length < 2) return;
    // A pause in typing, so each letter does not start its own search.
    _wait = Timer(const Duration(milliseconds: 160), () async {
      final hits = await App.i.engine.search(v.trim(), chat: widget.within?.id, limit: widget.within == null ? 20 : 60, without: App.i.shut.value);
      final chats = {for (final k in widget.all) if (k.chat != null) k.chat!.id: k.chat!};
      final who = widget.within == null ? const <String, String>{} : await App.i.engine.namesIn(widget.within!, hits);
      if (!mounted || v != _text) return;
      setState(() => _found = [
        for (final m in hits)
          if (chats[m.chat] case final k?) _Command(widget.within == null ? k.title : (m.sender == App.i.engine.uid ? 'You' : who[m.sender] ?? k.title), () => openChat(context, k.id, at: m.id), chat: k, msg: m),
      ]);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  List<_Command> get _shown {
    if (widget.within != null) return _found;
    final w = _text.trim().toLowerCase();
    if (w.isEmpty) return [...widget.all.where((k) => k.chat != null).take(6), ...widget.all.where((k) => k.chat == null)];
    // Names that start with the text come first.
    final hits = [for (final k in widget.all) if (k.label.toLowerCase().contains(w)) k];
    return [...hits.where((k) => k.label.toLowerCase().startsWith(w)), ...hits.where((k) => !k.label.toLowerCase().startsWith(w))].take(6).followedBy(_found).toList();
  }

  /// Inside one chat, who wrote it says more than where it is.
  Widget _face(_Command k) => widget.within != null && k.msg != null && !k.chat!.isNotes
      ? Avatar(k.msg!.sender == App.i.engine.uid ? App.i.engine.name : k.label, id: k.msg!.sender, size: 28)
      : Avatar(k.chat!.title, id: k.chat!.id, size: 28, group: k.chat!.isGroup);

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
          margin: EdgeInsets.fromLTRB(s12, isWide(context) ? h * .16 : s12, s12, s12),
          constraints: const BoxConstraints(maxWidth: 560),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r16), border: Border.all(color: t.line), boxShadow: t.shadow),
          child: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Focus(
                onKeyEvent: _key,
                child: TextField(
                  autofocus: true,
                  style: x.bodyLarge,
                  onChanged: _type,
                  onSubmitted: (_) => shown.isEmpty ? null : Navigator.pop(context, shown[_at]),
                  decoration: InputDecoration(
                    hintText: widget.within == null ? 'Search chats and messages' : 'Search in ${widget.within!.title}', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, //
                    contentPadding: const EdgeInsets.symmetric(horizontal: s16, vertical: s16),
                  ),
                ),
              ),
              const Divider(),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(s8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (shown.isEmpty) Padding(padding: const EdgeInsets.all(s16), child: Text(_text.trim().length < 2 ? 'Type at least two letters.' : 'Nothing matches “${_text.trim()}”.', style: x.bodyMedium!.copyWith(color: t.quiet))),
                    for (final (i, k) in shown.indexed) ...[
                      if (i > 0 && k.msg == null && k.chat == null && shown[i - 1].chat != null) const Padding(padding: EdgeInsets.symmetric(vertical: s8), child: Divider()),
                      if (k.msg != null && (i == 0 || shown[i - 1].msg == null)) Padding(padding: const EdgeInsets.fromLTRB(s12, s12, s12, s8), child: Text('Messages', style: x.labelSmall!.copyWith(fontWeight: FontWeight.w500))),
                      MouseRegion(
                        onEnter: (_) => setState(() => _at = i),
                        child: InkWell(
                          onTap: () => Navigator.pop(context, k),
                          borderRadius: BorderRadius.circular(r12),
                          child: Container(
                            height: k.msg == null ? 46 : 56, padding: const EdgeInsets.symmetric(horizontal: s12), //
                            decoration: BoxDecoration(color: i == _at ? t.fill : null, borderRadius: BorderRadius.circular(r12)),
                            child: Row(children: [
                              SizedBox(width: 28, child: Center(child: k.chat != null ? _face(k) : Icon(k.icon, size: i20, color: t.quiet))),
                              const SizedBox(width: s12),
                              Expanded(
                                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(k.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium!.copyWith(fontWeight: FontWeight.w500)),
                                  if (k.msg != null) _Match(plainOf(k.msg!.text), _text.trim()),
                                ]),
                              ),
                              if (k.msg != null) Padding(padding: const EdgeInsets.only(left: s8), child: Text(shortTime(k.msg!.ts), style: x.labelSmall)),
                              if (i == _at && k.msg == null) Icon(LucideIcons.cornerDownLeft, size: i16, color: t.quiet),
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

/// The part of a message around the words that were searched for.
class _Match extends StatelessWidget {
  const _Match(this.text, this.words);
  final String text, words;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final flat = text.replaceAll('\n', ' '), at = flat.toLowerCase().indexOf(words.toLowerCase());
    if (at < 0 || at + words.length > flat.length) return Text(flat, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall);
    final from = at < 24 ? 0 : flat.indexOf(' ', at - 20).clamp(0, at);
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '${from > 0 ? '…' : ''}${flat.substring(from, at)}'),
        TextSpan(text: flat.substring(at, at + words.length), style: TextStyle(color: t.ink, fontWeight: FontWeight.w600)),
        TextSpan(text: flat.substring(at + words.length)),
      ]),
      maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall, //
    );
  }
}

Future<void> _new(BuildContext c) async {
  final v = await pickOne(c, const [
    Pick(LucideIcons.messageCircle, 'Message someone', 3), Pick(LucideIcons.userPlus, 'Add someone', 0), Pick(LucideIcons.users, 'New group', 1), Pick(LucideIcons.bookmark, 'Notes to self', 2), //
  ]);
  if (v == null || !c.mounted) return;
  if (v == 3) return HomeState.current?.show(Place.people);
  await (v == 2 ? openNotes(c) : go(c, v == 0 ? const AddPerson() : const NewGroup()));
}

/// One of the main tabs. Its name and tools float over a list that scrolls
/// behind them, and behind the tabs below.
class TabFrame extends StatelessWidget {
  const TabFrame(this.title, {super.key, required this.wide, this.tools = const [], this.above = const [], this.list, this.empty});
  final String title;
  final bool wide;
  final List<Widget> tools;

  /// What scrolls away before the list.
  final List<Widget> above;
  final Widget? list;

  /// Shown in the middle, when there is no list.
  final Widget? empty;
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), p = MediaQuery.paddingOf(context), bar = p.top + s8 + reach + s8, side = margin(context);
    return BackdropGroup(
      child: Stack(children: [
        CustomScrollView(slivers: [
          SliverPadding(padding: EdgeInsets.only(top: bar), sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: above))),
          if (list != null) SliverPadding(padding: EdgeInsets.symmetric(horizontal: side - s8), sliver: list),
          if (empty != null) SliverFillRemaining(hasScrollBody: false, child: Center(child: Padding(padding: EdgeInsets.fromLTRB(s24, 0, s24, p.bottom + s24), child: empty))),
          // The round button would otherwise cover the last row.
          if (list != null) SliverPadding(padding: EdgeInsets.only(bottom: p.bottom + (wide ? s16 : s64 + s16))),
        ]),
        // Firm behind the title, which has no glass of its own.
        EdgeFade(height: bar + 8, firm: bar - 14, color: wide ? t.side : null),
        EdgeFade(height: p.bottom + 14, bottom: true, color: wide ? t.side : null),
        Positioned(
          top: p.top + s8, left: side, right: side, height: reach, //
          child: Kept(on: [title, wide, tools.length], builder: (context) => Row(children: [
            Expanded(child: _Thrice(title == 'Chats' ? () => askErase(context) : null, child: Semantics(header: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2), style: x.headlineSmall)))),
            if (tools.isNotEmpty) ...[toolGroup(context, tools), const SizedBox(width: s8)],
            Tooltip(
              message: 'Settings',
              child: Squish(
                child: Glass(
                  child: InkWell(
                    onTap: () => go(context, const Settings()),
                    child: Padding(padding: const EdgeInsets.all(s4), child: Live(query: () async => App.i.engine.name, empty: const SizedBox.square(dimension: reach - s8), builder: (_, n) => Avatar(n, id: App.i.engine.uid, size: reach - s8))),
                  ),
                ),
              ),
            ),
          ])),
        ),
      ]),
    );
  }
}

/// Listens for three quick taps, a way to something that has no button here.
class _Thrice extends StatefulWidget {
  const _Thrice(this.then, {required this.child});
  final VoidCallback? then;
  final Widget child;
  @override
  State<_Thrice> createState() => _ThriceState();
}

class _ThriceState extends State<_Thrice> {
  final _at = <DateTime>[];
  void _tap() {
    final now = DateTime.now();
    _at.removeWhere((t) => now.difference(t).inMilliseconds > 900);
    _at.add(now);
    if (_at.length < 3) return;
    _at.clear();
    widget.then!();
  }

  @override
  Widget build(BuildContext context) => widget.then == null
      ? widget.child
      : GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: _tap, child: widget.child);
}

/// The main parts of the app, always within reach.
enum Place {
  chats('Chats', LucideIcons.messageCircle),
  calls('Calls', LucideIcons.phone),
  people('People', LucideIcons.users);

  const Place(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Tabs extends StatelessWidget {
  const _Tabs(this.now, this.onPick);
  final Place now;
  final void Function(Place) onPick;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, still = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      top: false, minimum: const EdgeInsets.only(bottom: s8), //
      child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: Padding(
        padding: EdgeInsets.symmetric(horizontal: margin(context)),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Glass(
              child: Padding(
                padding: const EdgeInsets.all(s4),
                child: Stack(children: [
                  // Slides to the open tab.
                  Positioned.fill(
                    child: AnimatedAlign(
                      alignment: Alignment(now.index - 1.0, 0), duration: still ? Duration.zero : steady, curve: glide, //
                      child: FractionallySizedBox(
                        widthFactor: 1 / 3, heightFactor: 1,
                        child: DecoratedBox(decoration: BoxDecoration(color: t.signal.withValues(alpha: .13), borderRadius: BorderRadius.circular(full))),
                      ),
                    ),
                  ),
                  Live(
                    first: const (0, 0),
                    query: () async => ((await App.i.engine.chats()).where((k) => k.waiting && !k.muted && !k.archived && k.peer?.state != 'in').length, await App.i.engine.missedCalls()),
                    builder: (c, d) => Row(children: [
                      for (final k in Place.values) Expanded(child: Squish(to: .93, child: _tab(c, k, switch (k) { Place.chats => d.$1, Place.calls => now == k ? 0 : d.$2, _ => 0 }, t, x))),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      )),
    );
  }

  Widget _tab(BuildContext c, Place k, int n, Tone t, TextTheme x) {
    final on = k == now, color = on ? t.ink : t.quiet;
    final what = n == 0 ? '' : (k == Place.calls ? ', $n missed' : ', $n unread');
    return Semantics(
      container: true, button: true, selected: on, label: '${k.label}$what', excludeSemantics: true, onTap: () => onPick(k), //
      child: InkWell(
        // The marker says enough, and a square behind it looks out of place.
        hoverColor: Colors.transparent, highlightColor: Colors.transparent,
        onTap: () => onPick(k),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: s4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Stack(clipBehavior: Clip.none, children: [
              SizedBox(width: s32, height: s24, child: Spring(on: on, from: .55, child: Icon(k.icon, size: i20, color: on ? t.signal : color))),
              if (n > 0)
                Positioned(
                  right: -s8, top: -s8, //
                  child: Container(
                    height: 20, constraints: const BoxConstraints(minWidth: 20), padding: const EdgeInsets.symmetric(horizontal: s4), //
                    decoration: BoxDecoration(color: k == Place.calls ? t.stop : t.mine, borderRadius: BorderRadius.circular(full), border: Border.all(color: t.raised, width: 2)),
                    child: Center(widthFactor: 1, child: Text(n > 99 ? '99+' : '$n', textScaler: TextScaler.noScaling, style: x.labelSmall!.copyWith(height: 1, color: k == Place.calls ? Colors.white : t.onMine, fontWeight: FontWeight.w600))),
                  ),
                ),
            ]),
            const SizedBox(height: s2),
            Text(k.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: color, fontWeight: on ? FontWeight.w600 : FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}

enum _Show { all, unread, groups }

class ChatList extends StatefulWidget {
  const ChatList({super.key, this.selected, this.wide = false});
  final String? selected;
  final bool wide;
  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  String? get selected => widget.selected;
  bool get wide => widget.wide;
  _Show _show = _Show.all;

  /// The name of the folder being shown, if one is.
  String? _folder;

  Widget _keep(Chat k, String? draft) {
    final on = k.id == selected, wide = this.wide;
    return Kept(key: ValueKey(k.id), on: [k, on, wide, draft, App.i.shut.value.contains(k.id)], builder: (_) => _Row(k, selected: on, wide: wide));
  }

  /// Only worth its space once there is something to sort out.
  Widget _filters(BuildContext c, List<Chat> all, List<Folder> own) {
    final n = all.where((k) => k.waiting).length;
    Future<void> change(String? name) async {
      final now = await go<String>(c, FolderPage(name: name));
      if (now != null && mounted) setState(() => _folder = now.isEmpty ? null : now);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: s4),
      child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: s8), child: Row(spacing: s8, children: [
        for (final (s, label) in [(_Show.all, 'All'), (_Show.unread, n == 0 ? 'Unread' : 'Unread $n'), (_Show.groups, 'Groups')]) Pill(label, on: _folder == null && s == _show, onTap: () => setState(() {
          _show = s;
          _folder = null;
        })),
        for (final f in own)
          GestureDetector(
            onLongPress: () => change(f.name), onSecondaryTap: () => change(f.name), //
            child: Pill(switch (all.where((k) => k.waiting && f.chats.contains(k.id)).length) { 0 => f.name, final w => '${f.name} $w' }, on: _folder == f.name, onTap: () => _folder == f.name ? change(f.name) : setState(() => _folder = f.name)),
          ),
        Tool('New folder', LucideIcons.folderPlus, () => change(null)),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    TabFrame frame({Widget? list, Widget? empty}) => TabFrame(
      'Chats', wide: wide, tools: [if (wide) Tool('New', LucideIcons.squarePen, () => _new(context), color: t.ink)], list: list, empty: empty, //
      above: [
        Kept(on: [wide], builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(margin(context), 0, margin(context), s8),
          child: Semantics(
            button: true, label: 'Search', excludeSemantics: true, onTap: () => openCommands(context), //
            child: Material(
              color: wide ? t.raised : t.fill,
              shape: StadiumBorder(side: wide ? BorderSide(color: t.line) : BorderSide.none),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => openCommands(context),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: control(context)),
                  child: Row(children: [
                    const SizedBox(width: s16),
                    Icon(LucideIcons.search, size: i20, color: t.quiet),
                    const SizedBox(width: s8),
                    Expanded(child: Text('Search', style: x.bodyLarge!.copyWith(color: t.quiet))),
                    if (wide) Keycap(searchKeys),
                    const SizedBox(width: s12),
                  ]),
                ),
              ),
            ),
          ),
        )),
        const _StatusLine(),
        const _SavePhrase(),
        const _AllowNotices(),
        const NextUp(),
      ],
    );
    return Live(
      query: () async {
        final all = await App.i.engine.chats();
        return (all, await App.i.engine.peers('in'), await folders(), {for (final k in all) k.id: App.i.engine.draft(k.id)});
      },
      parts: (d) => [d.$1, d.$2, [for (final f in d.$3) [f.name, f.chats]], d.$4],
      empty: frame(),
      builder: (c, d) {
        final (all, requests, own, drafts) = d;
        final chats = [for (final k in all) if (k.peer?.state != 'in') k];
        if (chats.isEmpty && requests.isEmpty) return frame(empty: const _Empty());
        final here = [for (final k in chats) if (!k.archived) k];
        // Counts archived ones too, so archiving never makes the filters vanish.
        final sort = chats.length > 3 || own.isNotEmpty, folder = own.where((f) => f.name == _folder).firstOrNull;
        final by = sort && folder == null ? _show : _Show.all;
        // The open chat stays in place while it is being read.
        final shown = folder != null ? [for (final k in chats) if (folder.chats.contains(k.id)) k] : switch (by) {
          _Show.all => here,
          _Show.unread => [for (final k in here) if (k.waiting || k.id == selected) k],
          _Show.groups => [for (final k in here) if (k.isGroup) k],
        };
        final away = [for (final k in chats) if (k.archived) k];
        // Built as they scroll into view, however many there are.
        return frame(list: SliverList.builder(
          itemCount: 2 + requests.length + shown.length,
          itemBuilder: (c, i) {
            if (i == 0) return sort ? _filters(c, here, own) : const SizedBox.shrink();
            i--;
            if (i < requests.length) return _Request(requests[i]);
            i -= requests.length;
            if (i < shown.length) return _keep(shown[i], drafts[shown[i].id]);
            if (shown.isEmpty && (by != _Show.all || folder != null)) {
              return Padding(
                padding: const EdgeInsets.all(s24),
                child: Column(children: [
                  if (by == _Show.unread) const Padding(padding: EdgeInsets.fromLTRB(0, s24, 0, s16), child: Pals(size: 72, emoji: '🎉')),
                  Text(by == _Show.unread ? 'You are all caught up' : 'Nothing here', textAlign: TextAlign.center, style: x.bodySmall),
                ]),
              );
            }
            return away.isEmpty || by != _Show.all || folder != null ? const SizedBox.shrink() : _Away(away, wide: wide);
          },
        ));
      },
    );
  }
}

/// Says so when something needs attention. Short drops in the connection are
/// normal and pass by themselves, so those are not mentioned.
class _StatusLine extends StatefulWidget {
  const _StatusLine();
  @override
  State<_StatusLine> createState() => _StatusLineState();
}

class _StatusLineState extends State<_StatusLine> {
  late final StreamSubscription _sub;
  Timer? _wait;
  bool _long = false;

  void _check() {
    if (App.i.engine.online) {
      _wait?.cancel();
      _wait = null;
      if (_long && mounted) setState(() => _long = false);
    } else {
      _wait ??= Timer(const Duration(seconds: 4), () => mounted ? setState(() => _long = true) : null);
    }
  }

  @override
  void initState() {
    super.initState();
    _sub = App.i.engine.changes.listen((_) => _check());
    _check();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _sub.cancel();
    super.dispose();
  }

  Future<void> _code(BuildContext c) async {
    final v = await askText(c, title: 'Enter your join code', note: 'The person who invited you to Tacitly has it. You only need it once.', action: 'Continue', max: 100);
    if (v == null || v.isEmpty) return;
    await App.i.engine.db.set('code', v);
    App.i.engine.reconnect();
  }

  @override
  Widget build(BuildContext context) => Live(
    query: () async => (App.i.engine.online, App.i.engine.problem),
    builder: (c, d) => ValueListenableBuilder(
      valueListenable: App.i.meshState,
      builder: (c, mesh, _) {
        final (online, problem) = d;
        final near = mesh.near == 1 ? '1 phone nearby' : '${mesh.near} phones nearby';
        final code = problem == 'join_code';
        final text = code
            ? 'Almost done. Enter the join code you were given to start chatting.'
            : problem == 'rate' || problem == 'internal' || problem == 'full' || problem == 'timeout'
            ? 'The server is busy. Trying again shortly.'
            : problem == 'storage'
            ? 'This device is out of space. Free some up to receive messages.'
            : problem == 'removed'
            ? 'The person who runs this server removed this account.'
            : problem != null
            ? 'The server did not accept this account ($problem).'
            : online
            ? (mesh.on && mesh.near > 0 ? near : null)
            : !_long
            ? null
            : (mesh.on ? 'No internet, $near' : 'No internet. Your messages will send when you are back online.');
        if (text == null) return const SizedBox.shrink();
        final offline = !online && problem == null && App.i.meshSupported;
        return Padding(
          padding: EdgeInsets.fromLTRB(margin(c), 0, margin(c), s8),
          child: Semantics(
            liveRegion: true,
            child: Notice(code ? LucideIcons.keyRound : (online && problem == null ? LucideIcons.bluetooth : LucideIcons.cloudOff), text, children: [
              if (code) Padding(padding: const EdgeInsets.only(top: s8), child: FilledButton(onPressed: () => _code(c), child: const Text('Enter join code'))),
              if (offline) Padding(padding: const EdgeInsets.only(top: s8), child: OutlinedButton(onPressed: () => go(c, const Nearby()), child: Text(mesh.on ? 'What works nearby' : 'Chat with people nearby'))),
            ]),
          ),
        );
      },
    ),
  );
}

/// Offers to show what arrives while another page or program is in front. The
/// recovery phrase goes first, so that there is never more than one question.
class _AllowNotices extends StatelessWidget {
  const _AllowNotices();
  @override
  Widget build(BuildContext context) => Live(
    query: () async {
      final e = App.i.engine;
      return kIsWeb && canNotify && await e.db.get('notify') == null && await e.db.one('SELECT 1 AS x FROM chats LIMIT 1') != null && !await _SavePhrase.due();
    },
    builder: (c, ask) => !ask
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.fromLTRB(margin(c), 0, margin(c), s8),
            child: Notice(LucideIcons.bellRing, 'Hear about new messages and calls while you do something else?', children: [
              Padding(
                padding: const EdgeInsets.only(top: s8),
                child: Row(children: [
                  FilledButton(
                    onPressed: () async {
                      final on = await App.i.setNotices(true);
                      if (!on && c.mounted) toast(c, 'Your browser does not allow it for this page. You can change that beside the address');
                    },
                    child: const Text('Turn on'),
                  ),
                  const SizedBox(width: s8),
                  TextButton(onPressed: () => App.i.setNotices(false), child: const Text('No thanks')),
                ]),
              ),
            ]),
          ),
  );
}

class _SavePhrase extends StatelessWidget {
  const _SavePhrase();

  /// Once there is something to lose, and again a week after "Later".
  static Future<bool> due() async {
    final e = App.i.engine;
    if (!e.isPrimary || await e.db.get('phrase_saved') != null) return false;
    final later = int.tryParse(await e.db.get('phrase_later') ?? '') ?? 0;
    return DateTime.now().millisecondsSinceEpoch > later && await e.db.one('SELECT 1 AS x FROM chats LIMIT 1') != null;
  }

  @override
  Widget build(BuildContext context) => Live(
    query: due,
    builder: (c, ask) => !ask
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.fromLTRB(margin(c), 0, margin(c), s8),
            child: Notice(LucideIcons.lifeBuoy, 'Write down your recovery phrase. Without it, a lost device means a lost account.', children: [
              Padding(
                padding: const EdgeInsets.only(top: s8),
                child: Wrap(spacing: s8, runSpacing: s8, children: [
                  FilledButton(onPressed: () => showPhrase(c), child: const Text('Show it')),
                  TextButton(
                    onPressed: () async {
                      await App.i.engine.db.set('phrase_later', '${DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch}');
                      App.i.engine.refresh();
                    },
                    child: const Text('Later'),
                  ),
                ]),
              ),
            ]),
          ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
          const Pals(),
          const SizedBox(height: s24),
          Text('Add your first contact', textAlign: TextAlign.center, style: x.titleLarge),
          const SizedBox(height: s4),
          Text('Send them your link, or let them scan your code if you are together.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
          const SizedBox(height: s24),
          FilledButton(onPressed: () => go(context, const AddPerson()), child: const Text('Add someone')),
          const SizedBox(height: s4),
          TextButton(style: TextButton.styleFrom(foregroundColor: t.quiet), onPressed: () => go(context, const Help()), child: const Text('How Tacitly works')),
        ]);
  }
}

/// The way to archived chats, below all others.
class _Away extends StatelessWidget {
  const _Away(this.all, {required this.wide});
  final List<Chat> all;
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, n = all.fold(0, (a, k) => a + k.unread);
    return InkWell(
      borderRadius: BorderRadius.circular(r8),
      onTap: () => go(context, const Archived()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: s8, vertical: s12),
        child: Row(children: [
          SizedBox(width: wide ? 36 : s48, child: Icon(LucideIcons.archive, size: i16, color: t.quiet)),
          const SizedBox(width: s12),
          Expanded(child: Text('Archived', style: x.bodyMedium!.copyWith(color: t.quiet))),
          Text(n > 0 ? '$n unread' : '${all.length}', style: x.labelSmall),
        ]),
      ),
    );
  }
}

class Archived extends StatelessWidget {
  const Archived({super.key});
  @override
  Widget build(BuildContext context) => Panel(title: 'Archived', children: [
    Live(
      query: App.i.engine.chats,
      builder: (c, all) {
        final away = [for (final k in all) if (k.archived) k];
        final note = Padding(padding: const EdgeInsets.fromLTRB(s8, 0, s8, s16), child: Text(away.isEmpty ? 'Nothing here. Hold a chat, or right-click it, to put it away.' : 'A new message brings a chat back to your list, unless it is muted.', style: Theme.of(c).textTheme.bodySmall));
        return Padding(padding: EdgeInsets.symmetric(horizontal: margin(c) - s8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [note, for (final k in away) Semantics(container: true, child: _Row(k, selected: false, wide: false))]));
      },
    ),
  ]);
}

class _Request extends StatelessWidget {
  const _Request(this.p);
  final Peer p;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(s8, 0, s8, s8),
      padding: const EdgeInsets.all(s16),
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Avatar(p.label, id: p.uid, size: 32),
          const SizedBox(width: s12),
          Expanded(child: Text('${p.label} wants to chat', style: x.labelLarge)),
        ]),
        Namesake(p, padding: const EdgeInsets.only(top: s12)),
        const SizedBox(height: s12),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => attempt(context, () => App.i.engine.block(p.uid)), child: const Text('Block'))),
          const SizedBox(width: s8),
          Expanded(child: FilledButton(onPressed: () => attempt(context, () => App.i.engine.accept(p.uid)), child: const Text('Accept'))),
        ]),
      ]),
    );
  }
}

/// Asks for how long, or ends the quiet.
Future<void> toggleMute(BuildContext context, Chat c) async {
  final e = App.i.engine;
  if (c.muted) {
    await attempt(context, () => e.setMuted(c.id, false));
    return;
  }
  final v = await pickOne(context, const [
    Pick(LucideIcons.clock, 'For 1 hour', Duration(hours: 1)), Pick(LucideIcons.moon, 'For 8 hours', Duration(hours: 8)), //
    Pick(LucideIcons.calendar, 'For a week', Duration(days: 7)), Pick(LucideIcons.bellOff, 'Until I turn it back on', Duration.zero),
  ]);
  if (v != null && context.mounted) await attempt(context, () => e.setMuted(c.id, true, time: v == Duration.zero ? null : v));
}

/// Puts a chat away, or brings it back, with a way to change one's mind.
Future<void> _archive(BuildContext context, Chat c) async {
  final e = App.i.engine;
  // The row is gone by then, so its own context cannot be used.
  final page = Navigator.of(context, rootNavigator: true).context;
  if (!await attempt(page, () => e.setArchived(c.id, !c.archived)) || !page.mounted) return;
  toast(page, c.archived ? 'Moved back to your chats' : 'Archived', undo: () => attempt(page, () => e.setArchived(c.id, c.archived)));
}

/// On phones: to the right marks a chat as read or pins it, to the left
/// archives it.
class _Swipe extends StatelessWidget {
  const _Swipe(this.c, {required this.on, required this.child});
  final Chat c;
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!on) return child;
    final t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine, read = c.waiting;
    Widget under(IconData i, String s, {required bool left}) => Container(
      margin: const EdgeInsets.only(bottom: s2), padding: const EdgeInsets.symmetric(horizontal: s16), alignment: left ? Alignment.centerLeft : Alignment.centerRight, //
      decoration: BoxDecoration(color: Color.alphaBlend(t.ink.withValues(alpha: .1), t.paper), borderRadius: BorderRadius.circular(r8)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: i20, color: t.ink), const SizedBox(height: s4), Text(s, style: x.labelSmall!.copyWith(color: t.ink))]),
    );
    return Pull(
      key: ValueKey('w${c.id}'), reach: s64, //
      onRight: c.archived ? null : () => attempt(context, () => read ? e.markRead(c.id) : e.setPinned(c.id, !c.pinned)),
      onLeft: () => _archive(context, c),
      under: (_, right, _) => right
          ? (read ? under(LucideIcons.checkCheck, 'Read', left: true) : under(c.pinned ? LucideIcons.pinOff : LucideIcons.pin, c.pinned ? 'Unpin' : 'Pin', left: true))
          : under(c.archived ? LucideIcons.archiveRestore : LucideIcons.archive, c.archived ? 'Move back' : 'Archive', left: false),
      // Solid, or what lies under it would show through.
      child: ColoredBox(color: t.paper, child: child),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.c, {required this.selected, required this.wide});
  final Chat c;
  final bool selected, wide;

  Future<void> _menu(BuildContext context) async {
    final v = await pickOne(context, [
      c.waiting ? const Pick(LucideIcons.checkCheck, 'Mark as read', 3) : const Pick(LucideIcons.messageCircleDashed, 'Mark as unread', 6),
      if (!c.archived) Pick(c.pinned ? LucideIcons.pinOff : LucideIcons.pin, c.pinned ? 'Unpin' : 'Pin to top', 4),
      if (!c.isNotes) Pick(c.muted ? LucideIcons.bell : LucideIcons.bellOff, c.muted ? 'Unmute' : 'Mute', 0),
      Pick(c.archived ? LucideIcons.archiveRestore : LucideIcons.archive, c.archived ? 'Move back to chats' : 'Archive', 5),
      if (!c.isGroup && !c.isNotes) const Pick(LucideIcons.tag, 'Set a nickname', 1),
      Pick(LucideIcons.info, c.isGroup ? 'Group details' : c.isNotes ? 'Details' : 'Contact details', 2),
    ]);
    if (v == null || !context.mounted) return;
    switch (v) {
      case 0:
        await toggleMute(context, c);
      case 1:
        await editNick(context, c.peer!);
      case 2:
        await go(context, Details(c.id));
      case 3:
        await App.i.engine.markRead(c.id);
      case 6:
        // Or being open would count as reading it again.
        if (selected) HomeState.current?.select(null);
        await App.i.engine.markUnread(c.id);
      case 4:
        await App.i.engine.setPinned(c.id, !c.pinned);
      case 5:
        await _archive(context, c);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    // The open chat is being read already.
    final p = c.preview, unread = c.waiting && !selected;
    final mine = p != null && p.sender == App.i.engine.uid && p.kind != 'info' && p.kind != 'call';
    final shut = App.i.shut.value.contains(c.id);
    final draft = selected || shut ? '' : App.i.engine.draft(c.id).trim();
    final line = shut
        ? 'Locked chat'
        : draft.isNotEmpty
        ? draft
        : p == null
        ? (c.isNotes ? 'Write something down' : c.peer?.state == 'out' ? 'Waiting for them to accept' : 'Say hello')
        : '${c.by.isEmpty || p.kind == 'info' ? '' : '${c.by}: '}${p.summary}';
    final icon = shut
        ? LucideIcons.lockKeyhole
        : draft.isNotEmpty || p == null
        ? null
        : p.kind == 'call'
        ? (p.body['missed'] == 1 ? LucideIcons.phoneMissed : (p.body['video'] == 1 ? LucideIcons.video : LucideIcons.phone))
        : p.isVoice
        ? LucideIcons.mic
        : p.isImage
        ? LucideIcons.image
        : p.kind == 'file'
        ? LucideIcons.paperclip
        : null;
    return Listener(onPointerDown: (_) => readEarly(c.id), child: _Swipe(c, on: !isDense(context), child: Padding(
      padding: const EdgeInsets.only(bottom: s2),
      child: Material(
        color: selected ? t.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(r12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openChat(context, c.id),
          onLongPress: () => _menu(context),
          onSecondaryTap: () => _menu(context),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: s8, vertical: wide ? s8 : s12),
            child: Row(children: [
              Avatar(c.title, id: c.id, size: wide ? 36 : s48, group: c.isGroup),
              const SizedBox(width: s12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Row(children: [
                        Flexible(child: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(fontWeight: unread ? FontWeight.w600 : FontWeight.w500))),
                        if (moodOf(c.peer?.about ?? '') case final m when m.isNotEmpty) Padding(padding: const EdgeInsets.only(left: s8), child: Semantics(label: c.peer!.about, excludeSemantics: true, child: Text(m, style: x.labelMedium))),
                      ]),
                    ),
                    if (c.muted) Padding(padding: const EdgeInsets.only(left: s8), child: Icon(LucideIcons.bellOff, size: i12, color: t.quiet, semanticLabel: 'Muted')),
                    if (c.pinned) Padding(padding: const EdgeInsets.only(left: s8), child: Icon(LucideIcons.pin, size: i12, color: t.quiet, semanticLabel: 'Pinned')),
                    const SizedBox(width: s8),
                    Text(p == null ? '' : shortTime(p.ts), style: x.labelSmall),
                  ]),
                  const SizedBox(height: s2),
                  Row(children: [
                    Expanded(
                      child: Typing(c.id, builder: (_, who) {
                        final style = (wide ? x.bodySmall! : x.bodyMedium!).copyWith(color: unread ? t.ink : t.quiet);
                        if (who.isNotEmpty) return Text('typing…', style: style.copyWith(color: t.signal));
                        return Row(children: [
                          if (draft.isNotEmpty) Text('Draft: ', style: style.copyWith(color: t.signal)),
                          if (mine && !shut && draft.isEmpty && !c.isNotes) Padding(padding: const EdgeInsets.only(right: s4), child: Tick(p.status)),
                          if (icon != null && draft.isEmpty) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(icon, size: i12, color: t.quiet)),
                          Expanded(child: Text(line.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
                        ]);
                      }),
                    ),
                    if (unread && c.named)
                      Padding(padding: const EdgeInsets.only(left: s8), child: Icon(LucideIcons.atSign, size: i16, color: t.signal, semanticLabel: 'You were mentioned')),
                    if (unread && c.unread == 0)
                      Semantics(label: 'Marked as unread', child: Container(width: s12, height: s12, margin: const EdgeInsets.only(left: s8, right: s4), decoration: BoxDecoration(color: c.muted ? t.quiet : t.mine, shape: BoxShape.circle)))
                    else if (unread)
                      Semantics(
                        label: '${c.unread} unread',
                        excludeSemantics: true,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 20, minHeight: 20), margin: const EdgeInsets.only(left: s8), padding: const EdgeInsets.symmetric(horizontal: s4, vertical: s2), //
                          decoration: BoxDecoration(color: c.muted ? t.fill : t.mine, borderRadius: BorderRadius.circular(full)),
                          child: Center(widthFactor: 1, heightFactor: 1, child: Text('${c.unread}', style: x.labelSmall!.copyWith( color: c.muted ? t.quiet : t.onMine, fontWeight: FontWeight.w600))),
                        ),
                      ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    )));
  }
}
