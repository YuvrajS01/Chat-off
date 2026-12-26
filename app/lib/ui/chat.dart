import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../app.dart';
import '../core/calls.dart';
import '../core/emoji.dart';
import '../core/models.dart';
import '../core/photo.dart';
import '../platform/platform.dart';
import 'details.dart';
import 'emoji.dart';
import 'home.dart';
import 'message.dart';
import 'photo.dart';
import 'theme.dart';
import 'typing.dart';
import 'widgets.dart';
import 'words.dart';

export 'home.dart' show openChat;

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.id, {super.key, this.at, this.pane = false});
  final String id;

  /// A message to go to when the chat opens.
  final String? at;
  final bool pane;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  int _limit = 60;
  Msg? _reply, _editing;
  late final StreamSubscription _sub;
  static _ChatScreenState? _current;

  /// Where the unread part began when the chat was opened.
  String? _firstNew;
  bool _ready = false;

  /// When the reader scrolled away from the newest message, if they did.
  int? _away;
  final _targetKey = GlobalKey();
  String? _target, _lit;

  /// Loads and scrolls to a message however far back it is.
  Future<void> _jump(String id) async {
    final m = await App.i.engine.message(id);
    if (m == null || m.chat != widget.id) return mounted ? toast(context, 'That message is no longer here.') : null;
    final n = await App.i.engine.newerThan(m);
    if (!mounted) return;
    setState(() {
      if (_limit < n + 40) _limit = n + 40;
      _target = id;
    });
    var last = -1.0;
    for (var i = 0; i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!mounted) return;
      final at = _targetKey.currentContext;
      if (at != null && at.mounted) {
        await Scrollable.ensureVisible(at, alignment: .5, duration: Duration(milliseconds: i < 2 && !MediaQuery.disableAnimationsOf(context) ? 220 : 0), curve: Curves.easeOutCubic);
        break;
      }
      // Rows have different heights, so step through until it is built.
      if (!_scroll.hasClients || i < 3) continue;
      final p = _scroll.position, to = (p.pixels + p.viewportDimension * .9).clamp(0.0, p.maxScrollExtent);
      if (to == last && i > 40) break;
      last = to;
      _scroll.jumpTo(to);
    }
    if (!mounted) return;
    setState(() => _lit = id);
    Timer(const Duration(milliseconds: 1300), () => mounted ? setState(() => _lit = null) : null);
  }

  @override
  void initState() {
    super.initState();
    _current = this;
    WidgetsBinding.instance.addObserver(this);
    App.i.openChat = widget.id;
    Notices.clear(widget.id);
    _sub = App.i.engine.changes.listen((_) => _read());
    // Noted before reading marks it all as read.
    App.i.engine.firstUnread(widget.id).then((v) {
      _firstNew = v;
      _ready = true;
      _read();
    });
    if (widget.at != null) WidgetsBinding.instance.addPostFrameCallback((_) => _jump(widget.at!));
    _scroll.addListener(() {
      final up = _scroll.offset > 320;
      if (up != (_away != null)) setState(() => _away = up ? DateTime.now().millisecondsSinceEpoch : null);
      if (_scroll.position.extentAfter < 600 && _scroll.position.maxScrollExtent > 0) {
        final n = _limit;
        App.i.engine.messages(widget.id, limit: n + 1).then((m) {
          if (m.length > n && mounted && _limit == n) setState(() => _limit = n + 60);
        });
      }
    });
  }

  void _read() {
    if (!_ready || !mounted) return;
    final s = WidgetsBinding.instance.lifecycleState;
    if (s == null || s == AppLifecycleState.resumed) unawaited(App.i.engine.markRead(widget.id).catchError((_) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // The next chat may already have taken over.
    if (_current == this) {
      _current = null;
      App.i.openChat = null;
    }
    _sub.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _call(bool video) {
    if (!App.i.engine.online) return toast(context, 'Calls need a connection.');
    App.i.calls.start(widget.id, withVideo: video);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = isWide(context);
    return Live(
      id: _limit,
      empty: const Scaffold(),
      query: () async {
        final e = App.i.engine, k = await e.chat(widget.id), p = k?.peer;
        final msgs = await e.messages(widget.id, limit: _limit);
        // Read together here, so that messages need no queries of their own.
        final names = k == null ? const <String, String>{} : await e.namesIn(k, msgs);
        return (k, msgs, p == null ? null : await e.namesake(p.uid, p.label), names, await e.quotes(msgs));
      },
      builder: (c, d) {
        final (chat, msgs, twin, names, quotes) = d;
        if (chat == null) return const Scaffold();
        final latest = msgs.where((k) => k.sender == App.i.engine.uid && k.kind != 'call' && k.kind != 'info').firstOrNull?.id;
        final places = {for (final (i, m) in msgs.indexed) m.id: i};
        final g = chat.group;
        final canCall = g == null ? chat.peer!.state == 'contact' : g.has(App.i.engine.uid) && g.members.length <= Calls.maxPeople && g.members.length > 1;
        final sub = g != null
            ? '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}'
            : chat.isNotes
            ? 'Only on your own devices'
            : twin != null
            ? 'You have another ${twin.label}'
            : chat.peer!.verified
            ? 'Verified'
            : null;
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.pane,
            titleSpacing: widget.pane ? 10 : 0,
            title: Semantics(container: true, button: true, child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => go(c, Details(widget.id)),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Avatar(chat.title, id: chat.id, size: 32, group: chat.isGroup),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(chat.title, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(height: 1.2)),
                      Typing(chat.id, builder: (_, who) {
                        if (who.isNotEmpty) return Text('${typingText(who, names, group: chat.isGroup)}…', overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: t.signal));
                        if (sub == null && chat.timer == 0) return const SizedBox.shrink();
                        return Text([?sub, if (chat.timer > 0) 'disappearing messages'].join(', '), overflow: TextOverflow.ellipsis, style: x.labelSmall);
                      }),
                    ]),
                  ),
                ]),
              ),
            )),
            actions: [
              if (canCall) ...[
                Tool('Voice call', LucideIcons.phone, () => _call(false), color: t.ink),
                Tool('Video call', LucideIcons.video, () => _call(true), color: t.ink),
              ],
              if (wide && msgs.isNotEmpty) Tool('Search this chat', LucideIcons.search, () => openCommands(c, within: chat), color: t.ink),
              const SizedBox(width: 8),
            ],
            bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
          ),
          body: SafeArea(
            child: _DropArea(child: Column(children: [
              Expanded(
                child: Stack(children: [
                  if (msgs.isEmpty)
                    _Fresh(chat)
                  else
                    ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      // Long lines are hard to read, so wide windows get margins.
                      padding: EdgeInsets.symmetric(vertical: 12, horizontal: _margin(c)),
                      itemCount: msgs.length,
                      // Keeps a playing voice message going when a new one arrives.
                      findChildIndexCallback: (k) => places[(k as ValueKey<String>).value],
                      itemBuilder: (c, i) => _item(c, chat, msgs, names, quotes, i, latest),
                    ),
                  Positioned(
                    right: _margin(c), bottom: 10, //
                    child: _ToLatest(
                      shown: _away != null,
                      count: _away == null ? 0 : msgs.where((m) => m.ts > _away! && m.sender != App.i.engine.uid && m.kind != 'info').length,
                      onTap: () => _scroll.offset > 3000 || MediaQuery.disableAnimationsOf(c) ? _scroll.jumpTo(0) : _scroll.animateTo(0, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic),
                    ),
                  ),
                ]),
              ),
              _TypingLine(chat, names, margin: _margin(c)),
              Padding(padding: EdgeInsets.symmetric(horizontal: _margin(c) - 16), child: _bottom(c, chat, t, x)),
            ])),
          ),
        );
      },
    );
  }

  static double _margin(BuildContext c) => isWide(c) ? ((MediaQuery.sizeOf(c).width - 320 - 760) / 2).clamp(20, 2000) : 16;

  Widget _bottom(BuildContext c, Chat chat, Tone t, TextTheme x) {
    Widget note(String s) => Container(
      width: double.infinity, margin: const EdgeInsets.all(12), padding: const EdgeInsets.all(14), //
      decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(12)),
      child: Text(s, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
    );
    if (chat.group != null && !chat.group!.has(App.i.engine.uid)) return note('You are no longer in this group.');
    if (chat.peer?.state == 'blocked') return note('You blocked this person.');
    if (chat.peer?.state == 'in' || chat.peer?.state == 'known') {
      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${chat.title} wants to chat. They will not know you have seen this until you accept.', textAlign: TextAlign.center, style: x.bodyMedium),
          Namesake(chat.peer!, padding: const EdgeInsets.only(top: 14)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => attempt(c, () async {
                  await App.i.engine.block(chat.id);
                  if (!c.mounted) return;
                  widget.pane ? HomeState.current?.select(null) : Navigator.pop(c);
                }),
                child: const Text('Block'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => attempt(c, () => App.i.engine.accept(chat.id)), child: const Text('Accept'))),
          ]),
        ]),
      );
    }
    return Composer(
      key: ValueKey(chat.id),
      chat: chat,
      reply: _reply,
      editing: _editing,
      onClear: () => setState(() => _reply = _editing = null),
      onSent: () {
        if (_firstNew != null) setState(() => _firstNew = null);
        if (_scroll.hasClients) _scroll.jumpTo(0);
      },
    );
  }

  static (String, String) _quoted(Map<String, String> names, Msg? q) =>
      q == null ? ('', 'Message not available') : (q.sender == App.i.engine.uid ? 'You' : names[q.sender] ?? '', q.summary);

  Widget _item(BuildContext c, Chat chat, List<Msg> all, Map<String, String> names, Map<String, Msg> quotes, int i, String? latest) {
    final m = all[i];
    final older = i + 1 < all.length ? all[i + 1] : null, newer = i > 0 ? all[i - 1] : null;
    final newDay = older == null || dayLabel(older.ts) != dayLabel(m.ts);
    bool joins(Msg? a, Msg b) => a != null && a.sender == b.sender && a.kind != 'info' && b.kind != 'info' && a.kind != 'call' && b.kind != 'call' && (a.ts - b.ts).abs() < 300000;
    final mine = m.sender == App.i.engine.uid;
    return Column(key: ValueKey(m.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (newDay)
        _Marker(dayLabel(m.ts)),
      if (m.id == _firstNew) _Marker('New messages', color: Tone.of(c).signal),
      if (m.kind == 'info' || m.kind == 'call')
        _Line(m)
      else
        AnimatedContainer(
          key: m.id == _target ? _targetKey : null,
          duration: const Duration(milliseconds: 260),
          decoration: BoxDecoration(color: Tone.of(c).signal.withValues(alpha: _lit == m.id ? .13 : 0), borderRadius: BorderRadius.circular(12)),
          child: Bubble(
          m,
          mine: mine,
          first: newDay || !joins(older, m),
          last: !joins(newer, m) || (newer != null && dayLabel(newer.ts) != dayLabel(m.ts)),
          group: chat.isGroup,
          notes: chat.isNotes,
          who: chat.isGroup ? names[m.sender] ?? '' : '',
          quote: m.reply == null ? null : (_quoted(names, quotes[m.reply])),
          showStatus: mine && m.id == latest,
          onMenu: () => _menu(c, chat, m, mine),
          onReply: () => setState(() {
            _reply = m;
            _editing = null;
          }),
          onQuote: _jump,
          onReacts: () => go(c, MessageInfo(m.id, chat)),
        )),
    ]);
  }

  Future<void> _menu(BuildContext c, Chat chat, Msg m, bool mine) async {
    if (m.kind == 'deleted') {
      if (await confirm(c, title: 'Remove this?', body: 'It disappears from your devices only.', action: 'Remove')) await App.i.engine.deleteForMe(m.id);
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    final e = App.i.engine;
    final pick = await pickOne<String>(
      c,
      [
        const Pick(LucideIcons.reply, 'Reply', 'reply'),
        if (m.text.isNotEmpty) const Pick(LucideIcons.copy, 'Copy text', 'copy'),
        if (m.kind == 'file') const Pick(LucideIcons.download, 'Save to device', 'save'),
        if (mine && m.kind == 'text') const Pick(LucideIcons.pencil, 'Edit', 'edit'),
        if (m.kind == 'text' || m.body['blob'] != null || mine && m.body['up'] == null) const Pick(LucideIcons.forward, 'Forward', 'fwd'),
        if (!chat.isNotes) const Pick(LucideIcons.info, 'Info', 'info'),
        if (chat.isNotes)
          const Pick(LucideIcons.trash2, 'Delete', 'del', danger: true)
        else ...[
          const Pick(LucideIcons.eyeOff, 'Delete for me', 'hide'),
          if (mine) const Pick(LucideIcons.trash2, 'Delete for everyone', 'del', danger: true),
        ],
      ],
      header: (c) => Padding(
        padding: EdgeInsets.fromLTRB(isWide(c) ? 6 : 16, isWide(c) ? 2 : 0, isWide(c) ? 6 : 16, isWide(c) ? 6 : 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (final r in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
            InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => Navigator.pop(c, 'r$r'),
              child: Container(
                width: isWide(c) ? 33 : 44, height: isWide(c) ? 36 : 48, alignment: Alignment.center, //
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: m.reacts[e.uid] == r ? Tone.of(c).fill : null),
                child: Text(r, style: TextStyle(fontSize: isWide(c) ? 19 : 25)),
              ),
            ),
          IconButton(
            tooltip: 'More reactions', onPressed: () => Navigator.pop(c, 'more'), //
            icon: Icon(LucideIcons.plus, size: isWide(c) ? 16 : 20, color: Tone.of(c).quiet),
            style: IconButton.styleFrom(fixedSize: Size.square(isWide(c) ? 30 : 40), minimumSize: Size.zero, padding: EdgeInsets.zero, backgroundColor: Tone.of(c).fill, shape: const CircleBorder()),
          ),
        ]),
      ),
    );
    if (pick == null || !c.mounted) return;
    await attempt(c, () async {
      switch (pick) {
        case 'reply':
          setState(() {
            _reply = m;
            _editing = null;
          });
        case 'edit':
          setState(() {
            _editing = m;
            _reply = null;
          });
        case 'copy':
          await copyText(c, m.text, 'Copied');
        case 'save':
          await FilePicker.saveFile(fileName: m.fileName, bytes: await e.fetchFile(m));
        case 'del':
          await e.deleteForEveryone(m.id);
        case 'hide':
          await e.deleteForMe(m.id);
        case 'fwd':
          await go(c, ForwardTo(m));
        case 'info':
          await go(c, MessageInfo(m.id, chat));
        case 'more':
          final s = await pickEmoji(c);
          if (s != null) await e.react(m.id, s);
        default:
          await e.react(m.id, pick.substring(1));
      }
    });
  }
}

