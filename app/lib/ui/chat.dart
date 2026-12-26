import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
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
        final hues = Hue.among([for (final m in g?.members ?? const []) if (m.uid != App.i.engine.uid) m.uid]);
        final canCall = g == null ? chat.peer!.state == 'contact' : g.has(App.i.engine.uid) && g.members.length <= Calls.maxPeople && g.members.length > 1;
        final sub = g != null
            ? '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}'
            : chat.peer!.verified
            ? 'Verified'
            : null;
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.pane,
            toolbarHeight: 68,
            titleSpacing: widget.pane ? 14 : 0,
            title: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => go(c, Details(widget.id)),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Avatar(chat.title, id: chat.id, size: 42, group: chat.isGroup),
                  const SizedBox(width: 12),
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
                IconButton(tooltip: 'Voice call', onPressed: () => _call(false), icon: const Icon(Icons.call_rounded)),
                IconButton(tooltip: 'Video call', onPressed: () => _call(true), icon: const Icon(Icons.videocam_rounded)),
              ],
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            child: Column(children: [
              Expanded(
                child: ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  itemCount: msgs.length,
                  itemBuilder: (c, i) => _item(c, chat, msgs, i, hues),
                ),
              ),
              _bottom(c, chat, t, x),
            ]),
          ),
        );
      },
    );
  }

  Widget _bottom(BuildContext c, Chat chat, Tone t, TextTheme x) {
    Widget note(String s) => Container(
      width: double.infinity, margin: const EdgeInsets.all(12), padding: const EdgeInsets.all(18), //
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(28)),
      child: Text(s, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
    );
    if (chat.group != null && !chat.group!.has(App.i.engine.uid)) return note('You are no longer in this group.');
    if (chat.peer?.state == 'blocked') return note('You blocked this person.');
    if (chat.peer?.state == 'in' || chat.peer?.state == 'known') {
      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(32)),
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

  Widget _item(BuildContext c, Chat chat, List<Msg> all, int i, Map<String, Hue> hues) {
    final m = all[i];
    final older = i + 1 < all.length ? all[i + 1] : null, newer = i > 0 ? all[i - 1] : null;
    final newDay = older == null || dayLabel(older.ts) != dayLabel(m.ts);
    bool joins(Msg? a, Msg b) => a != null && a.sender == b.sender && a.kind != 'info' && b.kind != 'info' && a.kind != 'call' && b.kind != 'call' && (a.ts - b.ts).abs() < 300000;
    final mine = m.sender == App.i.engine.uid;
    return Column(key: ValueKey(m.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (newDay)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 22),
          child: Text(dayLabel(m.ts), textAlign: TextAlign.center, style: Theme.of(c).textTheme.labelSmall),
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
          hue: hues[m.sender] ?? Hue.of(m.sender),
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
    final pick = await showModalBottomSheet<String>(
      context: c,
      constraints: const BoxConstraints(maxWidth: 480),
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final r in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
                InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => Navigator.pop(c, 'r$r'),
                  child: Container(
                    width: 48, height: 48, alignment: Alignment.center, //
                    decoration: BoxDecoration(borderRadius: leaf(48), color: m.reacts[e.uid] == r ? Tone.of(c).line : Tone.of(c).surface),
                    child: Text(r, style: const TextStyle(fontSize: 25)),
                  ),
                ),
            ]),
          ),
          for (final (id, icon, label) in [
            ('reply', Icons.reply_rounded, 'Reply'),
            if (m.text.isNotEmpty) ('copy', Icons.copy_rounded, 'Copy text'),
            if (m.kind == 'file') ('save', Icons.download_rounded, 'Save to device'),
            if (mine && m.kind == 'text') ('edit', Icons.edit_rounded, 'Edit'),
            if (mine) ('del', Icons.delete_rounded, 'Delete for everyone'),
            ('hide', Icons.visibility_off_rounded, 'Delete for me'),
          ])
            ListTile(leading: Icon(icon, size: 22), title: Text(label), onTap: () => Navigator.pop(c, id)),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 24),
      child: Text(s, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelSmall),
    );
  }
}

