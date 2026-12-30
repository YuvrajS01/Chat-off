import 'dart:async';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'theme.dart';
import 'typing.dart';
import 'widgets.dart';

/// Two people hold their screens at the same time, and both phones beat like a
/// heart. Nothing of it is written down.
class TouchPage extends StatefulWidget {
  const TouchPage(this.chat, {super.key});
  final Chat chat;
  @override
  State<TouchPage> createState() => _TouchPageState();
}

class _TouchPageState extends State<TouchPage> with WidgetsBindingObserver {
  bool _on = false, _beat = false;
  Timer? _again, _heart, _second;
  late final StreamSubscription _sub;
  String get _id => widget.chat.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = App.i.engine.typing.where((c) => c == _id).listen((_) => _look());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed) _hold(false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub.cancel();
    _again?.cancel();
    _heart?.cancel();
    _second?.cancel();
    if (_on) unawaited(App.i.engine.touch(_id, false));
    super.dispose();
  }

  void _hold(bool on) {
    if (on == _on || !mounted) return;
    if (on && !App.i.engine.online) return toast(context, 'This needs internet');
    setState(() => _on = on);
    _again?.cancel();
    unawaited(App.i.engine.touch(_id, on));
    if (on) {
      feel();
      _again = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(App.i.engine.touch(_id, true)));
    }
    _look();
  }

  /// Starts or stops the beat, whichever side changed.
  void _look() {
    if (!mounted) return;
    final both = _on && App.i.engine.touchedIn(_id);
    if (both && _heart == null) {
      _thump();
      _heart = Timer.periodic(const Duration(milliseconds: 1000), (_) => _thump());
    } else if (!both) {
      _heart?.cancel();
      _second?.cancel();
      _heart = null;
      _beat = false;
    }
    setState(() {});
  }

  void _thump() {
    unawaited(HapticFeedback.heavyImpact());
    setState(() => _beat = true);
    _second = Timer(const Duration(milliseconds: 180), () {
      unawaited(HapticFeedback.mediumImpact());
      if (mounted) setState(() => _beat = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine, name = widget.chat.title;
    final them = e.touchedIn(_id), both = _on && them, still = MediaQuery.disableAnimationsOf(context);
    final quick = still ? Duration.zero : const Duration(milliseconds: 160);
    final says = both ? 'You are both here' : _on ? 'Waiting for $name' : them ? '$name is holding' : 'Hold the circle';
    Widget face(String who, String id, bool on) => AnimatedOpacity(duration: quick, opacity: on ? 1 : .4, child: Avatar(who, id: id, size: s64));
    return Panel(title: 'Touch', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16, vertical: s24),
        child: Column(children: [
          // They move together once both are there.
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            face(e.name, e.uid, _on),
            AnimatedContainer(duration: quick, width: both ? s4 : s40),
            face(name, _id, them),
          ]),
          const SizedBox(height: s40),
          Semantics(
            button: true, toggled: _on, label: 'Hold your screen', onTap: () => _hold(!_on), //
            child: Listener(
              onPointerDown: (_) => _hold(true), onPointerUp: (_) => _hold(false), onPointerCancel: (_) => _hold(false), //
              // Takes the finger for itself, or the page would scroll away under it.
              child: GestureDetector(
                behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onVerticalDragStart: (_) {}, onHorizontalDragStart: (_) {}, //
                child: AnimatedScale(
                  duration: quick, curve: Curves.easeOut, scale: still ? 1 : _beat ? 1.08 : _on ? .96 : 1, //
                  child: AnimatedContainer(
                    duration: quick, width: 208, height: 208, //
                    decoration: BoxDecoration(shape: BoxShape.circle, color: both ? t.signal : t.fill, border: Border.all(width: 2, color: _on || them ? t.signal : t.line)),
                    child: Icon(both ? LucideIcons.heart : LucideIcons.fingerprintPattern, size: s64, color: both ? t.paper : _on || them ? t.signal : t.quiet),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: s32),
          Semantics(liveRegion: true, child: Text(says, textAlign: TextAlign.center, style: x.titleLarge)),
          const SizedBox(height: s8),
          Text('When you both hold it at the same time, both phones beat like a heart. $name needs to have your chat open. Nothing is saved.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
        ]),
      ),
    ]);
  }
}

/// Says in the chat that the other one is holding their screen.
class TouchHint extends StatelessWidget {
  const TouchHint(this.chat, {super.key});
  final Chat chat;
  @override
  Widget build(BuildContext context) => Typing(chat.id, builder: (c, _) {
    final t = Tone.of(c);
    if (chat.isGroup || !App.i.engine.touchedIn(chat.id)) return const SizedBox(width: double.infinity);
    return Padding(
      padding: const EdgeInsets.only(bottom: s8),
      child: Center(
        child: FilledButton.icon(
          onPressed: () => go(c, TouchPage(chat)),
          icon: Icon(LucideIcons.fingerprintPattern, size: i20, color: t.onMain),
          label: Text('${chat.title} is holding their screen', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  });
}