class _Line extends StatelessWidget {
  const _Line(this.m);
  final Msg m;
  @override
  Widget build(BuildContext context) {
    var s = m.text;
    if (m.kind == 'call') {
      final video = m.body['video'] == 1, mine = m.sender == App.i.engine.uid, secs = m.body['secs'] as int? ?? 0;
      s = m.body['missed'] == 1 ? (mine ? 'No answer' : 'Missed ${video ? 'video ' : ''}call') : '${video ? 'Video call' : 'Call'}, ${span(secs)}';
      s = '$s at ${clock(m.ts)}';
    }
    final x = Theme.of(context).textTheme, t = Tone.of(context), missed = m.body['missed'] == 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 24),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (m.kind == 'call') Padding(padding: const EdgeInsets.only(right: 7), child: Icon(missed ? LucideIcons.phoneMissed : (m.body['video'] == 1 ? LucideIcons.video : LucideIcons.phone), size: 13, color: missed && m.sender != App.i.engine.uid ? t.danger : t.quiet)),
        Flexible(child: Text(s, textAlign: TextAlign.center, style: x.labelSmall)),
      ]),
    );
  }
}

/// One message: avatar, name, surface, reactions and footer, laid out like
/// shadcn/ui's Message, Bubble and Attachment.
class Bubble extends StatelessWidget {
  const Bubble(
    this.m, {
    super.key, required this.mine, required this.first, required this.last, required this.group, required this.notes, required this.who, required this.quote, //
    required this.showStatus, required this.onMenu, required this.onReply, required this.onQuote, required this.onReacts,
  });
  final Msg m;
  final bool mine, first, last, group, notes, showStatus;

