import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'people.dart' show NobodyYet;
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

  @override
  void initState() {
    super.initState();
    c.addListener(_update);
    App.i.callAside.addListener(_aside);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    _load();
    _learn();
  }

  Future<void> _load() async {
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

  bool get _canLeave => !widget.overLock && c.phase != CallPhase.ringing;

  void _update() {
    if (!mounted) return;
    if (c.phase == CallPhase.idle) {
      c.removeListener(_update);
      if (widget.overLock) return;
      // The list of people to add may be open above us.
      final us = ModalRoute.of(context);
      Navigator.of(context)
        ..popUntil((r) => r == us || r.isFirst)
        ..pop(); // Not maybePop, which our PopScope would refuse.
      return;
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
    final who = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => _AddToCall({...c.people})));
    if (who == null) return;
    // What it is called may have changed since, or have been somebody else's word.
    _names.remove(who);
    await c.add(who);
  }

  @override
  void dispose() {
    c.removeListener(_update);
    App.i.callAside.removeListener(_aside);
    _tick?.cancel();
    super.dispose();
  }

  String get _state {
    if (c.phase == CallPhase.ringing) return c.video ? 'Incoming video call' : 'Incoming call';
    if (c.phase == CallPhase.calling) return 'Ringing…';
    if (c.startedAt == null) return 'Connecting…';
    if (c.others.isNotEmpty && c.others.every((o) => !o.connected)) return 'Reconnecting…';
    return span(DateTime.now().difference(c.startedAt!).inSeconds);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: c.phase == CallPhase.idle,
    onPopInvokedWithResult: (done, _) => !done && _canLeave ? App.i.callAside.value = true : null,
    child: Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value),
      child: Builder(builder: (ctx) {
        final x = Theme.of(ctx).textTheme;
        final people = c.others;
        final showVideo = c.video && people.any((p) => p.connected);
        return AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: Scaffold(
          backgroundColor: showVideo ? Colors.black : Tone.night.side,
          body: Stack(fit: StackFit.expand, children: [
            if (showVideo) _grid(people),
            SafeArea(
              child: Column(children: [
                const SizedBox(height: 20),
                if (!showVideo) ...[const Spacer(flex: 2), _Face(_group || people.isEmpty ? _title : _name(people.first.uid), id: _group || people.isEmpty ? c.chat ?? c.caller ?? '' : people.first.uid, group: _group, waiting: c.startedAt == null), const SizedBox(height: 52)],
                Padding(
                  // Clear of our own picture in the corner.
                  padding: EdgeInsets.symmetric(horizontal: showVideo ? 128 : 24),
                  child: Text(_with, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: showVideo ? x.titleMedium : x.headlineSmall),
                ),
                const SizedBox(height: 4),
                Semantics(liveRegion: c.phase != CallPhase.active, child: Text(_state, style: x.bodyMedium!.copyWith(color: showVideo ? Colors.white : Tone.night.quiet, fontFeatures: const [FontFeature.tabularFigures()]))),
                if (_news case final news?)
                  Padding(padding: EdgeInsets.fromLTRB(showVideo ? 128 : 24, 10, showVideo ? 128 : 24, 0), child: Semantics(liveRegion: true, child: Text(news, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: Colors.white)))),
                if (!showVideo && people.length > 1)
                  Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 0), child: Text(people.map((p) => _tag(p.uid)).join('\n'), textAlign: TextAlign.center, style: x.bodySmall)),
                const Spacer(flex: 3),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
                    decoration: BoxDecoration(color: Tone.night.raised.withValues(alpha: .92), borderRadius: BorderRadius.circular(22), border: Border.all(color: Tone.night.line)),
                    child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: c.phase == CallPhase.ringing ? _ringing() : _controls()),
                  ),
                ),
              ]),
            ),
            if (_canLeave)
              Positioned(
                left: 12, top: MediaQuery.paddingOf(ctx).top + 12, //
                child: Tool('Back to chats', LucideIcons.minimize2, () => App.i.callAside.value = true, color: Colors.white),
              ),
            if (c.video && c.cameraOn && c.phase != CallPhase.ringing)
              Positioned(
                right: 16, top: MediaQuery.paddingOf(ctx).top + 16, width: 104, height: 148, //
                child: Container(clipBehavior: Clip.antiAlias, decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)), foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .28))), child: RTCVideoView(c.local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
              ),
            if (kIsWeb && !showVideo)
              // Browsers play sound only through an element on the page.
              for (final p in people) Positioned(key: ObjectKey(p.video), left: 0, top: 0, width: 1, height: 1, child: RTCVideoView(p.video)),
          ]),
        ));
      }),
    ),
  );

  Widget _grid(List<({String uid, RTCVideoRenderer video, bool connected})> people) => LayoutBuilder(
    builder: (_, k) => Flex(
      direction: k.maxWidth > k.maxHeight ? Axis.horizontal : Axis.vertical,
      children: [
        // In a browser a view stays with the video it began with, so each needs
        // its own key: connections are replaced, and people leave.
        for (final p in people)
          Expanded(
            key: ObjectKey(p.video),
            child: Stack(fit: StackFit.expand, children: [
              RTCVideoView(p.video, objectFit: people.length == 1 && k.maxWidth > k.maxHeight ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
              if (people.length > 1) Positioned(left: 14, bottom: 14, right: 14, child: Text(_tag(p.uid), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)]))),
            ]),
          ),
      ],
    ),
  );

  static final _end = Tone.night.stop;

  List<Widget> _ringing() => [
    _Btn(LucideIcons.phoneOff, 'Decline', c.decline, bg: _end, fg: Colors.white),
    _Btn(c.video ? LucideIcons.video : LucideIcons.phone, 'Answer', c.accept, bg: Colors.white, fg: Colors.black),
  ];

  List<Widget> _controls() => [
    _Btn(c.micOn ? LucideIcons.mic : LucideIcons.micOff, c.micOn ? 'Mute' : 'Unmute', c.toggleMic, on: !c.micOn),
    if (c.video) _Btn(c.cameraOn ? LucideIcons.video : LucideIcons.videoOff, c.cameraOn ? 'Camera off' : 'Camera on', c.toggleCamera, on: !c.cameraOn),
    if (c.video && !kIsWeb) _Btn(LucideIcons.switchCamera, 'Flip', c.flipCamera),
    if (!kIsWeb) _Btn(LucideIcons.volume2, 'Speaker', c.toggleSpeaker, on: c.speaker),
    // Not above the lock, where it would show who you know.
    if (!widget.overLock && c.addingNow)
      _Btn(LucideIcons.userX, 'Cancel', c.stopAdding)
    else if (!widget.overLock && c.canAdd)
      _Btn(LucideIcons.userPlus, 'Add', _add),
    _Btn(LucideIcons.phoneOff, 'End', c.hangUp, bg: _end, fg: Colors.white),
  ];
}

