import 'dart:async';
import 'dart:math' show max;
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
import '../core/crypto.dart' show newId;
import '../core/emoji.dart';
import '../core/games.dart' show Luck, effects;
import '../core/marks.dart' show cleanLinks, plainOf;
import '../core/models.dart';
import '../core/photo.dart';
import '../platform/platform.dart';
import 'ask.dart';
import 'appearance.dart' show ChatBackdrop, ChatLookPage, Looked;
import 'calls.dart';
import 'costs.dart';
import 'details.dart';
import 'draw.dart';
import 'effects.dart';
import 'emoji.dart';
import 'face.dart';
import 'games.dart';
import 'glass.dart';
import 'guess.dart';
import 'hands.dart';
import 'person.dart';
import 'safe.dart';
import 'phrases.dart';
import 'home.dart';
import 'keep.dart';
import 'list.dart';
import 'lock.dart';
import 'message.dart';
import 'numbers.dart';
import 'photo.dart';
import 'pictures.dart';
import 'plan.dart';
import 'play.dart';
import 'poll.dart';
import 'shortcuts.dart' show hasKeyboard;
import 'starred.dart';
import 'retouch.dart';
import 'theme.dart';
import 'touch.dart';
import 'typing.dart';
import 'widgets.dart';
import 'words.dart';

export 'home.dart' show openChat;

/// All that a chat's page shows.
typedef _Page = (Chat?, List<Msg>, Peer?, Map<String, String>, Map<String, Msg>, Msg?);

Future<_Page> _look(String id, int limit, {List<Msg> had = const []}) async {
  final e = App.i.engine, k = await e.chat(id), p = k?.peer;
  final msgs = await e.messages(id, limit: limit, had: had);
  // Read together here, so that messages need no queries of their own.
  final names = k == null ? const <String, String>{} : await e.namesIn(k, msgs);
  return (k, msgs, p == null ? null : await e.namesake(p.uid, p.label), names, await e.quotes(msgs), k?.top == null ? null : await e.message(k!.top!));
}

/// The same page with older messages below those it has.
Future<_Page> _further(_Page d, int limit) async {
  final e = App.i.engine, k = d.$1!, had = d.$2, ids = {for (final m in had) m.id};
  // Something may have arrived meanwhile and moved the rest. All is read again
  // then anyway, but nothing may be here twice until it is.
  final more = [for (final m in await e.messages(k.id, limit: limit - had.length, skip: had.length)) if (!ids.contains(m.id)) m];
  final names = await e.namesIn(k, more), quotes = await e.quotes(more);
  return (k, [...had, ...more], d.$3, names.keys.every(d.$4.containsKey) ? d.$4 : {...d.$4, ...names}, quotes.isEmpty ? d.$5 : {...d.$5, ...quotes}, d.$6);
}

/// Reads a chat as soon as a finger lands on it, so that its page opens with
/// everything in place. Holds one chat, and only for a moment.
abstract final class _Early {
  static String? _id;
  static (_Page, String?)? _got;
  static Timer? _drop;

  static void read(String id) {
    if (_id == id) return;
    _clear();
    _id = id;
    _drop = Timer(const Duration(seconds: 1), _clear);
    () async {
      try {
        final got = (await _look(id, _some), await App.i.engine.firstUnread(id));
        if (_id == id) _got = got;
      } catch (_) {} // The page reads it again anyway.
    }();
  }

  static (_Page, String?)? take(String id) {
    final got = _id == id ? _got : null;
    _clear();
    return got;
  }

  static void _clear() {
    _drop?.cancel();
    _id = _got = _drop = null;
  }
}

/// How many messages a chat opens with.
const _some = 60;

void readEarly(String id) => _Early.read(id);

class ChatScreen extends StatelessWidget {
  const ChatScreen(this.id, {super.key, this.at, this.pane = false});
  final String id;

  /// A message to go to when the chat opens.
  final String? at;
  final bool pane;
  @override
  Widget build(BuildContext context) => Shut(id, alone: !pane, child: Looked(id, child: _Chat(id, at: at, pane: pane)));
}

class _Chat extends StatefulWidget {
  const _Chat(this.id, {this.at, required this.pane});
  final String id;
  final String? at;
  final bool pane;
  @override
  State<_Chat> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<_Chat> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  int _limit = _some;

  /// The chat and its messages as they were last read. For what is tapped, as
  /// the parts of this page are only built again when they look different.
  late Chat _now;
  List<Msg> _all = const [];
  _Page? _page;

  /// Whether something has changed since [_page] was read.
  bool _behind = false;

  Future<_Page> _ask() async {
    final had = _page, n = _limit, further = !_behind && had?.$1 != null && n > had!.$2.length;
    _behind = false;
    _asking = true;
    try {
      // Going far back only adds to what is here.
      return _page = further ? await _further(had, n) : await _look(widget.id, n, had: had?.$2 ?? const []);
    } finally {
      _asking = false;
    }
  }

  /// Counts up when older messages were added below the others. Only the list
  /// hears of it: building the whole page again would show as a hitch, as this
  /// happens in the middle of scrolling.
  final _grown = ValueNotifier(0);
  bool _asking = false, _growing = false;

  /// A new value has the page read again, with another [_limit].
  int _reads = 0;

  Future<void> _grow() async {
    final had = _page;
    if (_growing || _asking || _behind || had?.$1 == null) return;
    _growing = true;
    try {
      final n = had!.$2.length + _some;
      final d = await _further(had, n);
      // What was read meanwhile counts. Scrolling on asks for more again.
      if (!mounted || _asking || !identical(_page, had)) return;
      _page = d;
      _limit = n;
      _grown.value++;
    } catch (e) {
      debugPrint('older: $e'); // The database closes while signing out.
    } finally {
      _growing = false;
    }
  }

  /// The messages of [_page] as the list shows them, worked out once.
  (_Page, List<Msg>, Map<String, List<Msg>>, Map<String, int>, String?)? _laid;
  (List<Msg>, Map<String, List<Msg>>, Map<String, int>, String?) _lay(_Page d) {
    if (_laid case (final of, final msgs, final sets, final places, final latest) when identical(of, d)) return (msgs, sets, places, latest);
    final (msgs, sets) = _albums(d.$2);
    final places = {for (final (i, m) in msgs.indexed) _keyOf(m, sets): i};
    final latest = msgs.where((k) => k.sender == App.i.engine.uid && k.kind != 'call' && k.kind != 'info').firstOrNull?.id;
    _laid = (d, msgs, sets, places, latest);
    _all = msgs;
    return (msgs, sets, places, latest);
  }

  /// Whether the list is on its way to a certain message.
  bool _finding = false;
  Msg? _reply, _editing;

  /// The messages chosen to do something with, or null when not choosing.
  Set<String>? _picked;

  void _toggle(List<Msg> all) => setState(() {
    final p = _picked ??= {}, ids = [for (final m in all) m.id];
    p.containsAll(ids) ? p.removeAll(ids) : p.addAll(ids);
    if (p.isEmpty) _picked = null;
  });

  PreferredSizeWidget _choosing(BuildContext c, Chat chat, List<Msg> every, Map<String, String> names) {
    final t = Tone.of(c), e = App.i.engine;
    // Oldest first, as they read.
    final all = [for (final m in every.reversed) if (_picked!.contains(m.id)) m];
    void done() => mounted ? setState(() => _picked = null) : null;
    final texts = [for (final m in all) if (m.text.isNotEmpty) m], mixed = {for (final m in texts) m.sender}.length > 1;
    final star = all.any((m) => !m.starred);
    return glassBar([Expanded(child: Glass(child: Padding(padding: const EdgeInsets.symmetric(horizontal: s4), child: Row(children: [
        Tool('Cancel', LucideIcons.x, done, color: t.ink),
        const SizedBox(width: s8),
        Expanded(child: Semantics(liveRegion: true, child: Text('${all.length} selected', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.titleMedium))),
        if (texts.isNotEmpty)
          Tool('Copy', LucideIcons.copy, () {
            copyText(c, [for (final m in texts) mixed ? '${m.sender == e.uid ? e.name : names[m.sender] ?? ''}: ${m.text}' : m.text].join('\n'), 'Copied');
            done();
          }, color: t.ink),
        Tool(star ? 'Star' : 'Remove star', star ? LucideIcons.star : LucideIcons.starOff, () async {
          if (await attempt(c, () => e.setStarred([for (final m in all) m.id], star))) done();
        }, color: t.ink),
        if (all.every(_canForward))
          Tool('Forward', LucideIcons.forward, () async {
            await go(c, ForwardTo(all));
            done();
          }, color: t.ink),
        Tool('Delete', LucideIcons.trash2, () async {
          final ours = all.every((m) => m.sender == e.uid);
          final v = chat.isNotes
              ? (await confirm(c, title: 'Delete ${all.length == 1 ? 'this message' : 'these ${all.length} messages'}?', body: 'Gone from all your devices.', action: 'Delete') ? 1 : null)
              : await pickOne<int>(c, [const Pick(LucideIcons.eyeOff, 'Delete for me', 0), if (ours) const Pick(LucideIcons.trash2, 'Delete for everyone', 1, danger: true)]);
          if (v == null || !c.mounted) return;
          await attempt(c, () async {
            for (final m in all) {
              await (v == 1 ? e.deleteForEveryone(m.id) : e.deleteForMe(m.id));
            }
          });
          done();
        }, color: t.ink),
    ]))))]);
  }

  static bool _canForward(Msg m) => !m.once && !m.sealed && (m.kind == 'text' || m.kind == 'face' || m.kind == 'card' || m.kind == 'file' && m.body['blob'] != null);

