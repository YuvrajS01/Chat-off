import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import '../platform/platform.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// The green of answering, also under the call bar. White reads on it at 5:1.
const callGreen = Color(0xFF15803D);

/// A round button of a call. Lit up while what it stands for is [on].
class CallKey extends StatelessWidget {
  const CallKey(this.icon, this.label, this.onTap, {super.key, this.on = false, this.bg, this.fg, this.named = false, this.size = 56, this.wide = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool on, named, wide;
  final Color? bg, fg;
  final double size;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final button = Squish(
      child: IconButton(
        onPressed: onTap == null
            ? null
            : () {
                feel();
                onTap!();
              },
        tooltip: named ? null : label, //
        style: IconButton.styleFrom(
          backgroundColor: bg ?? (on ? Colors.white : Colors.white.withValues(alpha: .13)), foregroundColor: fg ?? (on ? Colors.black : Colors.white), //
          disabledBackgroundColor: Colors.white.withValues(alpha: .06), disabledForegroundColor: Colors.white38,
          fixedSize: Size(wide ? size * 1.32 : size, size), minimumSize: Size.zero, padding: EdgeInsets.zero, shape: const StadiumBorder(),
        ),
        // The new icon pops into the place of the old one.
        icon: AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 220), switchInCurve: Curves.easeOutBack, //
          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a.drive(Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut))), child: w)),
          child: Icon(icon, key: ValueKey(icon), size: size * .4, semanticLabel: named ? label : null),
        ),
      ),
    );
    // With the name written below, a tooltip would only cover it.
    return named
        ? Column(mainAxisSize: MainAxisSize.min, children: [
            button,
            const SizedBox(height: s8),
            ExcludeSemantics(child: Text(label, maxLines: 1, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: Colors.white))),
          ])
        : button;
  }
}

/// What there is to press during a call, in one floating piece.
class CallDock extends StatelessWidget {
  const CallDock({super.key, required this.onAdd});

  /// Null when nobody can be added.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final c = App.i.calls;
    return LayoutBuilder(builder: (context, k) {
      final talking = c.startedAt != null, wide = k.maxWidth > 560;
      final keys = <(IconData, String, VoidCallback?, bool)>[
        (c.micOn ? LucideIcons.mic : LucideIcons.micOff, c.micOn ? 'Mute' : 'Unmute', c.toggleMic, !c.micOn),
        (c.cameraOn ? LucideIcons.video : LucideIcons.videoOff, c.cameraOn ? 'Camera off' : 'Camera on', c.sharing || !c.open ? null : c.toggleCamera, false),
        if (!kIsWeb && c.cameraOn) (LucideIcons.switchCamera, 'Flip camera', c.flipCamera, false),
        if (!kIsWeb && !c.cameraOn) (LucideIcons.volume2, 'Speaker', c.toggleSpeaker, c.speaker),
        if (wide && canShare) (LucideIcons.monitorUp, c.sharing ? 'Stop sharing' : 'Share screen', talking ? (c.sharing ? c.stopSharing : c.share) : null, c.sharing),
        (LucideIcons.ellipsis, 'More', talking ? () => _more(context, wide: wide) : null, false),
      ];
      const gap = 8.0, pad = 8.0;
      // All of them fit on the narrowest phone, and stay large enough to hit.
      final n = keys.length + 1.32, size = min(56.0, (k.maxWidth - 24 - pad * 2 - gap * keys.length) / n).floorToDouble();
      return Center(
        child: Container(
          padding: const EdgeInsets.all(pad),
          decoration: BoxDecoration(color: const Color(0xFF1E1E1E), borderRadius: BorderRadius.circular(size), border: Border.all(color: Colors.white.withValues(alpha: .1))),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: gap, children: [
            for (final (icon, label, f, on) in keys) CallKey(icon, label, f, on: on, size: size),
            CallKey(LucideIcons.phoneOff, 'End', c.hangUp, bg: Tone.night.stop, fg: Colors.white, size: size, wide: true),
          ]),
        ),
      );
    });
  }

  Future<void> _more(BuildContext context, {required bool wide}) async {
    final c = App.i.calls;
    void Function()? next;
    await popover<void>(context, (s) => _More(
      onAdd: onAdd, share: canShare && !wide, //
      then: (f) {
        next = f;
        Navigator.pop(s);
      },
    ), width: 320, lift: 150);
    // Once it is closed: the system may be about to ask something.
    if (c.phase == CallPhase.active) next?.call();
  }
}

/// Emoji to send, and what is needed less often.
class _More extends StatelessWidget {
  const _More({required this.onAdd, required this.share, required this.then});
  final VoidCallback? onAdd;
  final bool share;
  final void Function(VoidCallback) then;

  static const quick = ['❤️', '😂', '👍', '👏', '😮', '🎉'];