  /// The sender's name, and who and what this answers.
  final String who;
  final (String, String)? quote;
  final VoidCallback onMenu, onReply, onReacts;
  final void Function(String id) onQuote;

  static const _gutter = 38.0;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = isWide(context);
    final fg = mine ? t.onMine : t.ink;
    final deleted = m.kind == 'deleted', card = m.kind == 'file' && !m.isVoice, faces = group && !mine;
    final large = m.kind == 'text' && m.reply == null && m.text.trim().characters.length <= 3 && onlyEmoji(m.text);
    final width = MediaQuery.sizeOf(context).width, side = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final most = ((wide ? width - 320 : width) * .78 - (faces ? _gutter : 0)).clamp(180.0, 520.0);
    final kinds = m.reacts.values.toSet();

    // Messages sent in a row sit closer together at the sender's side.
    const wideR = Radius.circular(14), near = Radius.circular(5);
    final corners = BorderRadius.only(topLeft: mine || first ? wideR : near, bottomLeft: mine || last ? wideR : near, topRight: !mine || first ? wideR : near, bottomRight: !mine || last ? wideR : near);

    Widget surface() => large
        ? Text(m.text, style: const TextStyle(fontSize: 38, height: 1.25))
        : Container(
            constraints: BoxConstraints(minWidth: kinds.isEmpty ? 0 : 26 + 30.0 * kinds.length),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: deleted ? null : (mine ? t.mine : t.fill), borderRadius: corners, //
              border: deleted ? Border.all(color: t.line) : null,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (quote != null) InkWell(onTap: () => onQuote(m.reply!), child: _Quote(quote!, fg)),
              if (m.isVoice) VoiceNote(m, color: fg),
              if (deleted)
                Text('Message deleted', style: x.bodyMedium!.copyWith(color: t.quiet))
              else if (m.text.isNotEmpty)
                Words(m.text, style: (wide ? x.bodyMedium! : x.bodyLarge!).copyWith(color: fg, height: 1.45)),
            ]),
          );

    Widget body = GestureDetector(
      excludeFromSemantics: true, // Said once, for the whole message, below.
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: most),
        child: Column(crossAxisAlignment: side, mainAxisSize: MainAxisSize.min, children: [
          if (m.forwarded)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.forward, size: 12, color: t.quiet), const SizedBox(width: 5), Text('Forwarded', style: x.labelSmall)]),
            ),
          if (card) m.isImage ? Photo(m) : FileCard(m),
          if (card && (m.text.isNotEmpty || quote != null)) const SizedBox(height: 4),
          if (!card || m.text.isNotEmpty || quote != null) surface(),
        ]),
      ),
    );
    if (kinds.isNotEmpty) {
      // Reactions sit on the lower edge, cut out with a ring of the page colour.
      body = Stack(children: [
        Padding(padding: const EdgeInsets.only(bottom: 15), child: body),
        Positioned(
          bottom: 0, left: mine ? null : 10, right: mine ? 10 : null, //
          child: Row(mainAxisSize: MainAxisSize.min, children: [for (final e in kinds) _Reaction(m, e, onReacts)]),
        ),
      ]);
    }
    if (wide && !deleted) body = _Hover(mine: mine, onReply: onReply, onMenu: onMenu, child: body);

    return Dismissible(
      key: ValueKey('s${m.id}'),
      direction: deleted || wide ? DismissDirection.none : DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: .15},
      confirmDismiss: (_) async {
        onReply();
        return false;
      },
      background: Align(alignment: Alignment.centerLeft, child: Icon(LucideIcons.reply, size: 20, color: t.quiet)),
      // One item per message, or a screen reader joins neighbours together. It
      // opens the menu with an ordinary press there: holding is not always possible.
      child: Semantics(container: true, button: true, onTap: onMenu, onLongPress: onMenu, onTapHint: 'open options', child: Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: first ? 14 : 4),
        child: Column(crossAxisAlignment: side, children: [
          if (faces && first) Padding(padding: const EdgeInsets.fromLTRB(_gutter + 12, 0, 0, 5), child: Text(who, style: x.labelSmall!.copyWith(fontWeight: FontWeight.w500))),
          if (faces)
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              SizedBox(width: _gutter, child: last ? Align(alignment: Alignment.centerLeft, child: Avatar(who, id: m.sender, size: 30)) : null),
              Flexible(child: body),
            ])
          else
            body,
          if (last || showStatus)
            Padding(
              padding: EdgeInsets.fromLTRB(faces ? _gutter + 12 : 12, 5, 12, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${m.edited ? 'Edited ' : ''}${clock(m.ts)}', style: x.labelSmall),
                if (mine && !deleted && !notes) Padding(padding: const EdgeInsets.only(left: 4), child: Tick(m.status)),
              ]),
            ),
        ]),
      )),
    );
  }
}

