import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import '../core/models.dart';
import 'dock.dart';
import 'glass.dart';
import 'people.dart' show NobodyYet;
import 'stage.dart';
import 'theme.dart';
import 'widgets.dart';

/// Always dark, so faces and controls stand out in any light.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key, this.overLock = false});

  /// Shown above the lock, where there is no page to go back to.
  final bool overLock;
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final c = App.i.calls;
  String _title = '';
  bool _group = false;
  final _names = <String, String>{};
  final _strangers = <String>{};
  Timer? _tick;
  bool _bare = false; // nothing but the pictures
  String? _call; // which one this is, as another may take its place
  bool _over = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_update);
    App.i.callAside.addListener(_aside);
    App.i.behindLock.addListener(_update);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    c.listenFor(true);
    _load();
    _learn();
    // It may have ended before we began to listen.
    if (c.phase == CallPhase.idle && !widget.overLock) WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  Future<void> _load() async {
    _call = c.id;
    if (c.chat == null) return;
    final k = await App.i.engine.chat(c.chat!);
    _title = k?.title ?? '';
    _group = k?.isGroup ?? false;
    if (_title.isEmpty && c.caller != null) _title = (await App.i.engine.peer(c.caller!))?.label ?? '';
    if (mounted) setState(() {});
  }

  /// Leaves the call running and shows what was behind it.
  void _aside() {
    if (mounted && App.i.callAside.value && !widget.overLock) Navigator.of(context).pop();
  }

  /// Above a lock there is only the call.
  bool get _shut => widget.overLock || App.i.behindLock.value;
  bool get _canLeave => !_shut && c.phase != CallPhase.ringing;

  void _update() {
    if (!mounted || _over) return;
    if (c.phase == CallPhase.idle) {
      _over = true;
      c.removeListener(_update);
      App.i.behindLock.removeListener(_update);
      _tick?.cancel(); // The last picture stays as it was while we close.
      if (widget.overLock) return;
      // The list of people to add may be open above us.
      final us = ModalRoute.of(context);
      Navigator.of(context)
        ..popUntil((r) => r == us || r.isFirst)
        ..pop(); // Not maybePop, which our PopScope would refuse.
      return;
    }
    if (c.id != _call) {
      // The next one has begun, without a page of its own.
      Navigator.of(context).popUntil((r) => r == ModalRoute.of(context) || r.isFirst);
      _names.clear();
      _strangers.clear();
      _bare = false;
      _load();
    }
    _learn();
    setState(() {});
  }

  void _learn() {
    for (final u in {...c.people, ...c.guests.keys}) {
      if (_names.containsKey(u)) continue;
      _names[u] = '';
      c.nameOf(u).then((n) => mounted ? setState(() => _names[u] = n) : null);
      App.i.engine.peer(u).then((p) => mounted && p?.isContact != true ? setState(() => _strangers.add(u)) : null);
    }
  }

  String _name(String u) => _names[u] ?? '';

  /// Someone we have not added goes by the name that whoever brought them gave.
  String _tag(String u) {
    final g = c.guests[u];
    if (g == null || g.by == App.i.engine.uid || !_strangers.contains(u)) return _name(u);
    return g.first ? '${_name(u)}, not in your contacts' : '${_name(u)}, added by ${_name(g.by)}';
  }

  /// Who the call is with. One between two that has grown is named after everyone.
  String get _with {
    final there = [for (final o in c.others) _name(o.uid)];
    return _group || there.length < 2 ? (_group || there.isEmpty || c.guests.isEmpty ? _title : there.first) : _list(there);
  }

  static String _list(List<String> n) => n.length < 2 ? n.join() : '${n.sublist(0, n.length - 1).join(', ')} and ${n.last}';

  /// Who is on the way, or already there while it rings.
  String? get _news {
    if (c.phase == CallPhase.ringing) return c.guests.isEmpty ? null : 'Already in the call: ${_list([for (final u in c.guests.keys) _name(u)])}';
    final u = c.expected;
    if (u == null) return null;
    final by = c.guests[u]?.by;
    return by == App.i.engine.uid ? 'Ringing ${_name(u)}…' : '${_name(by ?? '')} is adding ${_name(u)}';
  }

  Future<void> _add() async {
    final who = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _AddToCall()));
    if (who == null) return;
    // What it is called may have changed since, or have been somebody else's word.
    _names.remove(who);
    await c.add(who);
  }

  @override
  void dispose() {
    c.removeListener(_update);
    App.i.callAside.removeListener(_aside);
    App.i.behindLock.removeListener(_update);
    c.listenFor(false);
    _tick?.cancel();
    super.dispose();
  }

  String get _state {
    if (c.phase == CallPhase.ringing) return c.video ? 'Incoming video call' : 'Incoming call';
    if (c.phase == CallPhase.calling) return c.onAnother ? 'On another call. Still ringing…' : (c.rung ? 'Ringing…' : 'Calling…');
    if (c.startedAt == null) return 'Connecting…';
    if (c.others.isEmpty) return 'Ringing…';
    if (c.others.every((o) => !o.connected)) return 'Reconnecting…';
    return span(DateTime.now().difference(c.startedAt!).inSeconds);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: c.phase == CallPhase.idle,
    onPopInvokedWithResult: (done, _) => !done && _canLeave ? App.i.callAside.value = true : null,
    child: Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value),
      child: Builder(builder: (ctx) {
        final people = c.others, showVideo = c.pictures && people.any((p) => p.met);
        return AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: Scaffold(
          backgroundColor: showVideo ? Colors.black : Tone.night.side,
          body: showVideo ? _seen(ctx, people) : _heard(ctx, people),
        ));
      }),
    ),
  );

  /// Pictures in the middle, everything else above and below, so that nothing
  /// is ever in front of a face. A tap gives them the whole screen.
  Widget _seen(BuildContext ctx, List<Person> people) {
    final q = MediaQuery.of(ctx), x = Theme.of(ctx).textTheme;
    // With a screen reader there is no telling that a tap would bring them back.
    final bare = _bare && !q.accessibleNavigation && people.every((p) => p.connected);
    final time = q.disableAnimations ? Duration.zero : const Duration(milliseconds: 220);
    final top = q.viewPadding.top + 60, low = q.viewPadding.bottom + 88;
    final side = EdgeInsets.only(left: q.viewPadding.left, right: q.viewPadding.right);
    Widget chrome(Widget child) => IgnorePointer(ignoring: bare, child: ExcludeSemantics(excluding: bare, child: ExcludeFocus(excluding: bare, child: AnimatedOpacity(opacity: bare ? 0 : 1, duration: time, child: child))));
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: Stack(children: [
        Positioned(
          left: side.left + 8, right: side.right + 8, top: q.viewPadding.top, height: 60, //
          child: chrome(Row(children: [
            SizedBox(width: 48, child: _canLeave ? Tool('Back to chats', LucideIcons.minimize2, () => App.i.callAside.value = true, color: Colors.white) : null),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(_with, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                const SizedBox(height: s2),
                Semantics(
                  liveRegion: _news != null, //
                  child: Text(_news ?? _state, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall!.copyWith(color: Colors.white70, fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ]),
            ),
            SizedBox(width: 48, child: _adder()),
          ])),
        ),
        Positioned(
          left: side.left, right: side.right, bottom: q.viewPadding.bottom, height: 88, //
          child: chrome(CallDock(onAdd: _adding)),
        ),
        AnimatedPositioned(
          duration: time, curve: Curves.easeOutCubic, //
          left: side.left + (bare ? 0 : 6), right: side.right + (bare ? 0 : 6), top: bare ? 0 : top, bottom: bare ? 0 : low,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: () => setState(() => _bare = !bare), //
            child: Padding(
              // Clear of the camera hole, for our own picture at least.
              padding: EdgeInsets.only(top: bare && people.length > 1 ? q.viewPadding.top : 0),
              child: Stage(people: people, name: _name, tag: _tag, bare: bare),
            ),
          ),
        ),
        Positioned.fill(child: Cheers(name: _name)),
      ]),
    );
  }

  VoidCallback? get _adding => !_shut && c.canAdd ? _add : null;

  Widget? _adder() {
    // Not above the lock, where it would show who you know.
    if (_shut) return null;
    if (c.addingNow) return Tool('Stop adding', LucideIcons.userX, c.stopAdding, color: Colors.white);
    return c.canAdd ? Tool('Add someone', LucideIcons.userPlus, _add, color: Colors.white) : null;
  }

  Widget _heard(BuildContext ctx, List<Person> people) {
    final x = Theme.of(ctx).textTheme, top = MediaQuery.paddingOf(ctx).top;
    final several = c.phase == CallPhase.active && people.length > 1, one = _group && people.length != 1 || people.isEmpty ? null : people.first.uid;
    return Stack(fit: StackFit.expand, children: [
      SafeArea(
        child: Column(children: [
          const Spacer(flex: 2),
          if (several) Padding(padding: const EdgeInsets.symmetric(horizontal: s16), child: Wrap(alignment: WrapAlignment.center, spacing: s12, runSpacing: s24, children: [for (final p in people) _seat(ctx, p)]))
          else Voice(one ?? '', child: _Face(one == null ? _title : _name(one), id: one ?? c.chat ?? c.caller ?? '', group: _group, waiting: c.startedAt == null)),
          const SizedBox(height: s48),
          // Their names are under their faces already.
          if (!several || _group) Padding(padding: const EdgeInsets.symmetric(horizontal: s24), child: Text(_with, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: x.headlineSmall)),
          const SizedBox(height: s4),
          Semantics(liveRegion: c.phase != CallPhase.active, child: Text(_state, style: x.bodyMedium!.copyWith(color: Tone.night.quiet, fontFeatures: const [FontFeature.tabularFigures()]))),
          if (_news case final news?)
            Padding(padding: const EdgeInsets.fromLTRB(s24, s8, s24, 0), child: Semantics(liveRegion: true, child: Text(news, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: Colors.white)))),
          if (!several && people.any((p) => !p.mic || p.met && !p.connected))
            Padding(padding: const EdgeInsets.fromLTRB(s24, s12, s24, 0), child: Text([for (final p in people) _line(p)].join('\n'), textAlign: TextAlign.center, style: x.bodySmall)),
          const Spacer(flex: 3),
          if (c.phase == CallPhase.ringing) ...[
            Wrap(spacing: s8, runSpacing: s8, alignment: WrapAlignment.center, children: [
              if (c.video) _soft(LucideIcons.videoOff, 'Answer without camera', () => c.accept(camera: false)),
              if (!_shut && !_group && c.caller != null) _soft(LucideIcons.messageCircle, 'Reply', () => _reply(ctx)),
            ]),
            const SizedBox(height: s32),
            const Padding(padding: EdgeInsets.fromLTRB(s24, 0, s24, s32), child: AnswerKeys()),
          ] else
            Padding(padding: const EdgeInsets.only(bottom: s24), child: SizedBox(height: 88, child: CallDock(onAdd: _adding))),
        ]),
      ),
      if (_canLeave) Positioned(left: 12, top: top + 10, child: Tool('Back to chats', LucideIcons.minimize2, () => App.i.callAside.value = true, color: Colors.white)),
      if (_adder() case final add?) Positioned(right: 12, top: top + 10, child: add),
      if (c.cameraOn && c.phase != CallPhase.ringing) Positioned(right: s16, top: top + (c.startedAt == null ? s12 : s64), width: 96, height: 136, child: const SelfView(radius: r12, small: true)),
      if (kIsWeb)
        // Browsers play sound only through an element on the page.
        for (final p in people) Positioned(key: ObjectKey(p.video), left: 0, top: 0, width: 1, height: 1, child: RTCVideoView(p.video)),
      Positioned.fill(child: Cheers(name: _name)),
    ]);
  }

  String _line(Person p) => '${_tag(p.uid)}${!p.connected && p.met ? ', reconnecting' : !p.mic ? ', muted' : ''}';

  /// One of several people who only talk.
  Widget _seat(BuildContext ctx, Person p) {
    final x = Theme.of(ctx).textTheme;
    return Semantics(
      container: true, label: _line(p), excludeSemantics: true, //
      child: SizedBox(
        width: 108,
        child: Column(children: [
          Voice(p.uid, child: Opacity(opacity: p.connected ? 1 : .45, child: Avatar(_name(p.uid), id: p.uid, size: 96))),
          const SizedBox(height: s16),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (!p.mic) const Padding(padding: EdgeInsets.only(right: s4), child: Icon(LucideIcons.micOff, size: i12, color: Colors.white70)),
            Flexible(child: Text(_tag(p.uid), maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge)),
          ]),
          if (!p.connected) Text(p.met ? 'Reconnecting…' : 'Connecting…', style: x.labelSmall),
        ]),
      ),
    );
  }

  Widget _soft(IconData i, String label, VoidCallback f) => Squish(
    to: .95,
    child: TextButton.icon(
      onPressed: f, icon: Icon(i, size: i16), label: Text(label), //
      style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.white.withValues(alpha: .1), shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: s16), minimumSize: const Size(48, 46)),
    ),
  );

  /// Declines, and says why.
  Future<void> _reply(BuildContext ctx) async {
    const own = 'Write something else';
    final to = c.caller!, call = c.id;
    final s = await pickOne(ctx, const [
      Pick(LucideIcons.clock, 'Can’t talk now. I’ll call you back.', 'Can’t talk now. I’ll call you back.'),
      Pick(LucideIcons.footprints, 'On my way!', 'On my way!'),
      Pick(LucideIcons.messageCircleQuestionMark, 'Can’t talk now. What’s up?', 'Can’t talk now. What’s up?'),
      Pick(LucideIcons.pencil, own, own),
    ]);
    if (s == null || c.id != call || c.phase != CallPhase.ringing) return;
    await c.decline();
    if (s != own) {
      await App.i.engine.sendText(to, s);
    } else {
      App.i.onOpenChat?.call(to);
    }
  }
}