  /// While choosing, a message is one big button with a mark in front.
  Widget _choice(BuildContext c, Msg m, List<Msg> all, Widget child) {
    final t = Tone.of(c), on = all.every((p) => _picked!.contains(p.id));
    return Semantics(
      container: true, checked: on, label: m.summary, excludeSemantics: true, onTap: () => _toggle(all), //
      child: GestureDetector(
        behavior: HitTestBehavior.opaque, onTap: () => _toggle(all), //
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 120), width: s24, height: s24, margin: const EdgeInsets.only(right: s12), //
            decoration: BoxDecoration(color: on ? t.main : t.paper, shape: BoxShape.circle, border: Border.all(color: on ? t.main : t.quiet.withValues(alpha: .6), width: 1.4)),
            child: on ? Icon(LucideIcons.check, size: i16, color: t.onMain) : null,
          ),
          Expanded(child: IgnorePointer(child: child)),
        ]),
      ),
    );
  }
  late final StreamSubscription _sub;
  static _ChatScreenState? _current;

  /// Where the unread part began when the chat was opened.
  String? _firstNew;
  (_Page, String?)? _first;
  bool _ready = false;

  /// Whether the messages were looked at while some could still be unread.
  bool _seen = false;

  /// When the reader scrolled away from the newest message, if they did.
  final _away = ValueNotifier<int?>(null);
  final _targetKey = GlobalKey();

  /// Messages already on screen, and those that came after, which slide in.
  final _known = <String>{};
  Set<String> _fresh = const {};

  /// The newest message, when it had not been read before opening the chat.
  String? _new;
  final _shake = GlobalKey<ShakeState>();
  int _shaken = 0;

  /// Plays what a message was sent with. [asked] is somebody tapping for it.
  void _effect(Msg m, {bool asked = false}) {
    final fx = m.fx;
    if (fx == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final s = WidgetsBinding.instance.lifecycleState, at = DateTime.now().millisecondsSinceEpoch;
        if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true) || s != null && s != AppLifecycleState.resumed) return;
        if (fx != 'nudge') return celebrate(context, fx);
        // However many of them somebody sends.
        if (at - _shaken < (asked ? 700 : 8000)) return;
        _shaken = at;
        _shake.currentState?.go();
      })
      ..ensureVisualUpdate();
  }

  void _note(List<Msg> msgs) {
    if (!_seen) {
      _seen = true;
      scheduleMicrotask(_read);
    }
    final first = _known.isEmpty;
    final fresh = [for (final m in msgs.take(3)) if (!_known.contains(m.id)) m.id];
    if (first) {
      // What came while we were away plays once the chat is opened.
      final m = msgs.firstOrNull;
      if (m != null && m.status == 0 && m.sender != App.i.engine.uid) {
        _effect(m);
        _new = m.id;
        Timer(const Duration(milliseconds: 250), () => _new = null);
      }
    } else if (msgs.firstOrNull case final m? when fresh.contains(m.id)) {
      _effect(m);
    }
    if (!first && fresh.isNotEmpty) {
      _fresh = fresh.toSet();
      // Scrolling back to it later must not play it again.
      Timer(const Duration(milliseconds: 250), () => _fresh = const {});
    }
    _known.addAll([for (final m in msgs) m.id]);
  }

  /// Photos sent together, and deleted messages in a row, by the newest of each.
  /// The others leave [all].
  static (List<Msg>, Map<String, List<Msg>>) _albums(List<Msg> all) {
    final by = <String, List<Msg>>{};
    for (final m in all.reversed) {
      if (m.album != null) (by['${m.sender}${m.album}'] ??= []).add(m);
    }
    for (var i = all.length - 1, run = ''; i >= 0; i--) {
      final m = all[i];
      if (m.kind != 'deleted') continue;
      if (i + 1 == all.length || all[i + 1].kind != 'deleted' || all[i + 1].sender != m.sender) run = m.id;
      (by[run] ??= []).add(m);
    }
    by.removeWhere((_, v) => v.length < 2);
    if (by.isEmpty) return (all, const {});
    final sets = {for (final v in by.values) v.last.id: v}, hidden = {for (final v in by.values) for (final m in v.take(v.length - 1)) m.id};
    return ([for (final m in all) if (!hidden.contains(m.id)) m], sets);
  }

  /// An album keeps its place on the page while more of its photos arrive.
  static String _keyOf(Msg m, Map<String, List<Msg>> sets) => sets[m.id]?.first.id ?? m.id;
  String? _target, _lit;

  /// Loads and scrolls to a message however far back it is.
  Future<void> _jump(String id) async {
    final m = await App.i.engine.message(id);
    if (m == null || m.chat != widget.id) return mounted ? toast(context, 'That message is no longer here.') : null;
    final n = await App.i.engine.newerThan(m);
    if (!mounted) return;
    setState(() {
      if (_limit < n + 40) _limit = n + 40;
      if (_limit > (_page?.$2.length ?? 0)) _reads++;
      _target = id;
    });
    _finding = true;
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
    _finding = false;
    if (!mounted) return;
    setState(() => _lit = id);
    Timer(const Duration(milliseconds: 1300), () => mounted ? setState(() => _lit = null) : null);
  }

  /// Messages now built, to tell which day is at the top of the view.
  final _built = <_StampState>{};
  final _day = ValueNotifier<int?>(null);
  final _view = GlobalKey();

  /// How much of the view is behind the bar.
  double _top = 0;
  Timer? _dayOff;
  int _looked = 0;

  void _showDay() {
    final at = DateTime.now().millisecondsSinceEpoch;
    // A few times a second is plenty, and costs nothing while still.
    if (at - _looked < 90) return;
    _looked = at;
    // Once things have moved.
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _scroll.hasClients ? _findDay() : null);
  }

  void _findDay() {
    final view = _view.currentContext?.findRenderObject();
    if (view is! RenderBox || _scroll.offset < 40) return _day.value = null;
    (double, int)? top;
    for (final s in _built) {
      final b = s.context.findRenderObject();
      if (b is! RenderBox || !b.attached || !b.hasSize) continue;
      final y = b.localToGlobal(Offset(0, b.size.height), ancestor: view).dy, from = y - b.size.height;
      // The day's own line is there already.
      if (s.widget.first && from > _top - 36 && from < _top + 44) return _day.value = null;
      if (y > _top + 24 && (top == null || y < top.$1)) top = (y, s.widget.ts);
    }
    if (top == null) return;
    if (_day.value == null || dayLabel(_day.value!) != dayLabel(top.$2)) _day.value = top.$2;
    _dayOff?.cancel();
    _dayOff = Timer(const Duration(milliseconds: 1600), () => _day.value = null);
  }

  Future<void> _pickDay(int shown) async {
    _dayOff?.cancel();
    final e = App.i.engine, first = await e.firstFrom(widget.id, 0);
    if (first == null || !mounted) return;
    DateTime day(int ts) => DateUtils.dateOnly(DateTime.fromMillisecondsSinceEpoch(ts));
    final now = DateUtils.dateOnly(DateTime.now()), from = day(first.ts).isAfter(now) ? now : day(first.ts), at = day(shown);
    final d = await showDatePicker(context: context, firstDate: from, lastDate: now, initialDate: at.isBefore(from) ? from : (at.isAfter(now) ? now : at), helpText: 'Go to a day', initialEntryMode: DatePickerEntryMode.calendarOnly);
    _day.value = null;
    if (d == null) return;
    final m = await e.firstFrom(widget.id, d.millisecondsSinceEpoch);
    if (m != null && mounted) await _jump(m.id);
  }

  /// The arrow up key in an empty field.
  Future<void> _editLast() async {
    final all = await App.i.engine.messages(widget.id, limit: 40);
    final m = all.where((m) => m.sender == App.i.engine.uid && m.kind == 'text' && !m.sealed).firstOrNull;
    if (m == null || !mounted) return;
    setState(() {
      _editing = m;
      _reply = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _current = this;
    WidgetsBinding.instance.addObserver(this);
    App.i.openChat = widget.id;
    Notices.clear(widget.id);
    // Before the page hears of it, which then asks again.
    _sub = App.i.engine.changes.listen((_) {
      _behind = true;
      _read();
    });
    _first = _Early.take(widget.id);
    _page = _first?.$1;
    if (_first case (_, final v)?) {
      _firstNew = v;
      _ready = true;
    } else {
      // Noted before reading marks it all as read.
      App.i.engine.firstUnread(widget.id).then((v) {
        _firstNew = v;
        _ready = true;
        _read();
      });
    }
    if (widget.at != null) WidgetsBinding.instance.addPostFrameCallback((_) => _jump(widget.at!));
    _scroll.addListener(() {
      _showDay();
      final up = _scroll.offset > 320;
      final got = _page?.$2.length ?? 0;
      if (up != (_away.value != null)) {
        _away.value = up ? DateTime.now().millisecondsSinceEpoch : null;
        // Back at the newest, there is no need to keep reading the old ones the
        // next time something changes. Unless they are looked at again by then.
        if (!_finding) _limit = up ? max(_limit, got) : _some;
      }
      // Fewer than asked for means that these are all.
      if (got >= _limit && _scroll.position.extentAfter < 1500 && _scroll.position.maxScrollExtent > 0) unawaited(_grow());
    });
  }

  // When the window grows, as a tablet is turned or a phone unfolded, the chat
  // moves beside the list. What was typed is kept as a draft.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.pane || !isWide(context) || HomeState.current == null || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isWide(context) && _editing == null && _reply == null && !_ComposerState.recording) openChat(context, widget.id);
    });
  }

  void _read() {
    if (!_ready || !_seen || !mounted) return;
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
    _dayOff?.cancel();
    _day.dispose();
    _away.dispose();
    _grown.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    return Live(
      id: _reads,
      parts: (d) => [d.$1, d.$2, d.$3, d.$4, d.$5, d.$6],
      first: _first?.$1,
      empty: const Scaffold(),
      query: _ask,
      builder: (c, d) {
        // Older messages may have been added since this was asked for.
        final page = _page ?? d;
        final (chat, every, twin, names, _, top) = page;
        if (chat == null) return const Scaffold();
        final msgs = _lay(page).$1;
        _now = chat;
        _note(msgs);
        // Something chosen may have been deleted meanwhile.
        if (_picked != null && !every.any((m) => _picked!.contains(m.id) && m.kind != 'deleted')) _picked = null;
        final g = chat.group;
        final canCall = canRing(chat);
        final usual = g != null
            ? '${g.members.length} ${g.members.length == 1 ? 'member' : 'members'}'
            : chat.isNotes
            ? 'Only on your own devices'
            : twin != null
            ? 'You have another ${twin.label}'
            : chat.peer!.verified
            ? (chat.peer!.about.isEmpty ? 'Verified' : chat.peer!.about)
            : chat.peer!.about.isEmpty
            ? null
            : chat.peer!.about;
        final pinned = top != null && top.chat == chat.id && top.kind != 'deleted' ? top : null;
        // As tall as its one line of text, which people can make larger.
        final pin = pinned == null ? 0.0 : max(reach, MediaQuery.textScalerOf(c).scale(20) + s24) + s8;
        final list = ValueListenableBuilder(valueListenable: _grown, builder: (_, _, _) {
          final now = _page ?? page;
          final (msgs, sets, places, latest) = _lay(now);
          return SliverList.builder(
            itemCount: msgs.length,
            // Keeps a playing voice message going when a new one arrives.
            findChildIndexCallback: (k) => places[(k as ValueKey<String>).value],
            itemBuilder: (c, i) => _item(chat, msgs, sets, now.$4, now.$5, i, latest),
          );
        });
        return PopScope(canPop: _picked == null, onPopInvokedWithResult: (done, _) => done ? null : setState(() => _picked = null), child: BackdropGroup(child: Scaffold(
          // Messages run behind the glass, and behind the keyboard, so the page
          // keeps its size while that opens.
          extendBody: true, extendBodyBehindAppBar: true, resizeToAvoidBottomInset: false,
          appBar: _picked != null ? _choosing(c, chat, every, names) : PreferredSize(preferredSize: const Size.fromHeight(60), child: Kept(on: [chat.lasting, usual, names, canCall, wide, msgs.isNotEmpty, App.i.engine.closeBy.contains(chat.id)], builder: (c) {
            final t = Tone.of(c), x = Theme.of(c).textTheme;
            return glassBar([
            if (!widget.pane && Navigator.canPop(c)) ...[
              Glass(child: Tool('Back', LucideIcons.arrowLeft, () => Navigator.maybePop(c), size: reach, color: t.ink)),
              const SizedBox(width: s8),
            ],
            Expanded(child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: SizedBox(height: reach, child: Glass(child: Semantics(container: true, button: true, child: InkWell(
              onTap: () => widget.pane && (HomeState.current?.toggleInfo() ?? false) ? null : go(c, Details(widget.id, first: _now)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(s4, 0, s16, 0),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  FaceHero(chat, size: reach - s8, on: !widget.pane),
                  const SizedBox(width: s8),
                  Flexible(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge!.copyWith(fontWeight: FontWeight.w600)),
                      Typing(chat.id, builder: (_, who) {
                        if (who.isNotEmpty) return Text('${typingText(who, names, group: chat.isGroup)}…', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: t.signal));
                        final sub = App.i.engine.closeBy.contains(chat.id) ? 'Near you' : usual;
                        if (sub == null && chat.timer == 0) return const SizedBox.shrink();
                        // Darker than usual, as anything may be behind it.
                        return Text([?sub, if (chat.timer > 0) 'disappearing messages'].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall!.copyWith(color: Color.lerp(t.quiet, t.ink, .35)));
                      }),
                    ]),
                  ),
                ]),
              ),
            )))))),
            const SizedBox(width: s8),
            toolGroup(c, [
              if (canCall) ...[
                Tool('Voice call', LucideIcons.phone, () => ring(c, chat.id, video: false), color: t.ink),
                Tool('Video call', LucideIcons.video, () => ring(c, chat.id, video: true), color: t.ink),
              ],
              if (chat.isNotes) Tool('Call me about something', LucideIcons.phoneIncoming, () => callMe(c, chat.id), color: t.ink),
              if (wide && msgs.isNotEmpty) Tool('Search this chat', LucideIcons.search, () => openCommands(c, within: _now), color: t.ink),
              Tool('More', LucideIcons.ellipsisVertical, () => _more(c, _now, _all), color: t.ink),
            ]),
          ]);
          })),
          bottomNavigationBar: _AboveKeys(child: Kept(on: [chat.lasting, names, _reply, _editing, _picked != null], builder: (c) => Column(mainAxisSize: MainAxisSize.min, children: [
            _TypingLine(chat, names, margin: _margin(c)),
            Resize(child: TouchHint(chat)),
            Padding(padding: EdgeInsets.symmetric(horizontal: _margin(c) - s16), child: _resting(_bottom(c, chat, Tone.of(c), Theme.of(c).textTheme))),
          ]))),
          body: SafeArea(
            top: false, bottom: false,
            child: _DropArea(child: Shake(key: _shake, child: ChatBackdrop(chat: chat.id, child: Stack(key: _view, children: [
              if (msgs.isEmpty)
                Positioned.fill(child: Builder(builder: (c) => Padding(padding: MediaQuery.paddingOf(c), child: _Fresh(chat))))
              else
                CustomScrollView(controller: _scroll, reverse: true, slivers: [_Clear(side: _margin(c), above: pin, sliver: list)]),
              // Everything over the messages, in the part that is not covered.
              Positioned.fill(child: Builder(builder: (c) {
                final p = MediaQuery.paddingOf(c);
                _top = p.top + pin;
                return Stack(children: [
                  EdgeFade(height: p.top + pin + 10, firm: MediaQuery.viewPaddingOf(c).top),
                  EdgeFade(height: p.bottom + 6, bottom: true),
                  if (pinned != null)
                    Positioned(
                      top: p.top, left: _margin(c), right: _margin(c), height: pin - s8, //
                      child: _OnTop(pinned, onTap: () => _jump(pinned.id), onRemove: _writable(chat) ? () => attempt(c, () => App.i.engine.keepOnTop(chat.id, null)) : null),
                    ),
                  Positioned(top: p.top + pin + s8, left: 0, right: 0, child: Center(child: _DayPill(_day, _pickDay))),
                  Positioned(
                    right: _margin(c), bottom: p.bottom + s8, //
                    child: ValueListenableBuilder(valueListenable: _away, builder: (c, away, _) => _ToLatest(
                      shown: away != null,
                      count: away == null ? 0 : _all.where((m) => m.ts > away && m.sender != App.i.engine.uid && m.kind != 'info').length,
                      onTap: () => _scroll.offset > 3000 || MediaQuery.disableAnimationsOf(c) ? _scroll.jumpTo(0) : _scroll.animateTo(0, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic),
                    )),
                  ),
                ]);
              })),
            ])))),
          ),
        )));
      },
    );
  }

  /// Everything a chat can do that is not needed all the time.
  Future<void> _more(BuildContext c, Chat chat, List<Msg> msgs) async {
    final can = _writable(chat), some = msgs.isNotEmpty;
    final pick = await pickOne<String>(
      c,
      [
        if (can) const Pick(LucideIcons.gamepad2, 'Play something', 'play'),
        if (can && !chat.isNotes) const Pick(LucideIcons.vibrate, 'Nudge', 'nudge'),
        if (chat.peer?.state == 'contact') const Pick(LucideIcons.fingerprintPattern, 'Touch', 'touch'),
        const Pick(LucideIcons.palette, 'Look of this chat', 'look'),
        if (some) const Pick(LucideIcons.chartColumn, 'In numbers', 'numbers'),
        if (!chat.isNotes) chat.muted ? const Pick(LucideIcons.bell, 'Turn notifications on', 'mute') : const Pick(LucideIcons.bellOff, 'Mute', 'mute'),
        if (can) const Pick(LucideIcons.timer, 'Disappearing messages', 'timer'),
        if (some) const Pick(LucideIcons.fileText, 'Save as text', 'save'),
        Pick(LucideIcons.info, chat.isGroup ? 'Group details' : chat.isNotes ? 'Details' : 'Contact details', 'info'),
      ],
      header: !some
          ? null
          : (c) => Padding(
              padding: EdgeInsets.fromLTRB(isDense(c) ? s8 : s16, isDense(c) ? s2 : 0, isDense(c) ? s8 : s16, isDense(c) ? s8 : s16),
              child: Row(children: [
                for (final (i, (icon, label, v)) in const [(LucideIcons.search, 'Search', 'search'), (LucideIcons.images, 'Media', 'media'), (LucideIcons.star, 'Starred', 'star'), (LucideIcons.calendar, 'Day', 'day')].indexed) ...[
                  if (i > 0) SizedBox(width: isDense(c) ? s4 : s8),
                  Expanded(child: Quick(icon, label, () => Navigator.pop(c, v))),
                ],
              ]),
            ),
    );
    if (pick == null || !c.mounted) return;
    switch (pick) {
      case 'search':
        await openCommands(c, within: chat);
      case 'media':
        await go(c, Media(chat));
      case 'star':
        await go(c, Starred(within: chat));
      case 'day':
        await _pickDay(DateTime.now().millisecondsSinceEpoch);
      case 'play':
        if (await openPlay(c, chat)) _toEnd();
      case 'nudge':
        await _nudge(chat);
      case 'touch':
        await go(c, TouchPage(chat));
      case 'look':
        await go(c, ChatLookPage(chat.id));
      case 'numbers':
        await go(c, NumbersPage(chat));
      case 'mute':
        await toggleMute(c, chat);
      case 'timer':
        await pickTimer(c, chat);
      case 'save':
        await saveText(c, chat);
      case 'info':
        if (!widget.pane || !(HomeState.current?.toggleInfo() ?? false)) await go(c, Details(chat.id, first: chat));
    }
  }

  static DateTime? _nudged;
  Future<void> _nudge(Chat chat) async {
    final n = DateTime.now();
    if (_nudged != null && n.difference(_nudged!).inSeconds < 15) return toast(context, 'Give them a moment first');
    _nudged = n;
    if (await attempt(context, () => App.i.engine.sendText(chat.id, 'Nudge! 👋', fx: 'nudge'))) _toEnd();
  }

  void _toEnd() {
    if (!mounted) return;
    if (_firstNew != null) setState(() => _firstNew = null);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// The composer stays in place while choosing, so messages do not jump, but
  /// cannot be used.
  Widget _resting(Widget child) {
    final off = _picked != null;
    return ExcludeFocus(
      excluding: off,
      child: ExcludeSemantics(
        excluding: off,
        child: IgnorePointer(ignoring: off, child: AnimatedOpacity(duration: const Duration(milliseconds: 120), opacity: off ? 0 : 1, child: child)),
      ),
    );
  }

  /// Lines stay short enough to read, however wide the window.
  static double _margin(BuildContext c) => max(margin(c), (Pane.of(c) - chatWidth) / 2);

  static bool _writable(Chat k) => k.group?.has(App.i.engine.uid) ?? (k.isNotes || k.peer?.state == 'contact' || k.peer?.state == 'out');

  Widget _bottom(BuildContext c, Chat chat, Tone t, TextTheme x) {
    Widget note(String s) => Container(
      width: double.infinity, margin: const EdgeInsets.fromLTRB(s16, s8, s16, s8), padding: const EdgeInsets.all(s16), //
      decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r20)),
      child: Text(s, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
    );
    if (chat.group != null && !chat.group!.has(App.i.engine.uid)) return note('You are no longer in this group.');
    if (chat.peer?.state == 'blocked') return note('You blocked this person.');
    if (chat.peer?.state == 'in' || chat.peer?.state == 'known') {
      return Container(
        margin: const EdgeInsets.fromLTRB(s16, s8, s16, s8),
        padding: const EdgeInsets.all(s16),
        decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${chat.title} wants to chat. They will not know you have seen this until you accept.', textAlign: TextAlign.center, style: x.bodyMedium),
          Namesake(chat.peer!, padding: const EdgeInsets.only(top: s16)),
          const SizedBox(height: s16),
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
            const SizedBox(width: s8),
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
      onEditLast: _editLast,
      onSent: _toEnd,
    );
  }

  static (String, String) _quoted(Map<String, String> names, Msg? q) =>
      q == null ? ('', 'Message not available') : (q.sender == App.i.engine.uid ? 'You' : names[q.sender] ?? '', q.summary);

  Widget _item(Chat chat, List<Msg> all, Map<String, List<Msg>> sets, Map<String, String> names, Map<String, Msg> quotes, int i, String? latest) {
    final m = all[i], set = sets[m.id] ?? const <Msg>[], photos = m.kind == 'deleted' ? const <Msg>[] : set;
    bool holds(String? id) => id != null && (m.id == id || set.any((p) => p.id == id));
    final answer = m.reply ?? photos.map((p) => p.reply).nonNulls.firstOrNull;
    final older = i + 1 < all.length ? all[i + 1] : null, newer = i > 0 ? all[i - 1] : null;
    final newDay = older == null || dayLabel(older.ts) != dayLabel(m.ts);
    bool joins(Msg? a, Msg b) => a != null && a.sender == b.sender && a.kind != 'info' && b.kind != 'info' && a.kind != 'call' && b.kind != 'call' && (a.ts - b.ts).abs() < 300000;
    final mine = m.sender == App.i.engine.uid, firstNew = holds(_firstNew), target = holds(_target), lit = holds(_lit), slides = _fresh.contains(m.id), fresh = slides || _new == m.id;
    final can = _writable(chat), again = i == 0 && m.kind == 'luck' && can, shows = mine && m.id == latest;
    final first = newDay || !joins(older, m), last = !joins(newer, m) || (newer != null && dayLabel(newer.ts) != dayLabel(m.ts));
    final quote = answer == null ? null : _quoted(names, quotes[answer]), chosen = _picked == null ? null : [for (final p in photos.isEmpty ? [m] : photos) _picked!.contains(p.id)];
    return Kept(key: ValueKey(_keyOf(m, sets)), on: [m, set, answer, newDay, firstNew, target, lit, slides, fresh, can, again, shows, first, last, quote, chosen, names, chat.isGroup, chat.isNotes], builder: (c) {
    Widget pickable(Widget w) => _picked == null || m.kind == 'deleted' ? w : _choice(c, m, photos.isEmpty ? [m] : photos, w);
    return _Enter(on: slides, mine: mine, child: _Stamp(m.ts, _built, first: newDay, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (newDay)
        Semantics(
          container: true, button: true, label: '${dayLabel(m.ts)}${firstNew ? ', new messages' : ''}, go to a day', excludeSemantics: true, onTap: () => _pickDay(m.ts), //
          child: GestureDetector(
            behavior: HitTestBehavior.opaque, onTap: () => _pickDay(m.ts), //
            // One line when both fall in the same place.
            child: firstNew ? _Marker('${dayLabel(m.ts)} · New messages', color: Tone.of(c).signal) : _Marker(dayLabel(m.ts)),
          ),
        ),
      if (firstNew && !newDay) _Marker('New messages', color: Tone.of(c).signal),
      if (m.kind == 'info' || m.kind == 'call')
        _Line(m)
      else
        AnimatedContainer(
          key: target ? _targetKey : null,
          duration: const Duration(milliseconds: 260),
          decoration: BoxDecoration(color: Tone.of(c).signal.withValues(alpha: lit ? .13 : 0), borderRadius: BorderRadius.circular(r12)),
          child: pickable(Bubble(
          m,
          photos: photos,
          fresh: fresh,
          onEffect: () => _effect(m, asked: true),
          onAgain: !again ? null : () => tryLuck(c, _now, m.luck!, text: m.luck == Luck.ball ? '' : m.text, choices: m.choices),
          gone: m.kind == 'deleted' ? max(1, set.length) : 0,
          names: names,
          canVote: can,
          mine: mine,
          first: first,
          last: last,
          group: chat.isGroup,
          notes: chat.isNotes,
          who: chat.isGroup ? names[m.sender] ?? '' : '',
          quote: quote,
          showStatus: shows,
          onMenu: () => _menu(c, _now, m, mine, photos: set),
          onPhotoMenu: (p) => _menu(c, _now, p, mine),
          onReply: () => setState(() {
            _reply = m;
            _editing = null;
          }),
          onQuote: () => _jump(answer!),
          onReacts: () => go(c, MessageInfo(m.id, _now)),
        ))),
    ])));
    });
  }

  /// With [photos], for all of an album at once.
  Future<void> _menu(BuildContext c, Chat chat, Msg m, bool mine, {List<Msg> photos = const []}) async {
    final all = photos.isEmpty ? [m] : photos, one = all.length == 1;
    if (m.kind == 'deleted') {
      if (!await confirm(c, title: one ? 'Remove this?' : 'Remove these?', body: '${one ? 'It disappears' : 'They disappear'} from your devices only.', action: 'Remove')) return;
      for (final p in all) {
        await App.i.engine.deleteForMe(p.id);
      }
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    final e = App.i.engine;
    final often = [
      const Pick(LucideIcons.reply, 'Reply', 'reply'),
      if (m.text.isNotEmpty && m.kind != 'game' && !m.isHands) const Pick(LucideIcons.copy, 'Copy text', 'copy'),
      if (all.every(_canForward)) Pick(LucideIcons.forward, one ? 'Forward' : 'Forward all', 'fwd'),
      all.any((p) => !p.starred) ? const Pick(LucideIcons.star, 'Star', 'star') : const Pick(LucideIcons.starOff, 'Remove star', 'unstar'),
    ];
    // A thumb gets these as buttons, which keeps the list short.
    final wide = isDense(c);
    final pick = await pickOne<String>(
      c,
      [
        if (wide) ...often,
        if (one && m.text.length > 24) const Pick(LucideIcons.textCursorInput, 'Select text', 'part'),
        if (_writable(chat)) chat.top == m.id ? const Pick(LucideIcons.pinOff, 'Unpin', 'unpin') : const Pick(LucideIcons.pin, 'Pin', 'pin'),
        if (m.kind == 'plan' && m.votes.isNotEmpty) const Pick(LucideIcons.users, 'See who is coming', 'info'),
        if (m.kind == 'poll' && m.votes.isNotEmpty) const Pick(LucideIcons.chartBarBig, 'See who voted', 'info'),
        if (m.kind == 'file' && one && !m.once) const Pick(LucideIcons.download, 'Save to device', 'save'),
        if (mine && m.kind == 'text' && !m.sealed) const Pick(LucideIcons.pencil, 'Edit', 'edit'),
        if (one) m.remind > 0 || m.reminded ? const Pick(LucideIcons.bellOff, 'Remove reminder', 'forget') : const Pick(LucideIcons.bellPlus, 'Remind me', 'remind'),
        if (!chat.isNotes && m.kind != 'poll' && m.kind != 'plan') const Pick(LucideIcons.info, 'Info', 'info'),
        const Pick(LucideIcons.circleCheck, 'Select', 'pick'),
        if (chat.isNotes)
          Pick(LucideIcons.trash2, one ? 'Delete' : 'Delete all ${all.length} photos', 'del', danger: true)
        else ...[
          Pick(LucideIcons.eyeOff, one ? 'Delete for me' : 'Delete all for me', 'hide'),
          if (mine) Pick(LucideIcons.trash2, one ? 'Delete for everyone' : 'Delete all for everyone', 'del', danger: true),
        ],
      ],
      header: (c) => Padding(
        padding: EdgeInsets.fromLTRB(isDense(c) ? s8 : s16, isDense(c) ? s2 : 0, isDense(c) ? s8 : s16, isDense(c) ? s8 : s12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (final r in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
            InkWell(
              borderRadius: BorderRadius.circular(r12),
              onTap: () => Navigator.pop(c, 'r$r'),
              child: Container(
                width: isDense(c) ? s32 : reach, height: isDense(c) ? 36 : reach, alignment: Alignment.center, //
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(r12), color: m.reacts[e.uid] == r ? Tone.of(c).fill : null),
                child: Spring(on: true, first: true, from: .3, child: Text(r, style: TextStyle(fontSize: isDense(c) ? i20 : i24))),
              ),
            ),
          IconButton(
            tooltip: 'More reactions', onPressed: () => Navigator.pop(c, 'more'), //
            icon: Icon(LucideIcons.plus, size: isDense(c) ? i16 : i20, color: Tone.of(c).quiet),
            style: IconButton.styleFrom(fixedSize: Size.square(control(c)), minimumSize: Size.zero, padding: EdgeInsets.zero, backgroundColor: Tone.of(c).fill, shape: const CircleBorder()),
          ),
          ]),
          if (!wide) ...[
            const SizedBox(height: s12),
            Row(children: [
              for (final (i, p) in often.indexed) ...[
                if (i > 0) const SizedBox(width: s8),
                Expanded(
                  child: Semantics(
                    button: true, label: p.label, excludeSemantics: true, onTap: () => Navigator.pop(c, p.value), //
                    child: InkWell(
                      borderRadius: BorderRadius.circular(r12),
                      onTap: () => Navigator.pop(c, p.value),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: s12, horizontal: s4), //
                        decoration: BoxDecoration(color: Tone.of(c).fill, borderRadius: BorderRadius.circular(r12)),
                        child: Column(children: [
                          Icon(p.icon, size: i20),
                          const SizedBox(height: s4),
                          Text(switch (p.value) { 'copy' => 'Copy', 'fwd' => 'Forward', 'unstar' => 'Unstar', _ => p.label }, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.labelMedium),
                        ]),
                      ),
                    ),
                  ),
                ),
              ],
            ]),
          ],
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
        case 'part':
          await showDialog<void>(
            context: c,
            builder: (c) => AlertDialog(
              title: const Text('Select text'),
              // Covered parts stay covered here too.
              content: SizedBox(width: 440, child: SingleChildScrollView(child: SelectableText(plainOf(m.text), style: Theme.of(c).textTheme.bodyLarge))),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
            ),
          );
        case 'save':
          await FilePicker.saveFile(fileName: m.fileName, bytes: await e.fetchFile(m));
        case 'del':
          for (final p in all) {
            await e.deleteForEveryone(p.id);
          }
        case 'hide':
          for (final p in all) {
            await e.deleteForMe(p.id);
          }
        case 'star' || 'unstar':
          await e.setStarred([for (final p in all) p.id], pick == 'star');
        case 'remind':
          final r = await pickReminder(c, ring: chat.isNotes);
          if (r != null && c.mounted) await setReminder(c, m.id, r);
        case 'forget':
          await e.remind(m.id, null);
        case 'pick':
          _toggle(all);
        case 'pin':
          await e.keepOnTop(chat.id, m.id);
        case 'unpin':
          await e.keepOnTop(chat.id, null);
        case 'fwd':
          await go(c, ForwardTo(all));
        case 'info':
          await go(c, MessageInfo(m.id, chat));
        case 'more':
          final s = await pickEmoji(c);
          if (s != null) {
            feel();
            await e.react(m.id, s);
          }
        default:
          feel();
          await e.react(m.id, pick.substring(1));
      }
    });
  }
}

