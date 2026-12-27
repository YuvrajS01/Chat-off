import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

/// Messages marked to find again, from every chat or from one.
class Starred extends StatelessWidget {
  const Starred({super.key, this.within});
  final Chat? within;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: panelBar(context, const Text('Starred messages'), bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider())),
    body: SafeArea(
      child: Live(
        query: () async {
          final e = App.i.engine, all = await e.starred(chat: within?.id);
          return (all, {for (final k in await e.chats()) k.id: k}, {for (final u in {for (final m in all) m.sender}) u: u == e.uid ? 'You' : (await e.peer(u))?.label ?? 'Someone'});
        },
        builder: (c, d) {
          final (all, chats, names) = d;
          final x = Theme.of(c).textTheme, t = Tone.of(c);
          if (all.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(LucideIcons.star, size: 24, color: t.quiet),
                  const SizedBox(height: 12),
                  Text('Nothing starred yet', style: x.titleMedium),
                  const SizedBox(height: 6),
                  Text('Hold a message, or right-click it, and choose “Star” to find it here later.', textAlign: TextAlign.center, style: x.bodySmall),
                ]),
              ),
            );
          }
          return ListView.separated(
            itemCount: all.length, separatorBuilder: (_, _) => const Divider(), padding: const EdgeInsets.only(bottom: 24), //
            itemBuilder: (c, i) {
              final m = all[i], who = names[m.sender] ?? '', chat = chats[m.chat];
              // Two buttons, one on the other, so each can be reached by itself.
              return Stack(children: [
                Semantics(
                  container: true, button: true,
                  child: InkWell(
                    onTap: () => openChat(c, m.chat, at: m.id),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 52, 12),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Avatar(m.sender == App.i.engine.uid ? App.i.engine.name : who, id: m.sender, size: 32),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Flexible(child: Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelLarge)),
                              if (within == null && chat != null && (chat.isGroup || m.sender == App.i.engine.uid))
                                Flexible(child: Text('  in ${chat.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.labelSmall)),
                            ]),
                            const SizedBox(height: 4),
                            Text(m.summary, maxLines: 4, overflow: TextOverflow.ellipsis, style: x.bodyMedium),
                            const SizedBox(height: 5),
                            Text('${dayLabel(m.ts)}, ${clock(m.ts)}', style: x.labelSmall),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
                Positioned(top: 12, right: 8, child: Semantics(container: true, child: Tool('Remove star', LucideIcons.starOff, () => attempt(c, () => App.i.engine.setStarred([m.id], false)), size: 36))),
              ]);
            },
          );
        },
      ),
    ),
  );
}
