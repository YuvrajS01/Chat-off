import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' hide Shortcuts;

import 'widgets.dart';
import 'theme.dart';

bool get _mac => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;

/// Whether there is likely to be a real keyboard.
bool get hasKeyboard => switch (defaultTargetPlatform) { TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows => true, _ => false };

String get searchKeys => _mac ? '⌘ K' : 'Ctrl K';

/// What the keyboard can do.
class Shortcuts extends StatelessWidget {
  const Shortcuts({super.key});
  @override
  Widget build(BuildContext context) {
    final ctrl = _mac ? '⌘' : 'Ctrl', alt = _mac ? '⌥' : 'Alt';
    Widget row(String what, List<String> keys) => MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16, vertical: s12),
        child: Row(children: [
          Expanded(child: Text(what, style: Theme.of(context).textTheme.bodyMedium)),
          Semantics(label: keys.join(' '), child: Row(mainAxisSize: MainAxisSize.min, children: [for (final k in keys) Padding(padding: const EdgeInsets.only(left: s4), child: Keycap(k))])),
        ]),
      ),
    );
    return Panel(title: 'Keyboard shortcuts', children: [
      Group(title: 'Anywhere', children: [
        row('Search and jump to a chat', [ctrl, 'K']),
        row('Next or previous chat', [alt, '↓', '↑']),
        row('Show this list', [ctrl, '/']),
      ]),
      Group(title: 'While writing', children: [
        row('Send', ['Enter']),
        row('New line', ['Shift', 'Enter']),
        row('Edit your last message', ['↑']),
        row('Stop replying or editing', ['Esc']),
        row('Bold', [ctrl, 'B']),
        row('Italic', [ctrl, 'I']),
      ]),
    ]);
  }
}
