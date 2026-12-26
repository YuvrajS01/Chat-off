import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'theme.dart';
import 'widgets.dart';

/// Always dark, so faces and controls stand out in any light.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final c = App.i.calls;
  String _title = '';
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
    _title = (await App.i.engine.chat(c.chat!))?.title ?? '';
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
          body: Stack(fit: StackFit.expand, children: [
            if (showVideo) _grid(people),
            SafeArea(
              child: Column(children: [
                const SizedBox(height: 28),
                if (!showVideo) ...[const Spacer(), Avatar(_title, size: 116), const SizedBox(height: 24)],
                Text(_title, style: showVideo ? x.titleMedium : x.headlineSmall),
                const SizedBox(height: 4),
                Semantics(liveRegion: c.phase != CallPhase.active, child: Text(_state, style: x.bodyMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
                if (!showVideo && people.length > 1)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text(people.map((p) => _names[p.uid] ?? '').join(', '), style: x.bodySmall)),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 36),
                  child: Wrap(spacing: 18, runSpacing: 12, alignment: WrapAlignment.center, children: c.phase == CallPhase.ringing ? _ringing() : _controls()),
                ),
              ]),
            ),
            if (c.video && c.cameraOn && c.phase != CallPhase.ringing)
              Positioned(
                right: 16, top: MediaQuery.paddingOf(ctx).top + 16, width: 104, height: 148, //
                child: ClipRRect(borderRadius: BorderRadius.circular(16), child: RTCVideoView(c.local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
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

  List<Widget> _ringing() => [
    _Btn(Icons.call_end, 'Decline', c.decline, bg: Tone.dark.danger, fg: Tone.onAccent),
    _Btn(c.video ? Icons.videocam : Icons.call, 'Answer', c.accept, bg: Tone.accent, fg: Tone.onAccent),
  ];

  List<Widget> _controls() => [
    _Btn(c.micOn ? Icons.mic : Icons.mic_off, c.micOn ? 'Mute' : 'Unmute', c.toggleMic, on: !c.micOn),
    if (c.video) _Btn(c.cameraOn ? Icons.videocam : Icons.videocam_off, c.cameraOn ? 'Camera off' : 'Camera on', c.toggleCamera, on: !c.cameraOn),
    if (c.video && !kIsWeb) _Btn(Icons.cameraswitch_outlined, 'Flip', c.flipCamera),
    if (!kIsWeb) _Btn(Icons.volume_up_outlined, 'Speaker', c.toggleSpeaker, on: c.speaker),
    _Btn(Icons.call_end, 'End', c.hangUp, bg: Tone.dark.danger, fg: Tone.onAccent),
  ];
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
    final t = Tone.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      IconButton.filled(
        tooltip: label,
        style: IconButton.styleFrom(backgroundColor: bg ?? (on ? t.ink : t.surface), foregroundColor: fg ?? (on ? t.paper : t.ink), minimumSize: const Size(62, 62)),
        onPressed: onTap,
        icon: Icon(icon, size: 26),
      ),
      const SizedBox(height: 6),
      ExcludeSemantics(child: Text(label, style: Theme.of(context).textTheme.labelSmall)),
    ]);
  }
}