/// Marks a message in the list with its time, for as long as it is built.
class _Stamp extends StatefulWidget {
  const _Stamp(this.ts, this.all, {required this.first, required this.child});
  final int ts;

  /// Whether the line with the day is above it.
  final bool first;
  final Set<_StampState> all;
  final Widget child;
  @override
  State<_Stamp> createState() => _StampState();
}

class _StampState extends State<_Stamp> {
  @override
  void initState() {
    super.initState();
    widget.all.add(this);
  }

  @override
  void dispose() {
    widget.all.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The day being looked at, while scrolling through older messages. Leads to
/// any other day.
class _DayPill extends StatelessWidget {
  const _DayPill(this.day, this.onTap);
  final ValueNotifier<int?> day;
  final void Function(int) onTap;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: day,
    builder: (c, at, _) {
      final t = Tone.of(c);
      return AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : const Duration(milliseconds: 140),
        // A change of day swaps at once. Only coming and going fades.
        child: at == null
            ? const SizedBox.shrink()
            : Semantics(
                key: const ValueKey('day'), container: true, button: true, label: '${dayLabel(at)}, go to a day', excludeSemantics: true, onTap: () => onTap(at), //
                child: Glass(
                  child: InkWell(
                    onTap: () => onTap(at),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(dayLabel(at), style: Theme.of(c).textTheme.labelMedium),
                        const SizedBox(width: s8),
                        Icon(LucideIcons.calendar, size: i12, color: t.quiet),
                      ]),
                    ),
                  ),
                ),
              ),
      );
    },
  );
}