class _Reaction extends StatelessWidget {
  const _Reaction(this.m, this.emoji, this.onHold);
  final Msg m;

  /// Shows who reacted.
  final VoidCallback onHold;
  final String emoji;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final n = m.reacts.values.where((v) => v == emoji).length, ours = m.reacts[App.i.engine.uid] == emoji;
    return Semantics(
      button: true, label: '$emoji, $n${ours ? ', including you' : ''}', excludeSemantics: true, onTap: () => App.i.engine.react(m.id, emoji), //
      child: GestureDetector(
        onTap: () => App.i.engine.react(m.id, emoji),
        onLongPress: onHold,
        onSecondaryTap: onHold,
        child: Container(
          height: 26, padding: const EdgeInsets.symmetric(horizontal: 7), alignment: Alignment.center, //
          decoration: BoxDecoration(color: ours ? Color.alphaBlend(t.signal.withValues(alpha: .2), t.paper) : t.fill, borderRadius: BorderRadius.circular(13), border: Border.all(color: t.paper, width: 2.5, strokeAlign: BorderSide.strokeAlignOutside)),
          child: Text(n == 1 ? emoji : '$emoji $n', style: x.labelMedium!.copyWith(height: 1.1)),
        ),
      ),
    );
  }
}

/// A line of its own between messages, such as a date.
class _Marker extends StatelessWidget {
  const _Marker(this.text, {this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), line = Expanded(child: Divider(color: color?.withValues(alpha: .4) ?? t.line));
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 8),
        child: Row(children: [
          line,
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text(text, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: color, fontWeight: FontWeight.w500))),
          line,
        ]),
      ),
    );
  }
}

/// Shows quick actions beside a message while the pointer is over it.
class _Hover extends StatefulWidget {
  const _Hover({required this.mine, required this.onReply, required this.onMenu, required this.child});
  final bool mine;
  final VoidCallback onReply, onMenu;
  final Widget child;
  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _on = false;
  @override
  Widget build(BuildContext context) {
    final tools = ExcludeSemantics(
      excluding: !_on,
      child: IgnorePointer(
        ignoring: !_on,
        child: AnimatedOpacity(
          opacity: _on ? 1 : 0,
          duration: const Duration(milliseconds: 90),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: ExcludeFocus(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Tool('Reply', LucideIcons.reply, widget.onReply, size: 30),
                Tool('More', LucideIcons.ellipsis, widget.onMenu, size: 30),
              ]),
            ),
          ),
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _on = true),
      onExit: (_) => setState(() => _on = false),
      child: Row(mainAxisAlignment: widget.mine ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
        if (widget.mine) tools,
        Flexible(child: widget.child),
        if (!widget.mine) tools,
      ]),
    );
  }
}

class _Quote extends StatelessWidget {
  const _Quote(this.of, this.fg);
  final (String, String) of;
  final Color fg;
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(top: 1, bottom: 7),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
      decoration: BoxDecoration(color: fg.withValues(alpha: .09), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (of.$1.isNotEmpty) Text(of.$1, style: x.labelMedium!.copyWith(color: fg)),
        if (of.$1.isNotEmpty) const SizedBox(height: 2),
        Text(of.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(color: fg.withValues(alpha: .8))),
      ]),
    );
  }
}

