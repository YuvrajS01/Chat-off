import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// What takes up room here, and a way to get it back.
class Storage extends StatelessWidget {
  const Storage({super.key});

  Future<void> _free(BuildContext c, String title, List<String> chats) async {
    final ok = await confirm(
      c, title: 'Free up space?', action: 'Free up', //
      body: 'Photos and files in $title are removed from this device. Messages stay, and so does anything you starred. You can fetch a file again for 14 days after it was sent. Older ones cannot be brought back.',
    );
    if (!ok || !c.mounted) return;
    final done = await attempt(c, () async {
      for (final id in chats) {
        await App.i.engine.freeUp(id);
      }
    });
    if (done && c.mounted) toast(c, 'Done');
  }

  @override
  Widget build(BuildContext context) => Panel(title: 'Storage', children: [
    Live(
      query: () async => (await App.i.engine.storage(), {for (final k in await App.i.engine.chats()) k.id: k}),
      builder: (c, d) {
        final (use, chats) = d;
        final t = Tone.of(c), x = Theme.of(c).textTheme, total = use.fold(0, (a, u) => a + u.bytes);
        if (use.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(s32, s40, s32, s24),
            child: Column(children: [
              const Patch(LucideIcons.hardDrive, 190),
              const SizedBox(height: s16),
              Text('Nothing to tidy up', style: x.titleMedium),
              const SizedBox(height: s4),
              Text('Photos, voice messages and files you open are kept on this device. Once there are some, you can see here which chats take up the most room.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
            ]),
          );
        }
        String title(String id) => chats[id]?.title ?? 'Blocked';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(s16, s4, s16, s24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fileSize(total), style: x.displaySmall),
              const SizedBox(height: s4),
              Text('of photos, voice messages and files on this device', style: x.bodySmall),
              if (total > 0) ...[
                const SizedBox(height: s16),
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(r8),
                    child: SizedBox(
                      height: 12,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final (i, u) in use.take(8).indexed) ...[if (i > 0) const SizedBox(width: s2), Expanded(flex: (u.bytes * 1000 ~/ total).clamp(12, 1000), child: ColoredBox(color: t.tint(u.chat).front))],
                      ]),
                    ),
                  ),
                ),
              ],
            ]),
          ),
          if (use.isNotEmpty) ...[
            Group(title: 'By chat', children: [
              for (final u in use)
                ListTile(
                  leading: Avatar(title(u.chat), id: u.chat, size: 36, group: isGroupChat(chats[u.chat])),
                  title: Text(title(u.chat), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Row(children: [
                    ExcludeSemantics(child: Container(width: 8, height: 8, margin: const EdgeInsets.only(right: s8), decoration: BoxDecoration(color: t.tint(u.chat).front, shape: BoxShape.circle))),
                    Flexible(child: Text('${fileSize(u.bytes)}, ${u.files} ${u.files == 1 ? 'file' : 'files'}', style: x.bodySmall)),
                  ]),
                  trailing: Tool('Free up space from ${title(u.chat)}', LucideIcons.trash2, () => _free(c, title(u.chat), [u.chat])),
                ),
            ]),
            Padding(padding: const EdgeInsets.symmetric(horizontal: s16), child: OutlinedButton(onPressed: () => _free(c, 'all chats', [for (final u in use) u.chat]), child: const Text('Free up everything'))),
          ],
        ]);
      },
    ),
  ]);

  static bool isGroupChat(Chat? c) => c?.isGroup ?? false;
}
