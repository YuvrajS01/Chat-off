import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'theme.dart';
import 'widgets.dart';

/// Covers everything until the phone's own lock is passed. A call may still be
/// answered, as with any phone, but shows nothing else.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> {
  void _ask() {
    if (App.i.locked.value) WidgetsBinding.instance.addPostFrameCallback((_) => App.i.unlock());
  }

  @override
  void initState() {
    super.initState();
    App.i.locked.addListener(_ask);
    _ask();
  }

  @override
  void dispose() {
    App.i.locked.removeListener(_ask);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.locked, App.i.calls]),
    builder: (c, _) {
      final shut = App.i.locked.value && App.i.calls.phase == CallPhase.idle;
      final x = Theme.of(c).textTheme, t = Tone.of(c);
      return Stack(children: [
        // Kept in place underneath, so nothing is lost by locking.
        ExcludeSemantics(excluding: shut, child: ExcludeFocus(excluding: shut, child: widget.child)),
        if (shut)
          Positioned.fill(
            child: Material(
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
            ),
          ),
      ]);
    },
  );
}
