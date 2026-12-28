import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart';
import 'call.dart';
import 'reminding.dart';
import 'theme.dart';
import 'widgets.dart';

/// In front of anything that shows what is in a locked chat.
class Shut extends StatefulWidget {
  Shut(this.id, {required this.child, this.alone = true}) : super(key: ValueKey('shut$id'));
  final String id;
  final Widget child;

  /// Has its own way back, on a page that covers the screen.
  final bool alone;
  @override
  State<Shut> createState() => _ShutState();
}

class _ShutState extends State<Shut> {
  late bool _covered = App.i.covered(widget.id);

  @override
  void initState() {
    super.initState();
    App.i.enter(widget.id);
    if (_covered) WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    App.i.leave(widget.id);
    super.dispose();
  }

  Future<void> _ask() async {
    final ok = await App.i.uncover(widget.id);
    // Left while the phone was asking: it is not to stay open for the next time.
    if (!mounted) {
      App.i
        ..enter(widget.id)
        ..leave(widget.id);
      return;
    }
    if (ok) setState(() => _covered = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_covered) return widget.child;
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Scaffold(
      appBar: widget.alone ? panelBar(context, 'Locked chat') : null,
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.lockKeyhole, size: i32, color: t.quiet),
          const SizedBox(height: s16),
          Text('This chat is locked', style: x.titleLarge),
          const SizedBox(height: s24),
          FilledButton(onPressed: _ask, child: const Text('Unlock')),
          const SizedBox(height: s64),
        ]),
      ),
    );
  }
}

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
    final want = App.i.locked.value && App.i.calls.phase == CallPhase.idle && App.i.reminding.value == null;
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
    App.i.reminding.addListener(_ask);
    // A call that woke the app comes before the lock, and so does a reminder.
    App.i.resumeRinging().catchError((_) {}).then((_) => App.i.catchReminders()).catchError((_) {}).whenComplete(_ask);
  }

  @override
  void dispose() {
    App.i.locked.removeListener(_ask);
    App.i.calls.removeListener(_ask);
    App.i.reminding.removeListener(_ask);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.locked, App.i.calls, App.i.behindLock, App.i.reminding]),
    builder: (c, _) {
      final shut = App.i.locked.value, call = App.i.calls.phase != CallPhase.idle, reminds = App.i.remindsNow;
      final x = Theme.of(c).textTheme, t = Tone.of(c);
      return Stack(children: [
        // Kept in place underneath, so nothing is lost by locking.
        ExcludeSemantics(excluding: shut || reminds, child: ExcludeFocus(excluding: shut || reminds, child: widget.child)),
        if (shut)
          Positioned.fill(
            child: ExcludeSemantics(excluding: call || reminds, child: Material(
              color: t.paper,
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Mark(size: 52),
                  const SizedBox(height: s24),
                  Text('Tacitly is locked', style: x.titleLarge),
                  const SizedBox(height: s24),
                  FilledButton(onPressed: App.i.unlock, child: const Text('Unlock')),
                ]),
              ),
            )),
          ),
        // Until the phone's own lock is back in front.
        if (App.i.behindLock.value && !call && !reminds) const Positioned.fill(child: ColoredBox(color: Colors.black)),
        if (reminds) Positioned.fill(child: Overlay(key: ValueKey(App.i.reminding.value!.id), initialEntries: [OverlayEntry(builder: (_) => const RemindingScreen())])),
        // Its buttons need a layer of their own for their labels.
        if (shut && call) Positioned.fill(child: Overlay(initialEntries: [OverlayEntry(builder: (_) => const CallScreen(overLock: true))])),
      ]);
    },
  );
}
