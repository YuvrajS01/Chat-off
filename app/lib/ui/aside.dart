import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'dock.dart' show callGreen;
import 'stage.dart';
import 'theme.dart';
import 'widgets.dart';

/// Keeps a call in reach while other pages are open: a bar above the app, and
/// the other person's picture in a corner during a video call.
class CallAside extends StatefulWidget {
  const CallAside({super.key, required this.child});
  final Widget child;
  @override
  State<CallAside> createState() => _CallAsideState();
}

class _CallAsideState extends State<CallAside> {
  final c = App.i.calls;
  Timer? _tick;
  String _title = '';
  Offset _at = const Offset(16, 72); // From the right and top, clear of the newest messages.

  @override
  void initState() {
    super.initState();
    App.i.callAside.addListener(_update);
    c.addListener(_update);
  }

  void _update() {
    if (!mounted) return;
    final on = App.i.callAside.value;
    if (on && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
      _title = '';
      if (c.chat != null) App.i.engine.chat(c.chat!).then((k) => mounted && (c.guests.isEmpty || c.others.isEmpty) ? setState(() => _title = k?.title ?? '') : null);
    } else if (!on) {
      _tick?.cancel();
      _tick = null;
    }
    // People may have been brought in, and whoever it began with may have left.
    final there = c.others;
    if (on && c.guests.isNotEmpty && there.isNotEmpty) {
      c.nameOf(there.first.uid).then((n) => mounted ? setState(() => _title = there.length == 1 ? n : '$n +${there.length - 1}') : null);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _tick?.cancel();
    App.i.callAside.removeListener(_update);
    c.removeListener(_update);
    super.dispose();
  }

  void _back() => App.i.callAside.value = false;

  @override
  Widget build(BuildContext context) {
    final on = App.i.callAside.value, q = MediaQuery.of(context), people = c.others;
    final seen = c.pictures ? foremost(people) : null;
    // The same shape either way, or the pages inside would start over.
    return Column(children: [
      if (on) _bar(context, q.padding.top) else const SizedBox.shrink(),
      Expanded(
        child: MediaQuery(
          data: on ? q.copyWith(size: Size(q.size.width, q.size.height - q.padding.top - _height), padding: q.padding.copyWith(top: 0), viewPadding: q.viewPadding.copyWith(top: 0)) : q,
          child: Stack(children: [
            // Pages hide whatever was drawn before them from screen readers. This
            // boundary keeps the bar above out of that.
            Positioned.fill(child: Semantics(container: true, explicitChildNodes: true, child: widget.child)),
            if (on && seen != null)
              Positioned(
                right: _at.dx.clamp(8, q.size.width - 118), top: _at.dy.clamp(8, q.size.height - 260), width: 110, height: 156, //
                child: Semantics(
                  container: true, button: true, label: 'Return to the call', excludeSemantics: true, onTap: _back, //
                  child: GestureDetector(
                    onTap: _back,
                    onPanUpdate: (d) => setState(() => _at = Offset((_at.dx - d.delta.dx).clamp(8, q.size.width - 118), (_at.dy + d.delta.dy).clamp(8, q.size.height - 260))),
                    child: Container(
                      clipBehavior: Clip.antiAlias, //
                      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(r12), boxShadow: Tone.night.shadow),
                      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(r12), border: Border.all(color: Colors.white.withValues(alpha: .28))),
                      child: IgnorePointer(child: Tile(seen, key: ObjectKey(seen.video), name: _title, radius: 0)),
                    ),
                  ),
                ),
              ),
            if (on && kIsWeb)
              // Browsers play sound only through an element on the page.
              for (final p in people)
                if (p.uid != seen?.uid) Positioned(key: ObjectKey(p.video), left: 0, top: 0, width: 1, height: 1, child: RTCVideoView(p.video)),
          ]),
        ),
      ),
    ]);
  }

  static const _height = 44.0;

  Widget _bar(BuildContext context, double top) {
    final x = Theme.of(context).textTheme, white = x.labelLarge!.copyWith(color: Colors.white);
    final time = c.startedAt == null ? (c.phase == CallPhase.calling ? 'Ringing…' : 'Connecting…') : span(DateTime.now().difference(c.startedAt!).inSeconds);
    Widget key(String label, IconData icon, VoidCallback f, {bool on = false}) => IconButton(
      onPressed: f, icon: Icon(icon, size: i16, semanticLabel: label), //
      style: IconButton.styleFrom(fixedSize: const Size(44, 36), minimumSize: Size.zero, padding: EdgeInsets.zero, foregroundColor: on ? Colors.black : Colors.white, backgroundColor: on ? Colors.white : null, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r8))),
    );
    return Material(
      color: callGreen,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: SizedBox(
          height: _height,
          child: Row(children: [
            Expanded(
              child: Semantics(
                container: true, button: true, label: 'Return to the call with $_title', excludeSemantics: true, onTap: _back, //
                child: InkWell(
                  onTap: _back,
                  child: SizedBox(
                    height: _height,
                    child: Row(children: [
                      const SizedBox(width: s16),
                      Icon(c.sharing ? LucideIcons.monitorUp : (c.pictures ? LucideIcons.video : LucideIcons.phone), size: i16, color: Colors.white),
                      const SizedBox(width: s8),
                      Flexible(child: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: white)),
                      const SizedBox(width: s8),
                      Text(time, style: white.copyWith(fontWeight: FontWeight.w400, fontFeatures: const [FontFeature.tabularFigures()])),
                    ]),
                  ),
                ),
              ),
            ),
            if (c.sharing) key('Stop sharing your screen', LucideIcons.monitorOff, c.stopSharing, on: true),
            key(c.micOn ? 'Mute' : 'Unmute', c.micOn ? LucideIcons.mic : LucideIcons.micOff, c.toggleMic, on: !c.micOn),
            key('End call', LucideIcons.phoneOff, c.hangUp),
            const SizedBox(width: s8),
          ]),
        ),
      ),
    );
  }

}