/// Lets a new message push the others up instead of jumping in.
class _Enter extends StatefulWidget {
  const _Enter({required this.on, required this.mine, required this.child});
  final bool on, mine;
  final Widget child;
  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> with SingleTickerProviderStateMixin {
  AnimationController? _a;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_a != null || !widget.on || MediaQuery.disableAnimationsOf(context)) return;
    _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))..forward().whenComplete(() => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _a?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _a, moving = a != null && !a.isCompleted;
    final v = moving ? CurvedAnimation(parent: a, curve: Curves.easeOutCubic) : kAlwaysCompleteAnimation;
    // Pops out of the side it was sent from.
    final size = moving ? a.drive(Tween(begin: .82, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack))) : kAlwaysCompleteAnimation;
    return SizeTransition(
      sizeFactor: v, alignment: Alignment.topCenter, //
      child: FadeTransition(opacity: v, child: ScaleTransition(scale: size, alignment: widget.mine ? Alignment.bottomRight : Alignment.bottomLeft, child: widget.child)),
    );
  }
}

/// The message kept at the top of a chat. Leads to where it was said.
class _OnTop extends StatelessWidget {
  const _OnTop(this.m, {required this.onTap, required this.onRemove});
  final Msg m;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    return Glass(
      child: Row(children: [
        Expanded(
          child: Semantics(
            container: true, button: true, label: 'Pinned message: ${m.summary}', excludeSemantics: true, onTap: onTap, //
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(s16, 0, s8, 0),
                child: Row(children: [
                  Icon(LucideIcons.pin, size: i16, color: t.quiet),
                  const SizedBox(width: s8),
                  Expanded(child: Text(m.summary.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodyMedium)),
                ]),
              ),
            ),
          ),
        ),
        if (onRemove != null) Tool('Unpin', LucideIcons.x, onRemove!) else const SizedBox(width: s8),
      ]),
    );
  }
}

/// Room for the bars around the messages. The messages themselves are not
/// built again when that changes, as it does on every frame of a keyboard.
class _Clear extends StatelessWidget {
  const _Clear({required this.side, required this.above, required this.sliver});
  final double side, above;
  final Widget sliver;
  @override
  Widget build(BuildContext context) {
    final p = MediaQuery.paddingOf(context);
    // Long lines are hard to read, so wide windows get margins.
    return SliverPadding(padding: EdgeInsets.fromLTRB(side, p.top + above + s12, side, p.bottom + s8), sliver: sliver);
  }
}

/// Keeps the message box above the keyboard and the edge of the screen.
class _AboveKeys extends StatelessWidget {
  const _AboveKeys({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = MediaQuery.viewPaddingOf(context);
    return Padding(padding: EdgeInsets.fromLTRB(p.left, 0, p.right, max(MediaQuery.viewInsetsOf(context).bottom, p.bottom)), child: child);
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
      padding: const EdgeInsets.symmetric(vertical: s8, horizontal: s24),
      child: Center(child: _Backed(child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (m.kind == 'call') Padding(padding: const EdgeInsets.only(right: s8), child: Icon(missed ? LucideIcons.phoneMissed : (m.body['video'] == 1 ? LucideIcons.video : LucideIcons.phone), size: i12, color: missed && m.sender != App.i.engine.uid ? t.danger : t.quiet)),
        Flexible(child: Text(s, textAlign: TextAlign.center, style: x.labelSmall)),
      ]))),
    );
  }
}