/// Picks someone to bring into the call, or back into it.
class _AddToCall extends StatefulWidget {
  const _AddToCall();
  @override
  State<_AddToCall> createState() => _AddToCallState();
}

class _AddToCallState extends State<_AddToCall> {
  ({List<Peer> missing, List<Peer> contacts})? _who;

  @override
  void initState() {
    super.initState();
    App.i.calls.addListener(_load); // People come and go meanwhile.
    _load();
  }

  Future<void> _load() async {
    final w = await App.i.calls.candidates();
    if (mounted) setState(() => _who = w);
  }

  @override
  void dispose() {
    App.i.calls.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = _who, c = App.i.calls, quiet = Theme.of(context).textTheme.bodySmall;
    // On its own, or a single person would melt into the heading for screen readers.
    Widget row(Peer p, String note) => Semantics(
      container: true, button: true, //
      child: ListTile(
        leading: Avatar(p.label, id: p.uid, size: 36), title: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis), //
        subtitle: note.isEmpty ? null : Text(note, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => Navigator.pop(context, p.uid),
      ),
    );
    return Panel(title: 'Add to call', children: [
      if (w != null && w.missing.isEmpty && w.contacts.isEmpty) const NobodyYet(),
      if (w != null && w.missing.isNotEmpty)
        Group(title: 'Not in the call', children: [for (final p in w.missing) row(p, c.isLost(p.uid) ? 'Lost connection. Tap to ring again.' : 'Tap to ring')]),
      if (w != null && w.contacts.isNotEmpty) ...[
        Group(title: 'People', children: [for (final p in w.contacts) row(p, p.about)]),
        Padding(padding: const EdgeInsets.fromLTRB(s16, s4, s16, s24), child: Text('Everyone in the call sees their name, and they see everyone’s. They don’t see any of your messages.', style: quiet)),
      ],
    ]);
  }
}

