import 'dart:math';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'dock.dart' show callGreen;
import 'glass.dart';
import 'ringing.dart';
import 'theme.dart';
import 'widgets.dart';

/// A note that calls at the time we asked it to. It looks and moves like a
/// call, but what it is about takes the place of the name.
class RemindingScreen extends StatelessWidget {
  const RemindingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = App.i.reminding.value;
    if (m == null) return const SizedBox.shrink();
    return Theme(
      data: buildTheme(Brightness.dark, App.i.accent.value, strong: App.i.contrast.value),
      child: Live<Chat?>(
        empty: const ColoredBox(color: Colors.black, child: SizedBox.expand()),
        query: () => App.i.engine.chat(m.chat),
        builder: (c, chat) => ListenableBuilder(listenable: Listenable.merge([App.i.locked, App.i.behindLock]), builder: (c, _) => _page(c, m, chat)),
      ),
    );
  }

  Widget _page(BuildContext c, Msg m, Chat? chat) {
    // Whoever holds a locked phone may hear that something is due, not what.
    final hide = App.i.locked.value || App.i.behindLock.value || App.i.shut.value.contains(m.chat);
    final notes = chat?.isNotes ?? true, id = hide || notes ? App.i.engine.uid : m.chat;
    final x = Theme.of(c).textTheme, soft = Colors.white.withValues(alpha: .82);
    final from = hide ? 'You asked to be called about something' : notes ? 'A note to yourself' : 'A reminder from ${chat!.title}';
    final words = Column(mainAxisSize: MainAxisSize.min, children: [
      Text(from, textAlign: TextAlign.center, style: x.bodyLarge!.copyWith(color: soft)),
      const SizedBox(height: s12),
      Semantics(
        liveRegion: true,
        child: Text(
          hide ? 'Unlock to read it' : m.summary, textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis, //
          style: (hide || m.summary.length > 60 ? x.headlineSmall! : x.displaySmall!).copyWith(color: Colors.white),
        ),
      ),
    ]);
    final keys = Column(mainAxisSize: MainAxisSize.min, children: [
      Squish(
        to: .95,
        child: TextButton.icon(
          onPressed: App.i.openReminder, icon: const Icon(LucideIcons.messageCircle, size: i16), label: Text(hide ? 'Unlock and open' : 'Open the chat'), //
          style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.white.withValues(alpha: .1), shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: s16), minimumSize: const Size(reach, reach)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(s16, s24, s16, s24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Glass(
            child: Padding(
              padding: const EdgeInsets.all(s8),
              child: Row(spacing: s8, children: [
                WideKey(icon: const Icon(LucideIcons.clock, size: i24), label: 'In 10 min', color: const Color(0xFF3F3F46), onTap: () => App.i.answerReminder(later: true)),
                WideKey(icon: const Icon(LucideIcons.check, size: i24), label: 'Got it', color: callGreen, onTap: App.i.answerReminder),
              ]),
            ),
          ),
        ),
      ),
    ]);
    Widget middle(Widget w) => Center(child: SingleChildScrollView(clipBehavior: Clip.none, padding: const EdgeInsets.symmetric(horizontal: s24, vertical: s16), child: w));
    return AnnotatedRegion<SystemUiOverlayStyle>(value: SystemUiOverlayStyle.light, child: Material(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        CallGlow(id),
        SafeArea(
          child: LayoutBuilder(builder: (_, k) {
            // As in a call: beside each other when there is no height.
            final flat = k.maxHeight < 480 && k.maxWidth > k.maxHeight, size = (min(k.maxHeight * (flat ? .42 : .22), k.maxWidth * .4) / 4).round().clamp(24, 44) * 4.0;
            final face = CallFace(notes || hide ? App.i.engine.name : chat!.title, id: id, group: !hide && (chat?.isGroup ?? false), being: Being.calling, size: size);
            return flat
                ? Row(children: [Expanded(child: middle(face)), Expanded(child: Column(children: [Expanded(child: middle(words)), keys]))])
                : Column(children: [
                    const SizedBox(height: s48), //
                    Expanded(child: middle(Column(mainAxisSize: MainAxisSize.min, children: [face, const SizedBox(height: s48), words]))),
                    keys,
                  ]);
          }),
        ),
      ]),
    ));
  }
}