/// One message: avatar, name, surface, reactions and footer, laid out like
/// shadcn/ui's Message, Bubble and Attachment.
class Bubble extends StatelessWidget {
  const Bubble(
    this.m, {
    super.key, required this.mine, required this.first, required this.last, required this.group, required this.notes, required this.who, required this.quote, //
    this.photos = const [], this.gone = 0, this.fresh = false, required this.names, required this.canVote, required this.showStatus, required this.onMenu, required this.onPhotoMenu, required this.onReply, required this.onQuote, required this.onReacts, required this.onEffect, this.onAgain,
  });
  final Msg m;

  /// All of an album, when this is the newest photo of one.
  final List<Msg> photos;

  /// Came in just now.
  final bool fresh;

  /// How many deleted messages this stands for.
  final int gone;
  final Map<String, String> names;
  final bool mine, first, last, group, notes, showStatus, canVote;

  /// The sender's name, and who and what this answers.
  final String who;
  final (String, String)? quote;
  final VoidCallback onMenu, onReply, onReacts, onQuote, onEffect;

  /// Tries the same luck once more.
  final VoidCallback? onAgain;
  final void Function(Msg) onPhotoMenu;

  static const _gutter = s40;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = isDense(context);
    final fg = mine ? t.onMine : t.ink;
    final deleted = m.kind == 'deleted', poll = m.kind == 'poll', toy = m.board != null || m.luck != null || m.sealed || const {'ask', 'list', 'plan', 'face', 'costs', 'word', 'card', 'safe'}.contains(m.kind), card = poll || toy || m.kind == 'file' && !m.isVoice, faces = group && !mine;
    final large = m.kind == 'text' && !m.sealed && m.reply == null && m.text.trim().characters.length <= 3 && onlyEmoji(m.text);
    final width = Pane.of(context), side = mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final most = (width * .78 - (faces ? _gutter : 0)).clamp(180.0, 520.0);
    final kinds = m.reacts.values.toSet();
    // The caption may be on any photo of an album.
    final said = poll || toy || m.once ? '' : photos.map((p) => p.text).where((s) => s.isNotEmpty).firstOrNull ?? m.text;

    // Messages sent in a row sit closer together at the sender's side.
    const wideR = Radius.circular(r20), near = Radius.circular(r4);
    final corners = BorderRadius.only(topLeft: mine || first ? wideR : near, bottomLeft: mine || last ? wideR : near, topRight: !mine || first ? wideR : near, bottomRight: !mine || last ? wideR : near);

    Widget surface() => large
        ? Builder(builder: (c) => GestureDetector(excludeFromSemantics: true, onTap: () => burst(c, m.text.trim().characters.first), child: Text(m.text, style: const TextStyle(fontSize: s40, height: 1.2))))
        : Container(
            constraints: BoxConstraints(minWidth: kinds.isEmpty ? 0 : 26 + 30.0 * kinds.length),
            padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8),
            decoration: BoxDecoration(
              color: deleted ? null : (mine ? t.mine : t.fill), borderRadius: corners, //
              border: deleted ? Border.all(color: t.line) : null,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (quote != null) InkWell(onTap: onQuote, child: _Quote(quote!, fg)),
              if (m.isVoice) VoiceNote(m, color: fg),
              if (deleted)
                Text(gone > 1 ? '$gone messages deleted' : 'Message deleted', style: x.bodyMedium!.copyWith(color: t.quiet))
              else if (said.isNotEmpty)
                Words(said, named: m.mentions, us: mine ? null : t.signal, style: x.bodyLarge!.copyWith(color: fg)),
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
              padding: const EdgeInsets.fromLTRB(s2, 0, s2, s4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.forward, size: i12, color: t.quiet), const SizedBox(width: s4), Text('Forwarded', style: x.labelSmall)]),
            ),
          if (m.opens > 0 && !m.sealed)
            Padding(
              padding: const EdgeInsets.fromLTRB(s2, 0, s2, s4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.hourglass, size: i12, color: t.quiet), const SizedBox(width: s4), Text('Time capsule', style: x.labelSmall)]),
            ),
          if (poll)
            PollCard(m, width: most.clamp(0, 340), names: names, onVoters: onReacts, canVote: canVote)
          else if (m.isHands)
            HandsCard(m, width: most.clamp(0, 300), names: names, canPlay: canVote)
          else if (m.secret.isNotEmpty)
            WordCard(m, width: most.clamp(0, 280), names: names, canPlay: canVote)
          else if (m.person != null)
            PersonCard(m, width: most.clamp(0, 280))
          else if (m.kind == 'safe')
            SafeCard(m, width: most.clamp(0, 300))
          else if (m.kind == 'ask')
            AskCard(m, width: most.clamp(0, 340), names: names, group: group, canAnswer: canVote)
          else if (m.kind == 'list')
            ListCard(m, width: most.clamp(0, 320), names: names, canChange: canVote)
          else if (m.kind == 'plan')
            PlanCard(m, width: most.clamp(0, 320), names: names, onWho: onReacts, canAnswer: canVote)
          else if (m.kind == 'costs')
            CostsCard(m, width: most.clamp(0, 320), names: names, canChange: canVote)
          else if (m.kind == 'face')
            StickerCard(m, fresh: fresh)
          else if (m.board != null)
            GameCard(m, width: most.clamp(0, 328), names: names, canPlay: canVote)
          else if (m.luck != null)
            LuckCard(m, width: most.clamp(0, 260), fresh: fresh, onAgain: onAgain)
          else if (m.sealed)
            CapsuleCard(m, width: most.clamp(0, 280))
          else if (m.once)
            OnceCard(m, width: most.clamp(0, 260), group: group)
          else if (photos.isNotEmpty)
            Album(photos, width: most.clamp(0, 340), onMenu: onPhotoMenu)
          else if (card)
            m.isSticker ? PictureSticker(m, fresh: fresh) : m.isImage ? Photo(m) : FileCard(m),
          if (card && (said.isNotEmpty || quote != null)) const SizedBox(height: s4),
          if (!card || said.isNotEmpty || quote != null) surface(),
        ]),
      ),
    );
    if (m.kind == 'text' && !large && !m.sealed && canVote) {
      final inner = body;
      body = Builder(builder: (c) => DoubleTap(
        // Only ever adds a heart. Tapping the heart itself takes it back.
        onTap: () => m.reacts[App.i.engine.uid] == '❤️' ? burst(c, '❤️') : attempt(c, () => App.i.engine.react(m.id, '❤️')),
        child: inner,
      ));
    }
    // Reactions sit on the lower edge, cut out with a ring of the page colour.
    // Built the same way without any, so a first one does not reset the message.
    body = Stack(children: [
      Padding(padding: EdgeInsets.only(bottom: kinds.isEmpty ? 0 : s16), child: body),
      if (kinds.isNotEmpty)
        Positioned(
          bottom: 0, left: mine ? null : s8, right: mine ? s8 : null, //
          child: Row(mainAxisSize: MainAxisSize.min, children: [for (final e in kinds) _Reaction(m, e, onReacts)]),
        ),
    ]);
    body = Cheer(reacts: m.reacts, arriving: large && fresh ? m.text.trim().characters.first : null, child: body);
    if (wide && !deleted) body = _Hover(mine: mine, onReply: onReply, onMenu: onMenu, child: body);

    return Swipe(
      key: ValueKey('s${m.id}'), far: .15, //
      onRight: deleted || wide ? null : onReply,
      background: Align(alignment: Alignment.centerLeft, child: Icon(LucideIcons.reply, size: i20, color: t.quiet)),
      // One item per message, or a screen reader joins neighbours together. It
      // opens the menu with an ordinary press there: holding is not always possible.
      child: Semantics(container: true, button: true, onTap: onMenu, onLongPress: onMenu, onTapHint: 'open options', child: Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: first ? s16 : card && !deleted ? s8 : s4),
        child: Column(crossAxisAlignment: side, children: [
          if (faces && first) Padding(padding: const EdgeInsets.fromLTRB(_gutter + s12, 0, 0, s4), child: Text(who, style: x.labelSmall!.copyWith(fontWeight: FontWeight.w500))),
          if (faces)
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              SizedBox(width: _gutter, child: last ? Align(alignment: Alignment.centerLeft, child: Avatar(who, id: m.sender, size: s32)) : null),
              Flexible(child: body),
            ])
          else
            body,
          if (m.fx case final fx? when !deleted)
            Semantics(
              container: true, button: true, label: 'Sent with ${effects[fx]}. Play it again', excludeSemantics: true, onTap: onEffect, //
              child: InkWell(
                borderRadius: BorderRadius.circular(r8),
                onTap: onEffect,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(faces ? _gutter + s12 : s12, s8, s12, s2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.rotateCcw, size: i12, color: t.quiet), const SizedBox(width: s4), Text('Sent with ${effects[fx]}', style: x.labelSmall)]),
                ),
              ),
            ),
          if (last || showStatus || m.starred || m.remind > 0 || m.reminded)
            Padding(
              padding: EdgeInsets.fromLTRB(faces ? _gutter + s12 : s12, s4, s12, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (m.reminded) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(LucideIcons.bellRing, size: i12, color: Theme.of(context).colorScheme.primary, semanticLabel: 'You wanted to be reminded of this')),
                if (m.remind > 0) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(m.ring > 0 ? LucideIcons.phoneIncoming : LucideIcons.bell, size: i12, color: t.quiet, semanticLabel: '${m.ring > 0 ? 'Calls you' : 'Reminder'} at ${clock(m.remind)}')),
                if (m.starred || photos.any((p) => p.starred)) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(LucideIcons.star, size: i12, color: t.quiet, semanticLabel: 'Starred')),
                if (m.quiet) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(LucideIcons.bellOff, size: i12, color: t.quiet, semanticLabel: 'Sent quietly')),
                if (m.nearby) Padding(padding: const EdgeInsets.only(right: s4), child: Icon(LucideIcons.bluetooth, size: i12, color: t.quiet, semanticLabel: mine ? 'Delivered nearby' : 'Came through phones nearby')),
                Text('${mine && !deleted ? travelled(m) : ''}${m.edited ? 'Edited ' : ''}${clock(m.ts)}', style: x.labelSmall),
                if (mine && !deleted && !notes) Padding(padding: const EdgeInsets.only(left: s4), child: Tick(m.status)),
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

  void _toggle() {
    feel();
    App.i.engine.react(m.id, emoji);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final n = m.reacts.values.where((v) => v == emoji).length, ours = m.reacts[App.i.engine.uid] == emoji;
    return Semantics(
      button: true, label: '$emoji, $n${ours ? ', including you' : ''}', excludeSemantics: true, onTap: _toggle, //
      child: GestureDetector(
        onTap: _toggle,
        onLongPress: onHold,
        onSecondaryTap: onHold,
        child: Container(
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28), padding: const EdgeInsets.symmetric(horizontal: s8, vertical: s4), //
          decoration: BoxDecoration(color: ours ? Color.alphaBlend(t.signal.withValues(alpha: .2), t.paper) : t.fill, borderRadius: BorderRadius.circular(full), border: Border.all(color: t.paper, width: 2, strokeAlign: BorderSide.strokeAlignOutside)),
          child: Spring(on: n, from: .6, child: Text(n == 1 ? emoji : '$emoji $n', style: x.labelMedium)),
        ),
      ),
    );
  }
}