/// The other person. While we wait for an answer, thin rings spread from them.
class _Face extends StatefulWidget {
  const _Face(this.name, {required this.id, required this.group, required this.waiting});
  final String name, id;
  final bool group, waiting;
  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  void _run() {
    final still = MediaQuery.disableAnimationsOf(context);
    if (widget.waiting && !still) {
      if (!_a.isAnimating) _a.repeat();
    } else {
      _a.stop();
      _a.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(_Face old) {
    super.didUpdateWidget(old);
    if (old.waiting != widget.waiting) _run();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Rings(_a, widget.group),
    child: Avatar(widget.name, id: widget.id, size: 112, group: widget.group),
  );
}

class _Rings extends CustomPainter {
  _Rings(this.a, this.group) : super(repaint: a);
  final Animation<double> a;
  final bool group;
  @override
  void paint(Canvas c, Size s) {
    if (a.value == 0) return;
    for (final d in const [0.0, .5]) {
      final v = Curves.easeOut.transform((a.value + d) % 1), grow = 40 * v;
      final r = (Offset.zero & s).inflate(grow);
      c.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular((group ? s.width * .26 : s.width / 2) + grow)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: .34 * (1 - v)),
      );
    }
  }

  @override
  bool shouldRepaint(_Rings o) => false;
}
