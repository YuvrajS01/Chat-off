import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'call.dart';
import 'theme.dart';
import 'widgets.dart';

/// Covers everything until the phone's own lock is passed. A call may still be
/// answered, as with any phone, but it is drawn above the cover, so nothing
/// that happens underneath can show.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> {
  // Never in front of a call. It is asked for when the call ends.
  void _ask() {
    final want = App.i.locked.value && App.i.calls.phase == CallPhase.idle;
    if (want == _wanted) return;
    _wanted = want;
    if (want) WidgetsBinding.instance.addPostFrameCallback((_) => App.i.unlock());
  }

  bool _wanted = false;

  @override
  void initState() {
    super.initState();
    App.i.locked.addListener(_ask);
    App.i.calls.addListener(_ask);
    // A call that woke the app comes before the lock.
    App.i.resumeRinging().catchError((_) {}).whenComplete(_ask);
  }

  @override
  void dispose() {
    App.i.locked.removeListener(_ask);
    App.i.calls.removeListener(_ask);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.locked, App.i.calls, App.i.behindLock]),
    builder: (c, _) {
      final shut = App.i.locked.value, call = App.i.calls.phase != CallPhase.idle;
      final x = Theme.of(c).textTheme, t = Tone.of(c);
      return Stack(children: [
        // Kept in place underneath, so nothing is lost by locking.
        ExcludeSemantics(excluding: shut, child: ExcludeFocus(excluding: shut, child: widget.child)),
        if (shut)
          Positioned.fill(
            child: ExcludeSemantics(excluding: call, child: Material(
              color: t.paper,
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Mark(size: 52),
                  const SizedBox(height: 24),
                  Text('Tacitly is locked', style: x.titleLarge),
                  const SizedBox(height: 20),
                  FilledButton(onPressed: App.i.unlock, child: const Text('Unlock')),
                ]),
              ),
            )),
          ),
        // Until the phone's own lock is back in front.
        if (App.i.behindLock.value && !call) const Positioned.fill(child: ColoredBox(color: Colors.black)),
        // Its buttons need a layer of their own for their labels.
        if (shut && call) Positioned.fill(child: Overlay(initialEntries: [OverlayEntry(builder: (_) => const CallScreen(overLock: true))])),
      ]);
    },
  );
}
