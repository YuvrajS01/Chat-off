import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'add.dart';
import 'home.dart';
import 'widgets.dart';
import 'theme.dart';

/// Someone who was passed on in a chat, and a way to reach them.
class PersonCard extends StatelessWidget {
  const PersonCard(this.m, {super.key, required this.width});
  final Msg m;
  final double width;

  @override
  Widget build(BuildContext context) {
    final p = m.person!, e = App.i.engine, x = Theme.of(context).textTheme, us = p.uid == e.uid;
    return Paper(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(s16),
        child: Live(
          id: p.uid,
          query: () => e.peer(p.uid),
          builder: (c, known) {
            final state = known?.state ?? '', name = known != null && known.nick.isNotEmpty ? known.nick : p.name;
            final (String, VoidCallback?) act = switch (state) {
              'contact' => ('Message', () => openChat(c, p.uid)),
              'out' => ('Waiting for them to accept', null),
              'blocked' => ('You blocked them', null),
              // They asked us first, so this is the answer.
              'in' => ('Accept', () => attempt(c, () => e.accept(p.uid))),
              _ => ('Add', () => offerContact(c, Invite(p.uid, p.name, '${e.server}', ''))),
            };
            final (label, tap) = act;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Avatar(us ? e.name : name, id: p.uid, size: 48),
                const SizedBox(width: s12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(us ? e.name : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                    const SizedBox(height: s2),
                    Text(us ? 'This is you' : name != p.name ? 'Calls themselves ${p.name}' : 'Contact', maxLines: 1, overflow: TextOverflow.ellipsis, style: x.bodySmall),
                  ]),
                ),
              ]),
              if (!us) Padding(padding: const EdgeInsets.only(top: s16), child: state == '' || state == 'known' || state == 'in' ? FilledButton(onPressed: tap, child: Text(label)) : OutlinedButton(onPressed: tap, child: Text(label, overflow: TextOverflow.ellipsis))),
            ]);
          },
        ),
      ),
    );
  }
}

/// Picks someone to pass on to [chat]. True once they were sent.
Future<bool> sharePerson(BuildContext c, Chat chat) async => await go<bool>(c, _Choose(chat)) ?? false;

class _Choose extends StatelessWidget {
  const _Choose(this.chat);
  final Chat chat;
  @override
  Widget build(BuildContext context) => Panel(title: 'Share a contact', children: [
    Live(
      query: () async => [for (final p in await App.i.engine.peers('contact')) if (p.uid != chat.id) p]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())),
      builder: (c, List<Peer> all) => all.isEmpty
          ? Padding(padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24), child: Text('Nobody to share yet. People show up here once they have accepted you.', style: Theme.of(c).textTheme.bodyMedium))
          : Group(note: 'They can ask to be added. ${chat.isGroup ? 'People in this group see' : '${chat.title} sees'} the name they gave themselves, never your nickname for them.', children: [
              for (final p in all)
                ListTile(
                  leading: Avatar(p.label, id: p.uid, size: 36), title: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis), trailing: const Icon(LucideIcons.send, size: i16), //
                  onTap: () async {
                    if (await attempt(c, () => App.i.engine.sendPerson(chat.id, p.uid)) && c.mounted) Navigator.pop(c, true);
                  },
                ),
            ]),
    ),
  ]);
}