/// A line of its own between messages, such as a date.
/// Keeps small print clear of the pattern or photo behind the chat.
class _Backed extends StatelessWidget {
  const _Backed({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s2), //
    decoration: BoxDecoration(color: Tone.of(context).paper.withValues(alpha: .9), borderRadius: BorderRadius.circular(full)),
    child: child,
  );
}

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
        padding: const EdgeInsets.only(top: s24, bottom: s8),
        child: Row(children: [
          line,
          _Backed(child: Text(text, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: color, fontWeight: FontWeight.w500))),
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
            padding: const EdgeInsets.symmetric(horizontal: s8),
            child: ExcludeFocus(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Tool('Reply', LucideIcons.reply, widget.onReply),
                Tool('More', LucideIcons.ellipsis, widget.onMenu),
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
      margin: const EdgeInsets.only(top: s2, bottom: s8),
      padding: const EdgeInsets.fromLTRB(s12, s8, s12, s8),
      decoration: BoxDecoration(color: fg.withValues(alpha: .09), borderRadius: BorderRadius.circular(r8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (of.$1.isNotEmpty) Text(of.$1, style: x.labelMedium!.copyWith(color: fg)),
        if (of.$1.isNotEmpty) const SizedBox(height: s2),
        Text(of.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(color: fg.withValues(alpha: .8))),
      ]),
    );
  }
}

typedef Outgoing = ({String name, String mime, Uint8List data});

/// The last look before photos or files are sent.
class SendPreview extends StatefulWidget {
  const SendPreview(this.all, {super.key, required this.to, this.once = true});
  final List<Outgoing> all;

  /// Whether photos may be sent to open once.
  final bool once;
  final String to;
  @override
  State<SendPreview> createState() => _SendPreviewState();
}

class _SendPreviewState extends State<SendPreview> {
  bool _once = false;
  late final _all = [...widget.all];

  /// Not a moving picture, of which only the first moment would be left.
  static bool _canEdit(Outgoing f) => f.mime.startsWith('image/') && f.mime != 'image/gif';