/// Decrypted photos kept in memory while they are likely to be on screen.
final _cache = <String, Future<Uint8List>>{};
Future<Uint8List> _open(Msg m) async {
  final d = await App.i.engine.fetchFile(m);
  // A tiny file can unpack into a picture that fills the memory of a phone.
  final n = m.isImage ? photoPixels(d) : 0;
  if (n > 64000000 || m.isImage && n == 0 && d.length > 1 && d[0] == 0xff && d[1] == 0xd8) throw const FormatException('This picture is too large to show.');
  return d;
}

Future<Uint8List> _load(Msg m) {
  final f = _cache.remove(m.id) ?? _open(m);
  _cache[m.id] = f;
  if (_cache.length > 24) _cache.remove(_cache.keys.first);
  f.catchError((_) {
    _cache.remove(m.id);
    return Uint8List(0);
  });
  return f;
}

class Photo extends StatefulWidget {
  const Photo(this.m, {super.key, this.tile = false});
  final Msg m;

  /// A square in a grid rather than a picture in a chat.
  final bool tile;
  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _f = _load(widget.m);
  @override
  Widget build(BuildContext context) {
    final b = widget.m.body, t = Tone.of(context);
    final w = (b['w'] as int? ?? 4).toDouble(), h = (b['h'] as int? ?? 3).toDouble();
    final tile = widget.tile, round = BorderRadius.circular(tile ? 4 : 14);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: round),
      foregroundDecoration: BoxDecoration(borderRadius: round, border: Border.all(color: t.ink.withValues(alpha: .1))),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320, maxWidth: 380),
        child: AspectRatio(
          aspectRatio: tile ? 1 : (w / h).clamp(.5, 2.4),
          child: FutureBuilder(
            future: _f,
            builder: (c, s) {
              if (s.hasError) {
                return InkWell(
                  onTap: () => setState(() => _f = _load(widget.m)),
                  child: ColoredBox(color: t.line, child: Center(child: Padding(padding: const EdgeInsets.all(12), child: Text(tile ? 'Not available' : explain(s.error!), textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodySmall)))),
                );
              }
              if (!s.hasData) return ColoredBox(color: t.line);
              return GestureDetector(
                onTap: () => go(c, _Viewer(widget.m, s.data!), full: true),
                child: Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: tile ? 400 : 1000, gaplessPlayback: true, semanticLabel: 'Photo', errorBuilder: (_, _, _) => ColoredBox(color: t.line, child: const Icon(LucideIcons.imageOff))),
              );
            },
          ),
        ),
      ),
    );
  }
}

typedef Outgoing = ({String name, String mime, Uint8List data});

/// The last look before photos or files are sent.
class SendPreview extends StatefulWidget {
  const SendPreview(this.all, {super.key, required this.to});
  final List<Outgoing> all;
  final String to;
  @override
  State<SendPreview> createState() => _SendPreviewState();
}

class _SendPreviewState extends State<SendPreview> {
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Widget _one(BuildContext c, Outgoing f, {bool alone = false}) {
    final t = Tone.of(c), x = Theme.of(c).textTheme;
    final row = Row(children: [
      Container(width: 42, height: 42, decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(10)), child: Icon(LucideIcons.fileText, size: 19, color: t.quiet)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge),
          const SizedBox(height: 3),
          Text(fileSize(f.data.length), style: x.labelSmall),
        ]),
      ),
    ]);
    if (!f.mime.startsWith('image/')) return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: row);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(f.data, fit: alone ? BoxFit.contain : BoxFit.cover, cacheWidth: alone ? 1200 : 500, semanticLabel: f.name, errorBuilder: (_, _, _) => row),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.all, photos = all.every((f) => f.mime.startsWith('image/'));
    final what = photos ? (all.length == 1 ? 'photo' : '${all.length} photos') : (all.length == 1 ? 'file' : '${all.length} files');
    void send() => Navigator.pop(context, _caption.text.trim());
    return Scaffold(
      appBar: panelBar(context, Text('Send $what to ${widget.to}', overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: all.length == 1
                  ? Center(child: _one(context, all.single, alone: true))
                  : photos
                  ? GridView.count(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6, children: [for (final f in all) _one(context, f)])
                  : ListView(children: [for (final f in all) _one(context, f)]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: TextField(controller: _caption, autofocus: isWide(context), maxLength: 2000, minLines: 1, maxLines: 4, textInputAction: TextInputAction.send, onSubmitted: (_) => send(), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Add a caption', counterText: ''))),
              const SizedBox(width: 10),
              FilledButton(onPressed: send, child: const Text('Send')),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Says who is writing, just above the field where we would answer.
class _TypingLine extends StatelessWidget {
  const _TypingLine(this.chat, this.names, {required this.margin});
  final Chat chat;
  final Map<String, String> names;
  final double margin;
  @override
  Widget build(BuildContext context) => Typing(chat.id, builder: (c, who) {
    final t = Tone.of(c);
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic, alignment: Alignment.topCenter, //
      child: who.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: EdgeInsets.fromLTRB(margin, 2, margin, 8),
              child: Row(children: [
                if (chat.isGroup)
                  for (final u in who.take(3)) Padding(padding: const EdgeInsets.only(right: 4), child: Avatar(names[u] ?? '', id: u, size: 24)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), //
                  decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(14)),
                  child: Dots(color: t.quiet, size: 5),
                ),
              ]),
            ),
    );
  });
}

/// What a chat shows before anything has been said.
class _Fresh extends StatelessWidget {
  const _Fresh(this.chat);
  final Chat chat;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, waiting = chat.peer?.state == 'out';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Avatar(chat.title, id: chat.id, size: 72, group: chat.isGroup),
            const SizedBox(height: 16),
            Text(chat.title, textAlign: TextAlign.center, style: x.titleLarge),
            const SizedBox(height: 6),
            Text(
              chat.isNotes ? 'Lists, links, photos: anything you want to keep. Only your own devices can read what you write here.' : waiting ? 'Waiting for them to accept. You can write now, and they will see it once they do.' : 'Messages and calls here are end-to-end encrypted. Only the people in this chat can read or hear them.',
              textAlign: TextAlign.center, style: x.bodySmall!.copyWith(color: t.quiet), //
            ),
          ]),
        ),
      ),
    );
  }
}