  @override
  Widget build(BuildContext context) {
    final c = App.i.calls, x = Theme.of(context).textTheme, t = Tone.of(context);
    Widget row(IconData i, String title, String note, VoidCallback f, {bool? on}) => ListTile(
      leading: Icon(i, size: i20), title: Text(title), subtitle: Text(note, style: x.bodySmall), //
      trailing: on == null ? null : ExcludeSemantics(child: Switch(value: on, onChanged: (_) => f())), onTap: f,
    );
    return ListenableBuilder(listenable: c, builder: (_, _) => SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(s12, s8, s12, s8),
          child: Row(children: [
            for (final e in quick)
              Expanded(
                child: Squish(
                  child: Semantics(
                    button: true, label: 'Send $e to everyone', excludeSemantics: true, onTap: () => c.cheer(e), //
                    child: InkResponse(
                      radius: r24,
                      onTap: () {
                        feel();
                        c.cheer(e); // Stays open, as one is rarely enough.
                      },
                      child: Container(height: 48, alignment: Alignment.center, child: Text(e, style: const TextStyle(fontSize: i24, height: 1.1))),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        Divider(color: t.line),
        if (share)
          c.sharing
              ? row(LucideIcons.monitorOff, 'Stop sharing', 'They see your whole screen just now', () => then(c.stopSharing))
              : row(LucideIcons.monitorUp, 'Share your screen', kIsWeb ? 'You choose what they see' : 'They never see your chats in Tacitly', () => then(c.share)),
        if (!kIsWeb && c.cameraOn) row(LucideIcons.volume2, 'Speaker', c.speaker ? 'Everyone nearby can hear them' : 'Only you can hear them', c.toggleSpeaker, on: c.speaker),
        if (onAdd != null) row(LucideIcons.userPlus, 'Add someone', 'Up to ${Calls.maxPeople} people can talk together', () => then(onAdd!)),
        if (kIsWeb || onAdd == null) const SizedBox(height: s4),
        const SizedBox(height: s4),
      ]),
    ));
  }
}

/// Emoji that people send during a call. They drift up along the sides, clear
/// of most faces, with the name of whoever sent them.
class Cheers extends StatefulWidget {
  const Cheers({super.key, required this.name});
  final String Function(String uid) name;
  @override
  State<Cheers> createState() => _CheersState();
}

typedef _Cheer = ({int n, String emoji, String from, double x, double sway, DateTime at});

class _CheersState extends State<Cheers> with SingleTickerProviderStateMixin {
  static const _life = Duration(milliseconds: 3000);
  late final _a = AnimationController(vsync: this, duration: const Duration(seconds: 1));
  late final StreamSubscription _sub;
  final _up = <_Cheer>[], _r = Random();
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _sub = App.i.calls.cheers.stream.listen((c) {
      if (!mounted || _up.length > 24) return;
      final mine = c.uid == App.i.engine.uid;
      final x = _r.nextDouble() * .2;
      setState(() => _up.add((n: _n++, emoji: c.emoji, from: mine ? '' : widget.name(c.uid), x: _n.isEven ? .04 + x : .64 + x, sway: _r.nextDouble() * 2 - 1, at: DateTime.now())));
      if (!_a.isAnimating) _a.repeat();
    });
    _a.addListener(() {
      final now = DateTime.now();
      if (_up.any((c) => now.difference(c.at) > _life)) setState(() => _up.removeWhere((c) => now.difference(c.at) > _life));
      if (_up.isEmpty) _a.stop();
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: LayoutBuilder(builder: (_, k) => AnimatedBuilder(animation: _a, builder: (_, _) => Stack(children: [
        for (final c in _up)
          () {
            final u = (DateTime.now().difference(c.at).inMilliseconds / _life.inMilliseconds).clamp(0.0, 1.0);
            final rise = still ? .3 : Curves.easeOut.transform(u) * .62;
            return Positioned(
              key: ValueKey(c.n), left: c.x * k.maxWidth + (still ? 0 : sin(u * 7 + c.sway * 3) * 14), bottom: 110 + rise * k.maxHeight, //
              child: Opacity(
                opacity: u < .1 ? u * 10 : (u > .75 ? (1 - u) * 4 : 1),
                child: Transform.scale(
                  scale: still ? 1 : (u < .12 ? Curves.easeOutBack.transform(u / .12) : 1),
                  child: Semantics(
                    liveRegion: true, label: c.from.isEmpty ? null : '${c.from}: ${c.emoji}', excludeSemantics: true, //
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(c.emoji, style: const TextStyle(fontSize: s40, height: 1.2)),
                      if (c.from.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: s8, vertical: s4), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(r8)), //
                          child: Text(c.from, style: Theme.of(context).textTheme.labelSmall!.copyWith(color: Colors.white)),
                        ),
                    ]),
                  ),
                ),
              ),
            );
          }(),
      ]))),
    );
  }
}