  Future<void> _edit(int i) => attempt(context, () async {
    final f = _all[i], png = f.mime == 'image/png', d = await Retouch.open(context, f.data, png: png);
    if (d == null || !mounted) return;
    setState(() => _all[i] = (name: '${f.name.replaceAll(RegExp(r'\.[^.]*$'), '')}.${png ? 'png' : 'jpg'}', mime: png ? f.mime : 'image/jpeg', data: d));
  });
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Widget _one(BuildContext c, int i, {bool alone = false}) {
    final f = _all[i], t = Tone.of(c), x = Theme.of(c).textTheme;
    final row = Row(children: [
      Container(width: s40, height: s40, decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r12)), child: Icon(LucideIcons.fileText, size: i20, color: t.quiet)),
      const SizedBox(width: s12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge),
          const SizedBox(height: s4),
          Text(fileSize(f.data.length), style: x.labelSmall),
        ]),
      ),
    ]);
    if (!f.mime.startsWith('image/')) return Padding(padding: const EdgeInsets.symmetric(vertical: s8), child: row);
    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(r12),
      child: Image.memory(f.data, fit: alone ? BoxFit.contain : BoxFit.cover, cacheWidth: alone ? 1200 : 500, gaplessPlayback: true, semanticLabel: f.name, errorBuilder: (_, _, _) => row),
    );
    if (!_canEdit(f)) return picture;
    return Semantics(
      button: true, label: 'Edit ${f.name}', excludeSemantics: true, onTap: () => _edit(i), //
      child: GestureDetector(
        onTap: () => _edit(i),
        child: Stack(fit: alone ? StackFit.loose : StackFit.expand, children: [
          picture,
          Positioned(
            right: alone ? 10 : 6, bottom: alone ? 10 : 6, //
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: alone ? s16 : s8, vertical: alone ? s8 : s8), //
              decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(r20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.brush, size: alone ? i16 : i12, color: Colors.white),
                if (alone) Padding(padding: const EdgeInsets.only(left: s8), child: Text('Edit', style: x.labelMedium!.copyWith(color: Colors.white))),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all, photos = all.every((f) => f.mime.startsWith('image/'));
    final what = photos ? (all.length == 1 ? 'photo' : '${all.length} photos') : (all.length == 1 ? 'file' : '${all.length} files');
    void send() => Navigator.pop(context, (all: _all, caption: _caption.text.trim(), once: _once));
    return Scaffold(
      appBar: panelBar(context, 'Send $what to ${widget.to}'),
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(s16, s4, s16, s12),
              child: all.length == 1
                  ? Center(child: _one(context, 0, alone: true))
                  : photos
                  ? GridView.count(crossAxisCount: 3, mainAxisSpacing: s4, crossAxisSpacing: s4, children: [for (var i = 0; i < all.length; i++) _one(context, i)])
                  : ListView(children: [for (var i = 0; i < all.length; i++) _one(context, i)]),
            ),
          ),
          if (photos && widget.once)
            Padding(
              padding: const EdgeInsets.fromLTRB(s4, 0, s4, s8),
              child: SwitchListTile(
                title: const Text('Open once'), subtitle: Text(_once ? 'Gone when they close it. They could still photograph the screen' : 'Let ${all.length == 1 ? 'it' : 'each'} be looked at one time only'), //
                value: _once, onChanged: (v) => setState(() => _once = v),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: TextField(controller: _caption, autofocus: isWide(context), maxLength: 2000, minLines: 1, maxLines: 4, textInputAction: TextInputAction.send, onSubmitted: (_) => send(), textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Add a caption', counterText: ''))),
              const SizedBox(width: s8),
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
    return Resize(
      child: who.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: EdgeInsets.fromLTRB(margin, s2, margin, s8),
              child: Row(children: [
                if (chat.isGroup)
                  for (final u in who.take(3)) Padding(padding: const EdgeInsets.only(right: s4), child: Avatar(names[u] ?? '', id: u, size: 24)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8), //
                  decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r12)),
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
        padding: const EdgeInsets.all(s32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Poke(builder: (_, s) => Avatar(chat.title, id: chat.id, size: 72, group: chat.isGroup, startled: s)),
            const SizedBox(height: s16),
            Text(chat.title, textAlign: TextAlign.center, style: x.titleLarge),
            const SizedBox(height: s4),
            Text(
              chat.isNotes ? 'Lists, links, photos: anything you want to keep. Only your own devices can read what you write here.' : waiting ? 'Waiting for them to accept. You can write now, and they will see it once they do.' : 'Messages and calls here are end-to-end encrypted. Only the people in this chat can read or hear them.',
              textAlign: TextAlign.center, style: x.bodySmall!.copyWith(color: t.quiet), //
            ),
            if (!chat.isNotes && _ChatScreenState._writable(chat))
              Padding(
                padding: const EdgeInsets.only(top: s16),
                child: OutlinedButton(onPressed: () => attempt(context, () => App.i.engine.sendText(chat.id, '👋')), child: const Text('Wave 👋')),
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
            child: Squish(
              child: Glass(
                child: InkWell(
                  onTap: onTap,
                  child: SizedBox(
                    height: reach,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: count == 0 ? s12 : s16),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (count > 0) ...[Text('$count new', style: x.labelMedium!.copyWith(color: t.signal)), const SizedBox(width: s8)],
                        Icon(LucideIcons.arrowDown, size: i20, color: t.ink),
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

/// A file, as an outlined card whoever sent it.
class FileCard extends StatelessWidget {
  const FileCard(this.m, {super.key, this.note});
  final Msg m;

  /// Said after the size.
  final String? note;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, aired = m.body['aired'] == 1, up = m.body['up'] == 1 && !aired;
    return Material(
      color: t.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => attempt(context, () async => FilePicker.saveFile(fileName: m.fileName, bytes: await App.i.engine.fetchFile(m))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(s8, s8, s16, s8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 40, height: 40, //
              decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r8)),
              child: up ? const Padding(padding: EdgeInsets.all(s12), child: CircularProgressIndicator(strokeWidth: 2)) : Icon(LucideIcons.fileText, size: i20, color: t.ink),
            ),
            const SizedBox(width: s12),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(m.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge),
                const SizedBox(height: s4),
                Text('${fileSize(m.body['size'] as int? ?? 0)}${up ? ', uploading' : aired ? ', for phones nearby' : ''}${note == null ? '' : ', $note'}', style: x.labelSmall),
              ]),
            ),
            const SizedBox(width: s16),
            Icon(LucideIcons.download, size: i16, color: t.quiet),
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
  static final _shown = <String, _VoiceNoteState>{};
  Future<void> Function()? _done;
  Duration _pos = Duration.zero;
  bool _on = false;

  @override
  void initState() {
    super.initState();
    _shown[widget.m.id] = this;
  }

  /// Goes on with the next one, when that is what was sent next.
  Future<void> _onward() async {
    final n = await App.i.engine.after(widget.m), s = n != null && n.isVoice ? _shown[n.id] : null;
    if (mounted && s != null && s.mounted && !s._on && _playing == this) await attempt(s.context, s._toggle);
  }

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
          if (_on) unawaited(_onward());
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
    if (_shown[widget.m.id] == this) _shown.remove(widget.m.id);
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
        style: IconButton.styleFrom(fixedSize: Size.square(control(context)), minimumSize: Size.square(control(context)), padding: EdgeInsets.zero, backgroundColor: widget.color.withValues(alpha: .12)),
        onPressed: () => attempt(context, _toggle),
        icon: Icon(_on ? LucideIcons.pause : LucideIcons.play, color: widget.color, size: i16),
      ),
      const SizedBox(width: s8),
      GestureDetector(
        // Tap or drag to go to a point in the message.
        onTapUp: (d) => _seek(d.localPosition.dx / 132),
        onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx / 132),
        child: CustomPaint(size: const Size(132, 24), painter: _Wave(bars, done, widget.color)),
      ),
      const SizedBox(width: s8),
      SizedBox(width: 36, child: Text(span(_on || _pos > Duration.zero ? _pos.inSeconds : total), style: style)),
      if (_on || _pos > Duration.zero)
        InkWell(
          borderRadius: BorderRadius.circular(r8),
          onTap: () {
            setState(() => _speed = switch (_speed) { 1.0 => 1.5, 1.5 => 2.0, _ => 1.0 });
            _p?.setSpeed(_speed);
          },
          child: Container(
            width: 36, padding: const EdgeInsets.symmetric(vertical: s8), alignment: Alignment.center, //
            decoration: BoxDecoration(color: widget.color.withValues(alpha: .12), borderRadius: BorderRadius.circular(r8)),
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
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset((i + .5) * w, s.height / 2), width: 2, height: h), const Radius.circular(full)),
        Paint()..color = i / n < done ? color : color.withValues(alpha: .4),
      );
    }
  }

  @override
  bool shouldRepaint(_Wave o) => o.done != done || o.color != color;
}

class Composer extends StatefulWidget {
  const Composer({super.key, required this.chat, this.reply, this.editing, required this.onClear, required this.onSent, required this.onEditLast});
  final Chat chat;
  final Msg? reply, editing;
  final VoidCallback onClear, onSent, onEditLast;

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

  /// Whether a voice message is being recorded, which must not be cut off.
  static bool recording = false;
  final _wave = <int>[];
  String _mime = 'audio/mp4';

  /// A finished recording that waits to be heard and sent. Kept in memory only.
  ({Uint8List data, int secs, List<int> wave})? _heard;
  AudioPlayer? _ear;
  Future<void> Function()? _earDone;
  Duration _spot = Duration.zero;
  bool _plays = false;

  @override
  void initState() {
    super.initState();
    if (phrases.value.isEmpty) unawaited(loadPhrases());
    _text.addListener(() {
      _suggest();
      if (_text.text == _was) return; // Only the cursor moved.
      _was = _text.text;
      if (widget.editing == null) {
        App.i.engine.setDraft(widget.chat.id, _was);
        if (_was.trim().isNotEmpty && _focus.hasFocus) unawaited(App.i.engine.imTyping(widget.chat.id).catchError((_) {}));
      }
      setState(() {});
    });
    // Ready to write at once, where that does not bring up a keyboard.
    if (hasKeyboard) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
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
    if (_recStart != null || _heard != null) recording = false;
    _forget();
    _tick?.cancel();
    _files.cancel();
    _rec.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Who could be meant by the "@" just before the cursor.
  List<({String uid, String name, String label})> _meant = const [];
  int _chosen = 0;
  Map<String, String> _labels = const {};
  static final _at = RegExp(r'(?:^|[\s(])@([^\n@]{0,40})$');

  /// Quick phrases that fit what follows a slash. Null while there is none.
  List<String>? _ready;

  void _slash() {
    final s = _text.text, open = widget.editing == null && s.startsWith('/') && s.length < 30 && !s.contains('\n');
    final q = open ? s.substring(1).toLowerCase() : '';
    final found = !open ? null : [for (final p in phrases.value) if (p.toLowerCase().contains(q)) p].take(5).toList();
    // Only offered on its own, or it would be in the way of someone writing "/s".
    final now = found == null || found.isEmpty && (q.isNotEmpty || phrases.value.isNotEmpty) ? null : found;
    if (now == null && _ready == null) return;
    setState(() {
      if (now?.length != _ready?.length) _chosen = 0;
      _ready = now;
    });
  }

  void _phrase(String s) {
    _text.value = TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));
    _focus.requestFocus();
  }

  void _suggest() {
    _slash();
    final g = widget.chat.group, v = _text.selection;
    var found = const <({String uid, String name, String label})>[];
    if (g != null && v.isCollapsed && v.start >= 0 && v.start <= _text.text.length) {
      final m = _at.firstMatch(_text.text.substring(0, v.start));
      if (m != null) {
        final q = m[1]!.toLowerCase();
        bool fits(String s) => s.toLowerCase().startsWith(q) || s.toLowerCase().split(' ').any((w) => w.startsWith(q));
        found = [
          for (final p in g.members)
            if (p.uid != App.i.engine.uid && p.name.isNotEmpty && (fits(p.name) || fits(_labels[p.uid] ?? ''))) (uid: p.uid, name: p.name, label: _labels[p.uid] ?? p.name),
        ].take(5).toList();
        // A nickname is ours alone, so it is looked up once and only shown here.
        if (_labels.isEmpty) {
          _labels = {for (final p in g.members) p.uid: p.name};
          App.i.engine.namesIn(widget.chat, const []).then((n) {
            if (!mounted) return;
            _labels = {..._labels, for (final e in n.entries) if (e.value.isNotEmpty) e.key: e.value};
            _suggest();
          });
        }
      }
    }
    if (found.isEmpty && _meant.isEmpty) return;
    setState(() {
      if (found.length != _meant.length) _chosen = 0;
      _meant = found;
    });
  }

  void _name(({String uid, String name, String label}) p) {
    final end = _text.selection.start, start = _text.text.lastIndexOf('@', end - 1), s = '@${p.name} ';
    _text.value = TextEditingValue(text: _text.text.replaceRange(start, end, s), selection: TextSelection.collapsed(offset: start + s.length));
    _focus.requestFocus();
  }

  // Enter sends on a real keyboard; Shift+Enter makes a new line.
  KeyEventResult _key(FocusNode n, KeyEvent e) {
    final desktop = kIsWeb || defaultTargetPlatform == TargetPlatform.linux;
    if (!desktop || e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_meant.isNotEmpty || (_ready?.isNotEmpty ?? false)) {
      final count = _meant.isNotEmpty ? _meant.length : _ready!.length;
      final by = switch (e.logicalKey) { LogicalKeyboardKey.arrowDown => 1, LogicalKeyboardKey.arrowUp => -1, _ => 0 };
      if (by != 0) {
        setState(() => _chosen = (_chosen + by) % count);
        return KeyEventResult.handled;
      }
      if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.tab) {
        _meant.isNotEmpty ? _name(_meant[_chosen]) : _phrase(_ready![_chosen]);
        return KeyEventResult.handled;
      }
      if (e.logicalKey == LogicalKeyboardKey.escape) {
        setState(() {
          _meant = const [];
          _ready = null;
        });
        return KeyEventResult.handled;
      }
    }
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isMetaPressed) {
      final by = switch (e.logicalKey) { LogicalKeyboardKey.keyB => '*', LogicalKeyboardKey.keyI => '_', _ => null };
      if (by == null) return KeyEventResult.ignored;
      _style(by);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp && !k.isAltPressed && !k.isShiftPressed && _text.text.isEmpty && widget.editing == null && widget.reply == null) {
      widget.onEditLast();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && (widget.reply ?? widget.editing) != null) {
      widget.onClear();
      return KeyEventResult.handled;
    }
    if (e.logicalKey != LogicalKeyboardKey.enter || HardwareKeyboard.instance.isShiftPressed || _text.value.composing.isValid) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  /// Puts marks around the chosen words, or takes them away again.
  void _style(String mark) {
    final all = _text.text, n = mark.length;
    var a = _text.selection.start, b = _text.selection.end;
    if (a < 0) return;
    // Marks only count right next to a word.
    while (a < b && all[a].trim().isEmpty) {
      a++;
    }
    while (b > a && all[b - 1].trim().isEmpty) {
      b--;
    }
    if (a == b) return;
    final had = a >= n && b + n <= all.length && all.substring(a - n, a) == mark && all.substring(b, b + n) == mark;
    final words = all.substring(a, b), at = had ? a - n : a + n;
    _text.value = TextEditingValue(
      text: had ? all.replaceRange(a - n, b + n, words) : all.replaceRange(a, b, '$mark$words$mark'), //
      selection: TextSelection(baseOffset: at, extentOffset: at + words.length),
    );
  }

  Widget _textMenu(BuildContext c, EditableTextState f) {
    void pick(String mark) {
      _style(mark);
      f.hideToolbar();
    }

    final usual = f.contextMenuButtonItems;
    // Next to copy and paste, or a phone puts them out of sight.
    final at = usual.lastIndexWhere((i) => const [ContextMenuButtonType.cut, ContextMenuButtonType.copy, ContextMenuButtonType.paste].contains(i.type)) + 1;
    final items = [
      ...usual.take(at),
      if (!f.textEditingValue.selection.isCollapsed)
        for (final (label, mark) in const [('Bold', '*'), ('Italic', '_'), ('Strike', '~'), ('Hide', '||')]) ContextMenuButtonItem(label: label, onPressed: () => pick(mark)),
      ...usual.skip(at),
    ];
    if (!hasKeyboard) return AdaptiveTextSelectionToolbar.buttonItems(anchors: f.contextMenuAnchors, buttonItems: items);
    // The usual list, in our own type.
    return AdaptiveTextSelectionToolbar(
      anchors: f.contextMenuAnchors,
      children: [
        for (final i in items)
          InkWell(
            onTap: i.onPressed,
            child: Container(
              width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: s16, vertical: s8), //
              child: Text(AdaptiveTextSelectionToolbar.getButtonLabel(c, i), style: Theme.of(c).textTheme.bodyMedium),
            ),
          ),
      ],
    );
  }

  Future<void> _sendWith() async {
    if (_text.text.trim().isEmpty || widget.editing != null) return;
    final how = await pickEffect(context);
    if (how == null || !mounted) return;
    if (how == 'quiet') return _send(quiet: true);
    if (how != 'capsule') return _send(fx: how);
    final at = await pickOpening(context);
    if (at != null && mounted) await _send(opens: at);
  }

  /// Without the trackers that links tend to carry, unless that is turned off.
  Future<String> _tidy(String s) async {
    final (clean, n) = cleanLinks(s);
    if (n == 0 || await App.i.engine.db.get('no_clean') != null) return s;
    if (mounted) toast(context, n == 1 ? 'Removed a tracker from your link' : 'Removed $n trackers from your link');
    return clean;
  }

  Future<void> _send({String? fx, DateTime? opens, bool quiet = false}) async {
    final s = _text.text.trim();
    if (s.isEmpty) return;
    feel();
    final ed = widget.editing, reply = widget.reply?.id;
    _text.clear();
    if (ed != null) {
      widget.onClear();
      await attempt(context, () async => App.i.engine.edit(ed.id, await _tidy(s)));
      return;
    }
    App.i.engine.setDraft(widget.chat.id, '');
    widget.onClear();
    if (!await attempt(context, () async => App.i.engine.sendText(widget.chat.id, await _tidy(s), reply: reply, fx: fx, opens: opens, quiet: quiet))) {
      if (mounted && _text.text.isEmpty) _text.text = s;
      return;
    }
    if (mounted) widget.onSent();
  }

  /// Shows what is about to be sent, with room for a caption.
  Future<void> _offer(List<Outgoing> picked) async {
    if (picked.isEmpty || !mounted) return;
    final said = await go<({List<Outgoing> all, String caption, bool once})>(context, SendPreview(picked, to: widget.chat.title, once: !widget.chat.isNotes));
    if (said == null) return;
    final all = said.all, caption = await _tidy(said.caption);
    // Photos picked together are shown together.
    final album = !said.once && all.where((f) => f.mime.startsWith('image/')).length > 1 ? newId() : null;
    for (final (i, f) in all.indexed) {
      await _sendBytes(f.data, f.name, f.mime, caption: i == 0 ? caption : '', album: album, once: said.once);
    }
  }

  /// What keyboards may hand over. The odd one is what Gboard calls a sticker.
  static const _fromKeys = ['image/gif', 'image/png', 'image/jpeg', 'image/webp', 'image/webp.wasticker'];

  /// GIFs and stickers go straight out, as they were picked to be sent. Anything
  /// else may be a screenshot the keyboard offered, so it is shown first.
  Future<void> _inserted(KeyboardInsertedContent c) async {
    if (widget.editing != null) return toast(context, 'Finish editing first');
    await attempt(context, () async {
      final d = c.data, kind = d == null ? null : pictureKind(d);
      if (d == null || kind == null) throw const FormatException('Your keyboard did not pass on that picture.');
      final ext = kind.split('/').last, gif = kind == 'image/gif', sticker = !gif && await cutOut(d);
      if (!mounted) return;
      if (!gif && !sticker) return _offer([(name: 'Picture.$ext', mime: kind, data: d)]);
      feel();
      await _sendBytes(d, '${gif ? 'GIF' : 'Sticker'}.$ext', kind, sticker: sticker);
    });
  }

  Future<void> _sendBytes(Uint8List raw, String name, String mime, {String caption = '', String? album, bool once = false, bool sticker = false}) async {
    var data = raw;
    final extra = <String, dynamic>{if (sticker) 'stk': 1};
    if (mime.startsWith('image/')) {
      try {
        final clean = stripPhotoMetadata(raw);
        final img = clean == null ? await decodeWithin(raw, 2048) : await decodeImageFromList(clean);
        if (album != null) extra['alb'] = album;
        if (once) extra['once'] = 1;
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
        if (once) {
          if (mounted) toast(context, 'Tacitly cannot open “$name”, so it cannot be sent to open once');
          return;
        }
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
    final wide = isWide(context);
    final pick = await (wide ? pickOne<int> : pickTile<int>)(context, [
      const Pick(LucideIcons.image, 'Photos', 0, hue: 258),
      if (!kIsWeb) Pick(LucideIcons.camera, wide ? 'Take a photo' : 'Camera', 1, hue: 344),
      const Pick(LucideIcons.paperclip, 'File', 2, hue: 212),
      const Pick(LucideIcons.brush, 'Drawing', 4, hue: 26),
      const Pick(LucideIcons.listChecks, 'List', 8, hue: 140),
      if (!widget.chat.isNotes) const Pick(LucideIcons.calendarHeart, 'Plan', 9, hue: 8),
      if (!widget.chat.isNotes) const Pick(LucideIcons.receiptText, 'Costs', 11, hue: 234),
      const Pick(LucideIcons.chartBarBig, 'Poll', 3, hue: 190),
      if (!widget.chat.isNotes) const Pick(LucideIcons.messagesSquare, 'Question', 7, hue: 284),
      const Pick(LucideIcons.smilePlus, 'Sticker', 10, hue: 43),
      Pick(LucideIcons.contactRound, wide ? 'Share a contact' : 'Contact', 12, hue: 96),
      Pick(LucideIcons.gamepad2, wide ? 'Play something' : 'Play', 5, hue: 166),
      if (_text.text.trim().isNotEmpty && widget.editing == null) Pick(LucideIcons.partyPopper, wide ? 'Other ways to send' : 'Send as', 6, hue: 318),
    ]);
    if (pick == null || !mounted) return;
    if (pick == 6) return _sendWith();
    if (pick == 5) {
      if (await openPlay(context, widget.chat)) widget.onSent();
      return;
    }
    if (pick == 4) {
      final png = await go<Uint8List>(context, const DrawPad());
      if (png != null) await _offer([(name: 'Drawing.png', mime: 'image/png', data: png)]);
      return;
    }
    if (pick == 8) {
      if (await go<bool>(context, NewList(widget.chat.id, own: widget.chat.isNotes)) ?? false) widget.onSent();
      return;
    }
    if (pick == 12) {
      if (await sharePerson(context, widget.chat)) widget.onSent();
      return;
    }
    if (pick == 9) {
      if (await go<bool>(context, NewPlan(widget.chat.id)) ?? false) widget.onSent();
      return;
    }
    if (pick == 11) {
      if (await go<bool>(context, NewCosts(widget.chat.id)) ?? false) widget.onSent();
      return;
    }
    if (pick == 10) {
      if (await sendSticker(context, widget.chat.id)) widget.onSent();
      return;
    }
    if (pick == 7) {
      if (await go<bool>(context, NewAsk(widget.chat.id)) ?? false) widget.onSent();
      return;
    }
    if (pick == 3) {
      if (await go<bool>(context, NewPoll(widget.chat.id)) ?? false) widget.onSent();
      return;
    }
    await attempt(context, () async {
      if (pick == 2) {
        final got = <Outgoing>[];
        for (final f in await FilePicker.pickFiles()) {
          if ((await f.length() ?? 0) > 100 << 20) throw const FormatException('Files can be up to 100 MB.');
          got.add((name: f.name, mime: _mimeOf(f.name), data: await f.readAsBytes()));
        }
        unawaited(forgetPicked());
        await _offer(got);
      } else {
        final one = pick == 1 ? await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false) : null;
        final all = pick == 1 ? [?one] : await ImagePicker().pickMultiImage(maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false, limit: 10);
        final got = [for (final f in all) (name: f.name, mime: f.mimeType ?? _mimeOf(f.name), data: await f.readAsBytes())];
        unawaited(forgetPicked());
        await _offer(got);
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
      recording = true;
      _tick = Timer.periodic(const Duration(milliseconds: 120), (_) async {
        final a = await _rec.getAmplitude();
        _wave.add(((a.current + 50) * 2).clamp(0, 100).round());
        if (mounted) setState(() {});
      });
      setState(() {});
    });
  }

  /// Lets go of what was recorded, and of the player for it.
  void _forget() {
    _heard = null;
    _ear?.dispose();
    _ear = null;
    _earDone?.call();
    _earDone = null;
    _spot = Duration.zero;
    _plays = false;
  }

  Future<void> _listen() async {
    final h = _heard;
    if (h == null) return;
    if (_plays) return _ear?.pause();
    if (_ear == null) {
      final p = _ear = AudioPlayer(), f = await playable(h.data, _mime);
      // Thrown away while it was being made ready.
      if (_ear != p) return f.done();
      _earDone = f.done;
      p.positionStream.listen((d) => mounted && _ear == p ? setState(() => _spot = d) : null);
      p.playerStateStream.listen((s) {
        if (!mounted || _ear != p) return;
        final over = s.processingState == ProcessingState.completed;
        if (over) {
          p.pause();
          p.seek(Duration.zero);
        }
        setState(() => _plays = s.playing && !over);
      });
      await p.setAudioSource(AudioSource.uri(f.uri));
      if (_ear != p) return;
    }
    unawaited(_ear!.play());
  }

  void _discardHeard() {
    recording = false;
    setState(_forget);
  }

  Future<void> _sendHeard() async {
    final h = _heard;
    if (h == null) return;
    feel();
    _discardHeard();
    final sent = await attempt(context, () async {
      await App.i.engine.sendFile(widget.chat.id, h.data, fileName: 'Voice message', mime: _mime, extra: {'voice': 1, 'secs': h.secs, 'wave': h.wave}, reply: widget.reply?.id);
      widget.onClear();
      widget.onSent();
    });
    if (sent || !mounted) return;
    recording = true;
    setState(() => _heard = h); // Not lost when it could not be sent.
  }

  /// With [hear], it waits to be listened to instead of being sent.
  Future<void> _stopRecording({required bool send, bool hear = false}) async {
    _tick?.cancel();
    final secs = DateTime.now().difference(_recStart!).inMilliseconds / 1000;
    recording = false;
    setState(() => _recStart = null);
    if (!send || secs < .6) return _rec.cancel();
    await attempt(context, () async {
      final path = await _rec.stop();
      if (path == null) return;
      if (hear) {
        final data = await takeRecording(path);
        if (!mounted) return;
        recording = true;
        setState(() => _heard = (data: data, secs: secs.ceil(), wave: [for (var i = 0; i < 30; i++) _wave.isEmpty ? 0 : _wave[i * _wave.length ~/ 30]]));
        return;
      }
      final wave = [for (var i = 0; i < 30; i++) _wave.isEmpty ? 0 : _wave[i * _wave.length ~/ 30]];
      await App.i.engine.sendFile(widget.chat.id, await takeRecording(path), fileName: 'Voice message', mime: _mime, extra: {'voice': 1, 'secs': secs.ceil(), 'wave': wave}, reply: widget.reply?.id);
      widget.onClear();
      widget.onSent();
    });
  }

  Widget _line(IconData icon, String s, bool on, VoidCallback tap, Tone t, TextTheme x) => InkWell(
    borderRadius: BorderRadius.circular(r8),
    canRequestFocus: false,
    onTap: tap,
    child: Container(
      constraints: BoxConstraints(minHeight: control(context)), padding: const EdgeInsets.symmetric(horizontal: s12), //
      decoration: BoxDecoration(color: on && isWide(context) ? t.fill : null, borderRadius: BorderRadius.circular(full)),
      child: Row(children: [
        Icon(icon, size: i16, color: t.quiet),
        const SizedBox(width: s12),
        Expanded(child: Text(s.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge)),
      ]),
    ),
  );

  Widget _person(({String uid, String name, String label}) p, bool on, Tone t, TextTheme x) => InkWell(
    borderRadius: BorderRadius.circular(r8),
    canRequestFocus: false,
    onTap: () => _name(p),
    child: Container(
      constraints: BoxConstraints(minHeight: control(context)), padding: const EdgeInsets.symmetric(horizontal: s8), //
      decoration: BoxDecoration(color: on && isWide(context) ? t.fill : null, borderRadius: BorderRadius.circular(full)),
      child: Row(children: [
        Avatar(p.label, id: p.uid, size: 28),
        const SizedBox(width: s8),
        Flexible(child: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge)),
        if (p.label != p.name) Flexible(child: Padding(padding: const EdgeInsets.only(left: s8), child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall))),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final ctx = widget.editing ?? widget.reply;
    final has = _text.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(s16, s4, s16, s8),
      child: Resize(
        from: Alignment.bottomCenter,
        child: ListenableBuilder(
          listenable: _focus,
          builder: (_, child) => Glass(radius: r24, focused: _focus.hasFocus, child: Padding(padding: EdgeInsets.all(isDense(context) ? s4 : s2), child: child)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, p) in _meant.indexed) _person(p, i == _chosen, t, x),
            if (_ready case final all? when _meant.isEmpty) ...[
              for (final (i, s) in all.indexed) _line(LucideIcons.messageSquareQuote, s, i == _chosen, () => _phrase(s), t, x),
              if (all.isEmpty) _line(LucideIcons.plus, 'Add a quick phrase', false, () => go(context, const PhrasesPage()), t, x),
            ],
            if (ctx != null)
              Container(
                margin: const EdgeInsets.only(bottom: s4),
                padding: const EdgeInsets.only(left: s12),
                decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(r20)),
                child: Row(children: [
                  Icon(widget.editing != null ? LucideIcons.pencil : LucideIcons.reply, size: i16, color: t.quiet),
                  const SizedBox(width: s8),
                  Expanded(child: Text(ctx.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(color: t.ink))),
                  Tool('Cancel', LucideIcons.x, widget.onClear),
                ]),
              ),
            if (_recStart != null)
              Row(children: [
                Tool('Discard recording', LucideIcons.trash2, () => _stopRecording(send: false)),
                const SizedBox(width: s8),
                Container(width: 8, height: 8, decoration: BoxDecoration(color: t.stop, shape: BoxShape.circle)),
                const SizedBox(width: s8),
                Text(span(DateTime.now().difference(_recStart!).inSeconds), semanticsLabel: 'Recording', style: x.labelLarge!.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()])),
                const SizedBox(width: s12),
                Expanded(child: SizedBox(height: 24, child: CustomPaint(painter: _Wave(_wave.length < 30 ? [...List.filled(30 - _wave.length, 0), ..._wave] : _wave.sublist(_wave.length - 30), 1, t.ink)))),
                const SizedBox(width: s4),
                Tool('Stop and listen first', LucideIcons.headphones, () => _stopRecording(send: true, hear: true)),
                const SizedBox(width: s4),
                Tool('Send voice message', LucideIcons.arrowUp, () => _stopRecording(send: true), solid: true),
              ])
            else if (_heard case final h?)
              Row(children: [
                Tool('Discard recording', LucideIcons.trash2, _discardHeard),
                Tool(_plays ? 'Pause' : 'Listen', _plays ? LucideIcons.pause : LucideIcons.play, () => attempt(context, _listen)),
                const SizedBox(width: s8),
                Expanded(child: SizedBox(height: 24, child: CustomPaint(painter: _Wave(h.wave, h.secs == 0 ? 0 : _spot.inMilliseconds / (h.secs * 1000), t.ink)))),
                const SizedBox(width: s12),
                Text(span(_plays || _spot > Duration.zero ? _spot.inSeconds : h.secs), style: x.labelLarge!.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()])),
                const SizedBox(width: s8),
                Tool('Send voice message', LucideIcons.arrowUp, _sendHeard, solid: true),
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
                    contextMenuBuilder: _textMenu,
                    contentInsertionConfiguration: ContentInsertionConfiguration(allowedMimeTypes: _fromKeys, onContentInserted: _inserted),
                    textCapitalization: TextCapitalization.sentences, textAlignVertical: TextAlignVertical.center,
                    // The whole box is the field, so it carries no outline of its own.
                    decoration: InputDecoration(
                      hintText: 'Message', counterText: '', isDense: true, filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, //
                      constraints: BoxConstraints(minHeight: control(context)), contentPadding: const EdgeInsets.all(s8),
                    ),
                  ),
                ),
                if (isWide(context)) Tool('Emoji', LucideIcons.smile, _emoji),
                const SizedBox(width: s4),
                Spring(
                  on: has || widget.editing != null, from: .6, //
                  child: widget.editing != null
                      ? Tool('Save', LucideIcons.check, _send, solid: true)
                      : has
                      ? Tool('Send', LucideIcons.arrowUp, _send, solid: true, onHold: _sendWith)
                      : Tool('Record voice message', LucideIcons.mic, _record),
                ),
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
                  margin: const EdgeInsets.all(s16) + MediaQuery.paddingOf(c), alignment: Alignment.center, //
                  decoration: BoxDecoration(color: t.paper.withValues(alpha: .94), borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.signal, width: 2)),
                  child: Text('Drop to send', style: Theme.of(c).textTheme.titleLarge),
                ),
              ),
      ),
    ]);
  }
}