/// Back to the newest message, with how many arrived in the meantime.
class _ToLatest extends StatelessWidget {
  const _ToLatest({required this.shown, required this.count, required this.onTap});
  final bool shown;
  final int count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return ExcludeSemantics(
      excluding: !shown,
      child: IgnorePointer(
        ignoring: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0, duration: const Duration(milliseconds: 130), //
          child: Semantics(
            button: true, label: count == 0 ? 'Go to latest' : 'Go to latest, $count new', excludeSemantics: true, onTap: onTap, //
            child: DecoratedBox(
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), boxShadow: t.shadow),
              child: Material(
                color: t.raised,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: t.line)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: SizedBox(
                    height: 40,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: count == 0 ? 10 : 14),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (count > 0) ...[Text('$count new', style: x.labelMedium!.copyWith(color: t.signal)), const SizedBox(width: 7)],
                        Icon(LucideIcons.arrowDown, size: 18, color: t.ink),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.m, this.data);
  final Msg m;
  final Uint8List data;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  final _at = TransformationController();
  Offset _tap = Offset.zero;

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _zoom() => _at.value = _at.value.getMaxScaleOnAxis() > 1.05
      ? Matrix4.identity()
      : (Matrix4.identity()
          ..translateByDouble(-_tap.dx * 1.5, -_tap.dy * 1.5, 0, 1)
          ..scaleByDouble(2.5, 2.5, 1, 1));

  @override
  Widget build(BuildContext context) {
    final m = widget.m, x = Theme.of(context).textTheme;
    return Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black, foregroundColor: Colors.white, titleSpacing: 4, //
          title: Live(
            query: () async => m.sender == App.i.engine.uid ? 'You' : ((await App.i.engine.peer(m.sender))?.label ?? ''),
            builder: (_, who) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(who, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(color: Colors.white, height: 1.25)),
              Text('${dayLabel(m.ts)}, ${clock(m.ts)}', style: x.labelSmall!.copyWith(color: Tone.night.quiet)),
            ]),
          ),
          actions: [
            Tool('Save to device', LucideIcons.download, () => attempt(context, () => FilePicker.saveFile(fileName: m.fileName, bytes: widget.data)), color: Colors.white),
            const SizedBox(width: 8),
          ],
        ),
        body: Column(children: [
          Expanded(
            child: GestureDetector(
              onDoubleTapDown: (d) => _tap = d.localPosition,
              onDoubleTap: _zoom,
              child: InteractiveViewer(transformationController: _at, maxScale: 6, child: SizedBox.expand(child: Image.memory(widget.data, fit: BoxFit.contain, semanticLabel: 'Photo'))),
            ),
          ),
          if (m.text.isNotEmpty) SafeArea(child: Padding(padding: const EdgeInsets.all(20), child: Text(m.text, textAlign: TextAlign.center, style: x.bodyLarge!.copyWith(color: Colors.white)))),
        ]),
      ),
    );
  }
}

/// A file, as an outlined card whoever sent it.
class FileCard extends StatelessWidget {
  const FileCard(this.m, {super.key, this.note});
  final Msg m;

  /// Said after the size.
  final String? note;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, up = m.body['up'] == 1;
    return Material(
      color: t.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => attempt(context, () async => FilePicker.saveFile(fileName: m.fileName, bytes: await App.i.engine.fetchFile(m))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 40, height: 40, //
              decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(8)),
              child: up ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2)) : Icon(LucideIcons.fileText, size: 18, color: t.ink),
            ),
            const SizedBox(width: 11),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(m.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge),
                const SizedBox(height: 4),
                Text('${fileSize(m.body['size'] as int? ?? 0)}${up ? ', uploading' : ''}${note == null ? '' : ', $note'}', style: x.labelSmall),
              ]),
            ),
            const SizedBox(width: 16),
            Icon(LucideIcons.download, size: 16, color: t.quiet),
          ]),
        ),
      ),
    );
  }
}

class VoiceNote extends StatefulWidget {
  const VoiceNote(this.m, {super.key, required this.color});
  final Msg m;
  final Color color;
  @override
  State<VoiceNote> createState() => _VoiceNoteState();
}

class _VoiceNoteState extends State<VoiceNote> {
  static _VoiceNoteState? _playing;

  /// Kept for the next message too.
  static double _speed = 1;
  AudioPlayer? _p;
  Future<void> Function()? _done;
  Duration _pos = Duration.zero;
  bool _on = false;

  void _seek(double part) {
    final total = _p?.duration;
    if (total != null) _p!.seek(total * part.clamp(0, 1));
  }

  Future<void> _toggle() async {
    if (_on) return _p!.pause();
    if (_playing != this) await _playing?._p?.pause();
    _playing = this;
    if (_p == null) {
      final data = await App.i.engine.fetchFile(widget.m);
      final f = await playable(data, widget.m.body['mime'] as String);
      if (!mounted) return f.done();
      _done = f.done;
      final p = _p = AudioPlayer();
      p.positionStream.listen((d) => mounted ? setState(() => _pos = d) : null);
      p.playerStateStream.listen((s) {
        if (!mounted) return;
        if (s.processingState == ProcessingState.completed) {
          p.pause();
          p.seek(Duration.zero);
        }
        setState(() => _on = s.playing && s.processingState != ProcessingState.completed);
      });
      await p.setAudioSource(AudioSource.uri(f.uri));
    }
    await _p!.setSpeed(_speed);
    unawaited(_p!.play());
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    _p?.dispose();
    _done?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.m.body['secs'] as int? ?? 0;
    final bars = (widget.m.body['wave'] as List? ?? const []).cast<int>();
    final done = total == 0 ? 0.0 : _pos.inMilliseconds / (total * 1000);
    final style = Theme.of(context).textTheme.labelMedium!.copyWith(color: widget.color, fontFeatures: const [ui.FontFeature.tabularFigures()]);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: _on ? 'Pause' : 'Play',
        style: IconButton.styleFrom(fixedSize: const Size.square(36), minimumSize: const Size.square(36), padding: EdgeInsets.zero, backgroundColor: widget.color.withValues(alpha: .12)),
        onPressed: () => attempt(context, _toggle),
        icon: Icon(_on ? LucideIcons.pause : LucideIcons.play, color: widget.color, size: 17),
      ),
      const SizedBox(width: 10),
      GestureDetector(
        // Tap or drag to go to a point in the message.
        onTapUp: (d) => _seek(d.localPosition.dx / 132),
        onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx / 132),
        child: CustomPaint(size: const Size(132, 24), painter: _Wave(bars, done, widget.color)),
      ),
      const SizedBox(width: 10),
      SizedBox(width: 34, child: Text(span(_on || _pos > Duration.zero ? _pos.inSeconds : total), style: style)),
      if (_on || _pos > Duration.zero)
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            setState(() => _speed = switch (_speed) { 1.0 => 1.5, 1.5 => 2.0, _ => 1.0 });
            _p?.setSpeed(_speed);
          },
          child: Container(
            width: 34, padding: const EdgeInsets.symmetric(vertical: 4), alignment: Alignment.center, //
            decoration: BoxDecoration(color: widget.color.withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
            child: Text('${_speed == _speed.roundToDouble() ? _speed.round() : _speed}×', semanticsLabel: 'Speed $_speed', style: style),
          ),
        ),
    ]);
  }
}

