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
import '../core/models.dart';
import '../core/photo.dart';
import '../platform/platform.dart';
import 'details.dart';
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

export 'home.dart' show openChat;

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.id, {super.key, this.pane = false});
  final String id;
  final bool pane;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  int _limit = 60;
  Msg? _reply, _editing;
  late final StreamSubscription _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    App.i.openChat = widget.id;
    Notices.clear(widget.id);
    _sub = App.i.engine.changes.listen((_) => _read());
    _read();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600 && _scroll.position.maxScrollExtent > 0) {
        final n = _limit;
        App.i.engine.messages(widget.id, limit: n + 1).then((m) {
          if (m.length > n && mounted && _limit == n) setState(() => _limit = n + 60);
        });
      }
    });
  }

  void _read() {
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
    if (App.i.openChat == widget.id) App.i.openChat = null;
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
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Live(
      id: _limit,
      query: () async => (await App.i.engine.chat(widget.id), await App.i.engine.messages(widget.id, limit: _limit)),
      builder: (c, d) {
        final (chat, msgs) = d;
        if (chat == null) return const Scaffold();
        final g = chat.group;
        final canCall = g == null ? chat.peer!.state == 'contact' : g.has(App.i.engine.uid) && g.members.length <= Calls.maxPeople && g.members.length > 1;
        final sub = g != null
            ? '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}'
            : chat.peer!.verified
            ? 'Verified'
            : null;
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.pane,
            titleSpacing: widget.pane ? 10 : 0,
            title: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => go(c, Details(widget.id)),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Avatar(chat.title, size: 32, group: chat.isGroup),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(chat.title, overflow: TextOverflow.ellipsis, style: x.titleMedium!.copyWith(height: 1.2)),
                      if (sub != null || chat.timer > 0)
                        Text([?sub, if (chat.timer > 0) 'disappearing messages'].join(', '), overflow: TextOverflow.ellipsis, style: x.labelSmall),
                    ]),
                  ),
                ]),
              ),
            ),
            actions: [
              if (canCall) ...[
                Tool('Voice call', LucideIcons.phone, () => _call(false), color: t.ink),
                Tool('Video call', LucideIcons.video, () => _call(true), color: t.ink),
              ],
              const SizedBox(width: 8),
            ],
            bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
          ),
          body: SafeArea(
            child: Column(children: [
              Expanded(
                child: ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  // Long lines are hard to read, so wide windows get margins.
                  padding: EdgeInsets.symmetric(vertical: 12, horizontal: _margin(c)),
                  itemCount: msgs.length,
                  itemBuilder: (c, i) => _item(c, chat, msgs, i),
                ),
              ),
              Padding(padding: EdgeInsets.symmetric(horizontal: _margin(c) - 16), child: _bottom(c, chat, t, x)),
            ]),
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
        child: Column(children: [
          Text('${chat.title} wants to chat. They will not know you have seen this until you accept.', textAlign: TextAlign.center, style: x.bodyMedium),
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
      chat: chat,
      reply: _reply,
      editing: _editing,
      onClear: () => setState(() => _reply = _editing = null),
      onSent: () {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      },
    );
  }

  Widget _item(BuildContext c, Chat chat, List<Msg> all, int i) {
    final m = all[i];
    final older = i + 1 < all.length ? all[i + 1] : null, newer = i > 0 ? all[i - 1] : null;
    final newDay = older == null || dayLabel(older.ts) != dayLabel(m.ts);
    bool joins(Msg? a, Msg b) => a != null && a.sender == b.sender && a.kind != 'info' && b.kind != 'info' && a.kind != 'call' && b.kind != 'call' && (a.ts - b.ts).abs() < 300000;
    final mine = m.sender == App.i.engine.uid;
    return Column(key: ValueKey(m.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (newDay)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text(dayLabel(m.ts), textAlign: TextAlign.center, style: Theme.of(c).textTheme.labelSmall!.copyWith(fontWeight: FontWeight.w500)),
        ),
      if (m.kind == 'info' || m.kind == 'call')
        _Line(m)
      else
        Bubble(
          m,
          mine: mine,
          first: newDay || !joins(older, m),
          last: !joins(newer, m) || (newer != null && dayLabel(newer.ts) != dayLabel(m.ts)),
          group: chat.isGroup,
          showStatus: mine && i == all.indexWhere((k) => k.sender == App.i.engine.uid && k.kind != 'call' && k.kind != 'info'),
          onMenu: () => _menu(c, m, mine),
          onReply: () => setState(() {
            _reply = m;
            _editing = null;
          }),
        ),
    ]);
  }

  Future<void> _menu(BuildContext c, Msg m, bool mine) async {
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
        const Pick(LucideIcons.eyeOff, 'Delete for me', 'hide'),
        if (mine) const Pick(LucideIcons.trash2, 'Delete for everyone', 'del', danger: true),
      ],
      header: (c) => Padding(
        padding: EdgeInsets.fromLTRB(isWide(c) ? 6 : 16, isWide(c) ? 2 : 0, isWide(c) ? 6 : 16, isWide(c) ? 6 : 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (final r in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
            InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => Navigator.pop(c, 'r$r'),
              child: Container(
                width: isWide(c) ? 36 : 48, height: isWide(c) ? 36 : 48, alignment: Alignment.center, //
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: m.reacts[e.uid] == r ? Tone.of(c).fill : null),
                child: Text(r, style: TextStyle(fontSize: isWide(c) ? 19 : 25)),
              ),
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
          await FilePicker.saveFile(fileName: m.body['name'] as String? ?? 'file', bytes: await e.fetchFile(m));
        case 'del':
          await e.deleteForEveryone(m.id);
        case 'hide':
          await e.deleteForMe(m.id);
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

class Bubble extends StatelessWidget {
  const Bubble(this.m, {super.key, required this.mine, required this.first, required this.last, required this.group, required this.showStatus, required this.onMenu, required this.onReply});
  final Msg m;
  final bool mine, first, last, group, showStatus;
  final VoidCallback onMenu, onReply;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = isWide(context);
    final fg = mine ? t.paper : t.ink;
    final deleted = m.kind == 'deleted', photo = m.isImage;
    const big = Radius.circular(16), small = Radius.circular(5);
    final width = MediaQuery.sizeOf(context).width;

    final bubble = GestureDetector(
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: Container(
        constraints: BoxConstraints(maxWidth: ((wide ? width - 320 : width) * .74).clamp(200, 520)),
        padding: photo ? const EdgeInsets.all(3) : const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: deleted ? null : (mine ? t.ink : t.fill),
          border: deleted ? Border.all(color: t.line) : null,
          // Messages sent together sit together: only the outer corners are round.
          borderRadius: BorderRadius.only(
            topLeft: mine || first ? big : small, bottomLeft: mine || last ? big : small, //
            topRight: !mine || first ? big : small, bottomRight: !mine || last ? big : small,
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (m.reply != null) Padding(padding: photo ? const EdgeInsets.fromLTRB(9, 6, 9, 0) : EdgeInsets.zero, child: _Quote(m.reply!, fg)),
          if (m.kind == 'file') photo ? Photo(m) : (m.isVoice ? VoiceNote(m, color: fg) : _FileRow(m, color: fg)),
          if (deleted)
            Text('Message deleted', style: x.bodyMedium!.copyWith(color: t.quiet))
          else if (m.text.isNotEmpty)
            Padding(
              padding: photo ? const EdgeInsets.fromLTRB(10, 7, 10, 5) : EdgeInsets.zero,
              child: Text(m.text, style: x.bodyLarge!.copyWith(color: fg, height: 1.4)),
            ),
        ]),
      ),
    );

    return Dismissible(
      key: ValueKey('s${m.id}'),
      direction: deleted || wide ? DismissDirection.none : DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: .15},
      confirmDismiss: (_) async {
        onReply();
        return false;
      },
      background: Align(alignment: Alignment.centerLeft, child: Icon(LucideIcons.reply, size: 20, color: t.quiet)),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: first ? 12 : 2),
        child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
          if (group && !mine && first)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 0, 6),
              child: Live(
                query: () => App.i.engine.peer(m.sender),
                builder: (_, p) => Row(mainAxisSize: MainAxisSize.min, children: [Avatar(p?.label ?? '', size: 22), const SizedBox(width: 8), Text(p?.label ?? '', style: x.labelMedium)]),
              ),
            ),
          if (wide && !deleted) _Hover(mine: mine, onReply: onReply, onMenu: onMenu, child: bubble) else bubble,
          if (m.reacts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 4, children: [
                for (final e in m.reacts.values.toSet())
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => App.i.engine.react(m.id, e),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: t.raised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: m.reacts[App.i.engine.uid] == e ? t.signal : t.line),
                      ),
                      child: Text(switch (m.reacts.values.where((v) => v == e).length) { 1 => e, final n => '$e $n' }, style: x.labelMedium),
                    ),
                  ),
              ]),
            ),
          if (last || showStatus)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 5, 2, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${m.edited ? 'Edited ' : ''}${clock(m.ts)}', style: x.labelSmall),
                if (mine && !deleted) Padding(padding: const EdgeInsets.only(left: 4), child: Tick(m.status)),
              ]),
            ),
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
  const _Quote(this.id, this.fg);
  final String id;
  final Color fg;
  @override
  Widget build(BuildContext context) => Live(
    query: () async {
      final m = await App.i.engine.message(id);
      return (m, m == null ? null : (m.sender == App.i.engine.uid ? 'You' : (await App.i.engine.peer(m.sender))?.label));
    },
    builder: (c, d) => Container(
      margin: const EdgeInsets.fromLTRB(0, 2, 0, 7),
      padding: const EdgeInsets.only(left: 9),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: fg.withValues(alpha: .45), width: 2))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (d.$2 != null) Text(d.$2!, style: Theme.of(c).textTheme.labelMedium!.copyWith(color: fg)),
        Text(d.$1?.summary ?? 'Message not available', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.bodySmall!.copyWith(color: fg.withValues(alpha: .75))),
      ]),
    ),
  );
}

