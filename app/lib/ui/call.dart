import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'theme.dart';
import 'widgets.dart';

/// Filled with the other person's colour until there is video to show.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final c = App.i.calls;
  String _title = '';
  late final _hue = Hue.of(c.chat ?? '');
  bool _group = false;
  final _names = <String, String>{};
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    c.addListener(_update);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    _load();
  }

  Future<void> _load() async {
    if (c.chat == null) return;
    final k = await App.i.engine.chat(c.chat!);
    _title = k?.title ?? '';
    _group = k?.isGroup ?? false;
    if (_title.isEmpty && c.caller != null) _title = (await App.i.engine.peer(c.caller!))?.label ?? '';
    if (mounted) setState(() {});
  }

  void _update() {
    if (!mounted) return;
    if (c.phase == CallPhase.idle) {
      c.removeListener(_update);
      Navigator.of(context).pop(); // Not maybePop, which our PopScope would refuse.
      return;
    }
    for (final o in c.others) {
      if (!_names.containsKey(o.uid)) {
        _names[o.uid] = '';
        App.i.engine.peer(o.uid).then((p) => mounted ? setState(() => _names[o.uid] = p?.label ?? '') : null);
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_update);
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
    child: Theme(
      data: buildTheme(Brightness.dark),
      child: Builder(builder: (ctx) {
        final x = Theme.of(ctx).textTheme;
        final people = c.others;
        final showVideo = c.video && people.any((p) => p.connected);
        return Scaffold(
          backgroundColor: showVideo ? Colors.black : _hue.deep,
          body: Stack(fit: StackFit.expand, children: [
            if (showVideo) _grid(people),
            SafeArea(
              child: Column(children: [
                const SizedBox(height: 20),
                if (!showVideo) ...[const Spacer(flex: 2), _Face(_title, _hue, group: _group, waiting: c.startedAt == null), const SizedBox(height: 36)],
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(_title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: (showVideo ? x.titleLarge! : x.displaySmall!).copyWith(color: Colors.white)),
                ),
                const SizedBox(height: 4),
                Semantics(liveRegion: c.phase != CallPhase.active, child: Text(_state, style: x.bodyLarge!.copyWith(color: Colors.white.withValues(alpha: .85), fontFeatures: const [FontFeature.tabularFigures()]))),
                if (!showVideo && people.length > 1)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text(people.map((p) => _names[p.uid] ?? '').join(', '), style: x.bodyMedium!.copyWith(color: Colors.white.withValues(alpha: .85)))),
                const Spacer(flex: 3),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
                  child: Wrap(spacing: 14, runSpacing: 12, alignment: WrapAlignment.center, children: c.phase == CallPhase.ringing ? _ringing() : _controls()),
                ),
              ]),
            ),
            if (c.video && c.cameraOn && c.phase != CallPhase.ringing)
              Positioned(
                right: 16, top: MediaQuery.paddingOf(ctx).top + 16, width: 104, height: 148, //
                child: ClipRRect(borderRadius: BorderRadius.circular(26), child: RTCVideoView(c.local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
              ),
            if (kIsWeb && !showVideo)
              // Browsers play sound only through an element on the page.
              for (final p in people) Positioned(left: 0, top: 0, width: 1, height: 1, child: RTCVideoView(p.video)),
          ]),
        );
      }),
    ),
  );

  Widget _grid(List<({String uid, RTCVideoRenderer video, bool connected})> people) => LayoutBuilder(
    builder: (_, k) => Flex(
      direction: k.maxWidth > k.maxHeight ? Axis.horizontal : Axis.vertical,
      children: [
        for (final p in people)
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              RTCVideoView(p.video, objectFit: people.length == 1 && k.maxWidth > k.maxHeight ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
              if (people.length > 1) Positioned(left: 14, bottom: 14, child: Text(_names[p.uid] ?? '', style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)]))),
            ]),
          ),
      ],
    ),
  );

  static const _end = Color(0xFFD42A45);

  List<Widget> _ringing() => [
    _Btn(Icons.call_end_rounded, 'Decline', c.decline, bg: _end, fg: Colors.white),
    _Btn(c.video ? Icons.videocam_rounded : Icons.call_rounded, 'Answer', c.accept, bg: Tone.mint, fg: Tone.evergreen),
  ];

  List<Widget> _controls() => [
    _Btn(c.micOn ? Icons.mic_rounded : Icons.mic_off_rounded, c.micOn ? 'Mute' : 'Unmute', c.toggleMic, on: !c.micOn),
    if (c.video) _Btn(c.cameraOn ? Icons.videocam_rounded : Icons.videocam_off_rounded, c.cameraOn ? 'Camera off' : 'Camera on', c.toggleCamera, on: !c.cameraOn),
    if (c.video && !kIsWeb) _Btn(Icons.cameraswitch_rounded, 'Flip', c.flipCamera),
    if (!kIsWeb) _Btn(Icons.volume_up_rounded, 'Speaker', c.toggleSpeaker, on: c.speaker),
    _Btn(Icons.call_end_rounded, 'End', c.hangUp, bg: _end, fg: Colors.white),
  ];
}

/// Their shape, large. While we wait for an answer, a second one leans out
/// from behind it and back.
class _Face extends StatefulWidget {
  const _Face(this.name, this.hue, {required this.group, required this.waiting});
  final String name;
  final Hue hue;
  final bool group, waiting;
  @override
  State<_Face> createState() => _FaceState();
}

class _FaceState extends State<_Face> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  void _run() {
    final still = MediaQuery.disableAnimationsOf(context);
    if (widget.waiting && !still) {
      if (!_a.isAnimating) _a.repeat(reverse: true);
    } else {
      _a.animateTo(0, duration: const Duration(milliseconds: 250));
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
  Widget build(BuildContext context) {
    const size = 168.0;
    final square = widget.group ? const {Corner.bottomLeft, Corner.topRight} : const {Corner.bottomLeft};
    Widget shape(Color c, [Widget? child]) => Container(
      width: size, height: size, alignment: Alignment.center, //
      decoration: BoxDecoration(color: c, borderRadius: leaf(size, square: square, tip: 12)),
      child: child,
    );
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _a,
        builder: (_, _) {
          final v = Curves.easeInOut.transform(_a.value);
          return Stack(clipBehavior: Clip.none, children: [
            Transform.translate(offset: Offset(34 * v, -26 * v), child: shape(widget.hue.pale.withValues(alpha: .28))),
            shape(
              widget.hue.pale,
              Text(widget.name.trim().isEmpty ? '?' : widget.name.trim().characters.first.toUpperCase(), textScaler: TextScaler.noScaling, style: TextStyle(fontFamily: 'Gabarito', fontSize: 78, height: 1, fontWeight: FontWeight.w600, color: widget.hue.deep)),
            ),
          ]);
        },
      ),
    );
  }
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
        style: IconButton.styleFrom(backgroundColor: bg ?? (on ? Colors.white : const Color(0x40FFFFFF)), foregroundColor: fg ?? (on ? Colors.black : Colors.white), minimumSize: const Size(64, 64)),
        onPressed: onTap,
        icon: Icon(icon, size: 28, semanticLabel: label),
      ),
      const SizedBox(height: 6),
      ExcludeSemantics(child: Text(label, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: Colors.white))),
    ]);
  }
}