class _Wave extends CustomPainter {
  _Wave(this.bars, this.done, this.color);
  final List<int> bars;
  final double done;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    const n = 30;
    final w = s.width / n;
    for (var i = 0; i < n; i++) {
      final v = bars.isEmpty ? 30 : bars[(i * bars.length ~/ n)];
      final h = 3 + (s.height - 3) * v.clamp(0, 100) / 100;
      c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset((i + .5) * w, s.height / 2), width: 2, height: h), const Radius.circular(1)),
        Paint()..color = i / n < done ? color : color.withValues(alpha: .4),
      );
    }
  }

  @override
  bool shouldRepaint(_Wave o) => o.done != done || o.color != color;
}

class Composer extends StatefulWidget {
  const Composer({super.key, required this.chat, this.reply, this.editing, required this.onClear, required this.onSent});
  final Chat chat;
  final Msg? reply, editing;
  final VoidCallback onClear, onSent;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final _text = TextEditingController(text: App.i.engine.draft(widget.chat.id));
  late String _was = _text.text;
  late final StreamSubscription _files;
  late final _focus = FocusNode(onKeyEvent: _key);
  final _rec = AudioRecorder();
  Timer? _tick;
  DateTime? _recStart;
  final _wave = <int>[];
  String _mime = 'audio/mp4';

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      if (_text.text == _was) return; // Only the cursor moved.
      _was = _text.text;
      if (widget.editing == null) {
        App.i.engine.setDraft(widget.chat.id, _was);
        if (_was.trim().isNotEmpty && _focus.hasFocus) unawaited(App.i.engine.imTyping(widget.chat.id).catchError((_) {}));
      }
      setState(() {});
    });
    _files = droppedFiles.listen((all) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      attempt(context, () async {
        if (all.any((f) => f.size > 100 << 20)) throw const FormatException('Files can be up to 100 MB.');
        final got = [for (final f in all) (name: f.name, mime: f.mime.isEmpty ? _mimeOf(f.name) : f.mime, data: await f.read())];
        await _offer(got);
      });
    });
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (widget.editing != old.editing) _text.text = widget.editing?.text ?? App.i.engine.draft(widget.chat.id);
    if (widget.editing != old.editing || (widget.reply != null && widget.reply != old.reply)) _focus.requestFocus();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _files.cancel();
    _rec.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // Enter sends on a real keyboard; Shift+Enter makes a new line.
  KeyEventResult _key(FocusNode n, KeyEvent e) {
    final desktop = kIsWeb || defaultTargetPlatform == TargetPlatform.linux;
    if (!desktop || e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape && (widget.reply ?? widget.editing) != null) {
      widget.onClear();
      return KeyEventResult.handled;
    }
    if (e.logicalKey != LogicalKeyboardKey.enter || HardwareKeyboard.instance.isShiftPressed || _text.value.composing.isValid) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  Future<void> _send() async {
    final s = _text.text.trim();
    if (s.isEmpty) return;
    final ed = widget.editing, reply = widget.reply?.id;
    _text.clear();
    if (ed != null) {
      widget.onClear();
      await attempt(context, () => App.i.engine.edit(ed.id, s));
      return;
    }
    App.i.engine.setDraft(widget.chat.id, '');
    widget.onClear();
    await attempt(context, () => App.i.engine.sendText(widget.chat.id, s, reply: reply));
    widget.onSent();
  }

  /// Shows what is about to be sent, with room for a caption.
  Future<void> _offer(List<Outgoing> all) async {
    if (all.isEmpty || !mounted) return;
    final caption = await go<String>(context, SendPreview(all, to: widget.chat.title));
    if (caption == null) return;
    for (final (i, f) in all.indexed) {
      await _sendBytes(f.data, f.name, f.mime, caption: i == 0 ? caption : '');
    }
  }

  Future<void> _sendBytes(Uint8List raw, String name, String mime, {String caption = ''}) async {
    var data = raw;
    final extra = <String, dynamic>{};
    if (mime.startsWith('image/')) {
      try {
        final clean = stripPhotoMetadata(raw);
        final img = clean == null ? await decodeWithin(raw, 2048) : await decodeImageFromList(clean);
        extra['w'] = img.width;
        extra['h'] = img.height;
        if (clean == null) {
          // A format we cannot clean, so only its pixels are sent.
          data = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
          mime = 'image/png';
          name = '${name.replaceAll(RegExp(r'\.[^.]*$'), '')}.png';
        } else {
          data = clean;
        }
        img.dispose();
      } catch (_) {
        mime = 'application/octet-stream'; // Not a picture we can show.
        if (!mounted ||
            !await confirm(
              context,
              title: 'Send the original file?', danger: false, action: 'Send', //
              body: 'Tacitly cannot open “$name”, so it cannot remove hidden details such as where it was taken.',
            )) {
          return;
        }
      }
    }
    await App.i.engine.sendFile(widget.chat.id, data, fileName: name, mime: mime, caption: caption, extra: extra, reply: widget.reply?.id);
    widget.onClear();
    widget.onSent();
  }

  Future<void> _emoji() async {
    final s = await pickEmoji(context, lift: 36);
    if (s == null || !mounted) return;
    final v = _text.value, at = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    _text.value = TextEditingValue(text: v.text.replaceRange(at.start, at.end, s), selection: TextSelection.collapsed(offset: at.start + s.length));
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    final pick = await pickOne(context, [
      const Pick(LucideIcons.image, 'Photos', 0),
      if (!kIsWeb) const Pick(LucideIcons.camera, 'Take a photo', 1),
      const Pick(LucideIcons.paperclip, 'File', 2),
    ]);
    if (pick == null || !mounted) return;
    await attempt(context, () async {
      if (pick == 2) {
        final got = <Outgoing>[];
        for (final f in await FilePicker.pickFiles()) {
          if ((await f.length() ?? 0) > 100 << 20) throw const FormatException('Files can be up to 100 MB.');
          got.add((name: f.name, mime: _mimeOf(f.name), data: await f.readAsBytes()));
        }
        await _offer(got);
      } else {
        final one = pick == 1 ? await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false) : null;
        final all = pick == 1 ? [?one] : await ImagePicker().pickMultiImage(maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false, limit: 10);
        await _offer([for (final f in all) (name: f.name, mime: f.mimeType ?? _mimeOf(f.name), data: await f.readAsBytes())]);
      }
    });
  }

  static String _mimeOf(String name) => switch (name.split('.').last.toLowerCase()) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'pdf' => 'application/pdf',
    _ => 'application/octet-stream',
  };

  Future<void> _record() async {
    await attempt(context, () async {
      if (!await _rec.hasPermission()) throw const FormatException('Allow the microphone to record voice messages.');
      final aac = await _rec.isEncoderSupported(AudioEncoder.aacLc);
      _mime = aac ? 'audio/mp4' : 'audio/webm';
      await _rec.start(RecordConfig(encoder: aac ? AudioEncoder.aacLc : AudioEncoder.opus, bitRate: 48000, sampleRate: 44100, numChannels: 1), path: await recordingPath());
      _wave.clear();
      _recStart = DateTime.now();
      _tick = Timer.periodic(const Duration(milliseconds: 120), (_) async {
        final a = await _rec.getAmplitude();
        _wave.add(((a.current + 50) * 2).clamp(0, 100).round());
        if (mounted) setState(() {});
      });
      setState(() {});
    });
  }

  Future<void> _stopRecording({required bool send}) async {
    _tick?.cancel();
    final secs = DateTime.now().difference(_recStart!).inMilliseconds / 1000;
    setState(() => _recStart = null);
    if (!send || secs < .6) return _rec.cancel();
    await attempt(context, () async {
      final path = await _rec.stop();
      if (path == null) return;
      final wave = [for (var i = 0; i < 30; i++) _wave.isEmpty ? 0 : _wave[i * _wave.length ~/ 30]];
      await App.i.engine.sendFile(widget.chat.id, await takeRecording(path), fileName: 'Voice message', mime: _mime, extra: {'voice': 1, 'secs': secs.ceil(), 'wave': wave}, reply: widget.reply?.id);
      widget.onClear();
      widget.onSent();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final ctx = widget.editing ?? widget.reply;
    final has = _text.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: ListenableBuilder(
          listenable: _focus,
          builder: (_, child) => Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: t.raised, borderRadius: BorderRadius.circular(14), //
              border: Border.all(color: _focus.hasFocus ? t.quiet.withValues(alpha: .7) : t.line),
              boxShadow: _focus.hasFocus ? [BoxShadow(color: t.quiet.withValues(alpha: .14), spreadRadius: 3)] : null,
            ),
            child: child,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (ctx != null)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.only(left: 12),
                decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(widget.editing != null ? LucideIcons.pencil : LucideIcons.reply, size: 15, color: t.quiet),
                  const SizedBox(width: 10),
                  Expanded(child: Text(ctx.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(color: t.ink))),
                  Tool('Cancel', LucideIcons.x, widget.onClear, size: 36),
                ]),
              ),
            if (_recStart != null)
              Row(children: [
                Tool('Discard recording', LucideIcons.trash2, () => _stopRecording(send: false)),
                const SizedBox(width: 6),
                Container(width: 8, height: 8, decoration: BoxDecoration(color: t.stop, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text(span(DateTime.now().difference(_recStart!).inSeconds), semanticsLabel: 'Recording', style: x.labelLarge!.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()])),
                const SizedBox(width: 14),
                Expanded(child: SizedBox(height: 24, child: CustomPaint(painter: _Wave(_wave.length < 30 ? [...List.filled(30 - _wave.length, 0), ..._wave] : _wave.sublist(_wave.length - 30), 1, t.ink)))),
                const SizedBox(width: 14),
                Tool('Send voice message', LucideIcons.arrowUp, () => _stopRecording(send: true), solid: true),
              ])
            else
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Tool('Attach', LucideIcons.plus, _attach),
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 6,
                    maxLength: 16000,
                    textCapitalization: TextCapitalization.sentences,
                    // The whole box is the field, so it carries no outline of its own.
                    decoration: const InputDecoration(
                      hintText: 'Message', counterText: '', isDense: true, filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, //
                      constraints: BoxConstraints(minHeight: 40), contentPadding: EdgeInsets.fromLTRB(6, 9, 6, 9),
                    ),
                  ),
                ),
                if (isWide(context)) Tool('Emoji', LucideIcons.smile, _emoji),
                const SizedBox(width: 4),
                has || widget.editing != null
                    ? Tool(widget.editing != null ? 'Save' : 'Send', widget.editing != null ? LucideIcons.check : LucideIcons.arrowUp, _send, solid: true)
                    : Tool('Record voice message', LucideIcons.mic, _record),
              ]),
          ]),
        ),
      ),
    );
  }
}

/// Says where files will go while they are dragged over the page.
class _DropArea extends StatelessWidget {
  const _DropArea({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Stack(children: [
      child,
      ValueListenableBuilder(
        valueListenable: dragging,
        builder: (c, on, _) => !on
            ? const SizedBox.shrink()
            : Positioned.fill(
                child: Container(
                  margin: const EdgeInsets.all(12), alignment: Alignment.center, //
                  decoration: BoxDecoration(color: t.paper.withValues(alpha: .94), borderRadius: BorderRadius.circular(16), border: Border.all(color: t.signal, width: 1.5)),
                  child: Text('Drop to send', style: Theme.of(c).textTheme.titleLarge),
                ),
              ),
      ),
    ]);
  }
}