/// Picks a contact to bring into the call.
class _AddToCall extends StatelessWidget {
  const _AddToCall(this.there);
  final Set<String> there;
  @override
  Widget build(BuildContext context) => Panel(title: 'Add to call', children: [
    Live(
      query: () => App.i.engine.peers('contact'),
      builder: (c, all) {
        final can = [for (final p in all) if (!there.contains(p.uid)) p];
        if (all.isEmpty) return const NobodyYet();
        final quiet = Theme.of(c).textTheme.bodySmall;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (can.isEmpty)
            Padding(padding: const EdgeInsets.all(20), child: Text('Everyone you have added is already here.', style: quiet))
          else ...[
            Group(title: 'People', children: [
              for (final p in can)
                // On its own, or a single person would melt into the heading for screen readers.
                Semantics(
                  container: true, button: true, //
                  child: ListTile(
                    leading: Avatar(p.label, id: p.uid, size: 38), title: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis), //
                    subtitle: p.about.isEmpty ? null : Text(p.about, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(c, p.uid),
                  ),
                ),
            ]),
            Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: Text('Everyone in the call sees their name, and they see everyone’s. They don’t see any of your messages.', style: quiet)),
          ],
        ]);
      },
    ),
  ]);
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

class _Btn extends StatelessWidget {
  const _Btn(this.icon, this.label, this.onTap, {this.on = false, this.bg, this.fg});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool on;
  final Color? bg, fg;
  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // The name is always written below, so a tooltip would only cover it.
      IconButton.filled(
        style: IconButton.styleFrom(backgroundColor: bg ?? (on ? Colors.white : Tone.night.fill), foregroundColor: fg ?? (on ? Colors.black : Colors.white), minimumSize: const Size(54, 54)),
        onPressed: onTap,
        icon: Icon(icon, size: 21, semanticLabel: label),
      ),
      const SizedBox(height: 6),
      ExcludeSemantics(child: Text(label, style: Theme.of(context).textTheme.labelSmall)),
    ]);
  }
}