class Bubble extends StatelessWidget {
  const Bubble(this.m, {super.key, required this.mine, required this.first, required this.last, required this.group, required this.showStatus, required this.hue, required this.onMenu, required this.onReply});
  final Msg m;
  final bool mine, first, last, group, showStatus;
  final Hue hue;
  final VoidCallback onMenu, onReply;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final fg = mine ? t.onMine : hue.on(t);
    final deleted = m.kind == 'deleted';
    const big = Radius.circular(22), tip = Radius.circular(5);
    final photo = m.isImage;
    final width = MediaQuery.sizeOf(context).width;
    final max = (width >= 840 ? width - 340 : width) * .76;

    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (m.reply != null) _Quote(m.reply!, fg),
      if (m.kind == 'file') photo ? Photo(m) : (m.isVoice ? VoiceNote(m, color: fg) : _FileRow(m, color: fg)),
      if (deleted)
        Text('Message deleted', style: x.bodyMedium!.copyWith(color: t.quiet, fontStyle: FontStyle.italic))
      else if (m.text.isNotEmpty)
        Padding(
          padding: photo ? const EdgeInsets.fromLTRB(10, 7, 10, 5) : EdgeInsets.zero,
          child: Text(m.text, style: x.bodyLarge!.copyWith(color: fg, height: 1.35)),
        ),
    ]);

    return Dismissible(
      key: ValueKey('s${m.id}'),
      direction: deleted ? DismissDirection.none : DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: .15},
      confirmDismiss: (_) async {
        onReply();
        return false;
      },
      background: Align(alignment: Alignment.centerLeft, child: Icon(Icons.reply_rounded, color: t.quiet)),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: first ? 14 : 3),
        child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
          if (group && !mine && first)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 0, 3),
              child: Live(query: () => App.i.engine.peer(m.sender), builder: (_, p) => Text(p?.label ?? '', style: x.labelMedium!.copyWith(color: t.dark ? hue.pale : hue.deep, fontWeight: FontWeight.w600))),
            ),
          GestureDetector(
            onLongPress: onMenu,
            onSecondaryTap: onMenu,
            child: Container(
              constraints: BoxConstraints(maxWidth: max.clamp(200, 560)),
              padding: photo ? const EdgeInsets.all(4) : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: deleted ? null : (mine ? t.mine : hue.fill(t)),
                border: deleted ? Border.all(color: t.line) : null,
                borderRadius: BorderRadius.only(
                  topLeft: big, topRight: big, // The square corner marks the end of a turn.
                  bottomLeft: !mine && last ? tip : big, bottomRight: mine && last ? tip : big,
                ),
              ),
              child: content,
            ),
          ),
          if (m.reacts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 4, children: [
                for (final e in m.reacts.values.toSet())
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => App.i.engine.react(m.id, e),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: m.reacts[App.i.engine.uid] == e ? t.line : t.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(switch (m.reacts.values.where((v) => v == e).length) { 1 => e, final n => '$e $n' }, style: const TextStyle(fontSize: 14)),
                    ),
                  ),
              ]),
            ),
          if (last || showStatus)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Text('${showStatus && !deleted ? '${const ['Waiting', 'Sent', 'Delivered', 'Read'][m.status]} ' : ''}${clock(m.ts)}${m.edited ? ', edited' : ''}', style: x.labelSmall),
            ),
        ]),
      ),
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
      borderRadius: BorderRadius.circular(18),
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
                child: Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: 1000, gaplessPlayback: true, semanticLabel: 'Photo', errorBuilder: (_, _, _) => ColoredBox(color: t.line, child: const Icon(Icons.broken_image_rounded))),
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
        Icon(Icons.description_rounded, color: color, size: 28),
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
        visualDensity: VisualDensity.compact,
        onPressed: () => attempt(context, _toggle),
        icon: Icon(_on ? Icons.pause_rounded : Icons.play_arrow_rounded, color: widget.color, size: 32),
      ),
      CustomPaint(size: const Size(132, 30), painter: _Wave(bars, done, widget.color)),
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
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset((i + .5) * w, s.height / 2), width: 2.6, height: h), const Radius.circular(1.3)),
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
    final pick = await chooseOne(context, [
      (Icons.image_rounded, 'Photo', 0),
      if (!kIsWeb) (Icons.photo_camera_rounded, 'Take a photo', 1),
      (Icons.description_rounded, 'File', 2),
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
    Widget round(String tip, IconData i, VoidCallback f, {bool solid = false}) => Tooltip(
      message: tip,
      child: Material(
        color: solid ? t.brand : Colors.transparent,
        borderRadius: leaf(48, square: const {Corner.bottomRight}),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: f, child: SizedBox.square(dimension: 48, child: Icon(i, size: 24, color: solid ? t.onBrand : t.quiet))),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(30)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (ctx != null)
              Padding(
                padding: const EdgeInsets.only(left: 14),
                child: Row(children: [
                  Icon(widget.editing != null ? Icons.edit_rounded : Icons.reply_rounded, size: 18, color: t.brand),
                  const SizedBox(width: 10),
                  Expanded(child: Text(ctx.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium)),
                  IconButton(tooltip: 'Cancel', visualDensity: VisualDensity.compact, onPressed: widget.onClear, icon: Icon(Icons.close_rounded, size: 20, color: t.quiet)),
                ]),
              ),
            if (_recStart != null)
              Row(children: [
                round('Discard recording', Icons.delete_rounded, () => _stopRecording(send: false)),
                Text(span(DateTime.now().difference(_recStart!).inSeconds), semanticsLabel: 'Recording', style: x.labelLarge!.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()])),
                const SizedBox(width: 14),
                Expanded(child: SizedBox(height: 30, child: CustomPaint(painter: _Wave(_wave.length < 30 ? [...List.filled(30 - _wave.length, 0), ..._wave] : _wave.sublist(_wave.length - 30), 1, t.brand)))),
                const SizedBox(width: 14),
                round('Send voice message', Icons.arrow_upward_rounded, () => _stopRecording(send: true), solid: true),
              ])
            else
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                round('Attach', Icons.add_rounded, _attach),
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 6,
                    maxLength: 16000,
                    textCapitalization: TextCapitalization.sentences,
                    // The whole bar is the field, so it carries no outline of its own.
                    decoration: const InputDecoration(
                      hintText: 'Message', counterText: '', isDense: true, filled: false, border: InputBorder.none, focusedBorder: InputBorder.none, //
                      constraints: BoxConstraints(minHeight: 48), contentPadding: EdgeInsets.fromLTRB(6, 13, 6, 13),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                has || widget.editing != null
                    ? round(widget.editing != null ? 'Save' : 'Send', widget.editing != null ? Icons.check_rounded : Icons.arrow_upward_rounded, _send, solid: true)
                    : round('Record voice message', Icons.mic_rounded, _record),
              ]),
          ]),
        ),
      ),
    );
  }
}