/// The two big buttons while it rings. Answer breathes, so it is found at once.
class AnswerKeys extends StatefulWidget {
  const AnswerKeys({super.key});
  @override
  State<AnswerKeys> createState() => _AnswerKeysState();
}

class _AnswerKeysState extends State<AnswerKeys> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _a
        ..stop()
        ..value = 0;
    } else if (!_a.isAnimating) {
      _a.repeat();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = App.i.calls;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        CallKey(LucideIcons.phoneOff, 'Decline', c.decline, bg: Tone.night.stop, fg: Colors.white, named: true, size: 76),
        AnimatedBuilder(
          animation: _a,
          builder: (_, child) {
            final v = _a.value, shake = v < .45 ? sin(v / .45 * pi * 6) * .09 * (1 - v / .45) : 0.0;
            return CustomPaint(painter: _Halo(v), child: Transform.rotate(angle: shake, child: child));
          },
          child: CallKey(c.video ? LucideIcons.video : LucideIcons.phone, 'Answer', c.accept, bg: callGreen, fg: Colors.white, named: true, size: 76),
        ),
      ]),
    );
  }
}

class _Halo extends CustomPainter {
  const _Halo(this.v);
  final double v;
  @override
  void paint(Canvas c, Size s) {
    if (v == 0) return;
    // Around the button, not the name below it.
    final at = Offset(s.width / 2, 38), u = Curves.easeOut.transform(v);
    c.drawCircle(at, 38 + 22 * u, Paint()..color = const Color(0xFF22A559).withValues(alpha: .42 * (1 - u)));
  }

  @override
  bool shouldRepaint(_Halo o) => o.v != v;
}

/// Somebody else calls while we talk. Shown above whichever page is open.
class WaitingGate extends StatelessWidget {
  const WaitingGate({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
    child,
    ListenableBuilder(
      listenable: Listenable.merge([App.i.calls, App.i.pip]),
      builder: (c, _) {
        final w = App.i.pip.value ? null : App.i.calls.waiting, still = MediaQuery.disableAnimationsOf(c);
        return AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 320), switchInCurve: Curves.easeOutBack, //
          transitionBuilder: (w, a) => SlideTransition(position: a.drive(Tween(begin: const Offset(0, -1), end: Offset.zero)), child: w),
          layoutBuilder: (now, old) => Stack(alignment: Alignment.topCenter, children: [...old, ?now]),
          child: w == null ? const SizedBox.shrink() : _WaitingCard(w, key: ValueKey(w.uid)),
        );
      },
    ),
  ]);
}

class _WaitingCard extends StatefulWidget {
  const _WaitingCard(this.w, {super.key});
  final Waiting w;
  @override
  State<_WaitingCard> createState() => _WaitingCardState();
}

class _WaitingCardState extends State<_WaitingCard> {
  String _name = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final e = App.i.engine, g = widget.w.group;
    final who = (await e.peer(widget.w.uid))?.label ?? 'Someone', where = g == null ? null : (await e.chat(g))?.title;
    if (mounted) setState(() => _name = where == null ? who : '$who, in $where');
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.w, c = App.i.calls;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(s12, s8, s12, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Theme(
            data: buildTheme(Brightness.dark, App.i.accent.value),
            child: Builder(builder: (context) {
              final x = Theme.of(context).textTheme;
              return Material(
                color: const Color(0xFF1E1E1E), elevation: 12, clipBehavior: Clip.antiAlias, //
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r24), side: BorderSide(color: Colors.white.withValues(alpha: .14))),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(s12, s8, s12, s8),
                  child: Row(children: [
                    Avatar(_name, id: w.group ?? w.uid, size: 40, group: w.group != null),
                    const SizedBox(width: s12),
                    Expanded(
                      child: Semantics(
                        container: true, liveRegion: true,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                          Text('${w.video ? 'Video call' : 'Calling you'}${w.more == 0 ? '' : ', with ${w.more} more'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall),
                        ]),
                      ),
                    ),
                    const SizedBox(width: s8),
                    _key(LucideIcons.phoneOff, 'Decline', Tone.night.stop, c.declineWaiting),
                    const SizedBox(width: s8),
                    _key(LucideIcons.phoneForwarded, 'End this call and answer', callGreen, App.i.answerWaiting),
                  ]),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  // There is no layer for tooltips up here.
  Widget _key(IconData i, String label, Color bg, VoidCallback f) => Squish(
    child: IconButton(
      onPressed: f, icon: Icon(i, size: i20, semanticLabel: label), //
      style: IconButton.styleFrom(backgroundColor: bg, foregroundColor: Colors.white, fixedSize: const Size(50, 50)),
    ),
  );
}