/// Decrypted photos kept in memory while they are likely to be on screen.
final _cache = <String, Future<Uint8List>>{};
Future<Uint8List> _load(Msg m) {
  final f = _cache.remove(m.id) ?? App.i.engine.fetchFile(m);
  _cache[m.id] = f;
  if (_cache.length > 24) _cache.remove(_cache.keys.first);
  f.catchError((_) {
    _cache.remove(m.id);
    return Uint8List(0);
  });
  return f;
}

class Photo extends StatefulWidget {
  const Photo(this.m, {super.key});
  final Msg m;
  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  late Future<Uint8List> _f = _load(widget.m);
  @override
  Widget build(BuildContext context) {
    final b = widget.m.body, t = Tone.of(context);
    final w = (b['w'] as int? ?? 4).toDouble(), h = (b['h'] as int? ?? 3).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: AspectRatio(
          aspectRatio: (w / h).clamp(.5, 2.4),
          child: FutureBuilder(
            future: _f,
            builder: (c, s) {
              if (s.hasError) {
                return InkWell(
                  onTap: () => setState(() => _f = _load(widget.m)),
                  child: ColoredBox(color: t.line, child: Center(child: Padding(padding: const EdgeInsets.all(12), child: Text(explain(s.error!), textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodySmall)))),
                );
              }
              if (!s.hasData) return ColoredBox(color: t.line);
              return GestureDetector(
                onTap: () => go(c, _Viewer(s.data!)),
                child: Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: 1000, gaplessPlayback: true, semanticLabel: 'Photo', errorBuilder: (_, _, _) => ColoredBox(color: t.line, child: const Icon(LucideIcons.imageOff))),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Viewer extends StatelessWidget {
  const _Viewer(this.data);
  final Uint8List data;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
    body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(data))),
  );
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.m, {required this.color});
  final Msg m;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme;
    return InkWell(
      onTap: () => attempt(context, () async {
        await FilePicker.saveFile(fileName: m.body['name'] as String? ?? 'file', bytes: await App.i.engine.fetchFile(m));
      }),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 38, height: 38, //
          decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(9)),
          child: Icon(LucideIcons.fileText, color: color, size: 19),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.body['name'] as String? ?? 'File', maxLines: 2, overflow: TextOverflow.ellipsis, style: x.bodyMedium!.copyWith(color: color, fontWeight: FontWeight.w500)),
            Text('${fileSize(m.body['size'] as int? ?? 0)}${m.body['up'] == 1 ? ', uploading' : ''}', style: x.labelSmall!.copyWith(color: color.withValues(alpha: .7))),
          ]),
        ),
      ]),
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
  AudioPlayer? _p;
  Future<void> Function()? _done;
  Duration _pos = Duration.zero;
  bool _on = false;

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
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: _on ? 'Pause' : 'Play',
        style: IconButton.styleFrom(fixedSize: const Size.square(36), minimumSize: const Size.square(36), padding: EdgeInsets.zero, backgroundColor: widget.color.withValues(alpha: .12)),
        onPressed: () => attempt(context, _toggle),
        icon: Icon(_on ? LucideIcons.pause : LucideIcons.play, color: widget.color, size: 17),
      ),
      const SizedBox(width: 10),
      CustomPaint(size: const Size(132, 24), painter: _Wave(bars, done, widget.color)),
      const SizedBox(width: 10),
      Text(span(_on ? _pos.inSeconds : total), style: Theme.of(context).textTheme.labelMedium!.copyWith(color: widget.color, fontFeatures: const [ui.FontFeature.tabularFigures()])),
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
  static final _drafts = <String, String>{};
  late final _text = TextEditingController(text: _drafts[widget.chat.id]);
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
      if (widget.editing == null) _drafts[widget.chat.id] = _text.text;
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (widget.editing != old.editing) _text.text = widget.editing?.text ?? _drafts[widget.chat.id] ?? '';
    if (widget.editing != old.editing || (widget.reply != null && widget.reply != old.reply)) _focus.requestFocus();
  }

  @override
  void dispose() {
    _tick?.cancel();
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
    _drafts.remove(widget.chat.id);
    widget.onClear();
    await attempt(context, () => App.i.engine.sendText(widget.chat.id, s, reply: reply));
    widget.onSent();
  }

  Future<void> _sendBytes(Uint8List raw, String name, String mime) async {
    var data = raw;
    final extra = <String, dynamic>{};
    if (mime.startsWith('image/')) {
      data = stripPhotoMetadata(raw);
      try {
        final img = await decodeImageFromList(data);
        extra['w'] = img.width;
        extra['h'] = img.height;
        img.dispose();
      } catch (_) {
        mime = 'application/octet-stream'; // Not a picture we can show.
      }
    }
    await App.i.engine.sendFile(widget.chat.id, data, fileName: name, mime: mime, extra: extra, reply: widget.reply?.id);
    widget.onClear();
    widget.onSent();
  }

  Future<void> _attach() async {
    final pick = await pickOne(context, [
      const Pick(LucideIcons.image, 'Photo', 0),
      if (!kIsWeb) const Pick(LucideIcons.camera, 'Take a photo', 1),
      const Pick(LucideIcons.paperclip, 'File', 2),
    ]);
    if (pick == null || !mounted) return;
    await attempt(context, () async {
      if (pick == 2) {
        for (final f in await FilePicker.pickFiles()) {
          if ((await f.length() ?? 0) > 100 << 20) throw const FormatException('Files can be up to 100 MB.');
          await _sendBytes(await f.readAsBytes(), f.name, _mimeOf(f.name));
        }
      } else {
        final f = await ImagePicker().pickImage(source: pick == 1 ? ImageSource.camera : ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false);
        if (f != null) await _sendBytes(await f.readAsBytes(), f.name, f.mimeType ?? _mimeOf(f.name));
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
              border: Border.all(color: _focus.hasFocus ? t.quiet.withValues(alpha: .65) : t.line),
              boxShadow: [BoxShadow(color: Color(t.dark ? 0x40000000 : 0x0D16181D), blurRadius: 10, offset: const Offset(0, 3))],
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
