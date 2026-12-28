import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/room.dart';
import '../platform/platform.dart';
import 'add.dart';
import 'home.dart';
import 'room.dart';
import 'safe.dart';
import 'widgets.dart';
import 'theme.dart';

/// Everything that works without internet.
class Nearby extends StatelessWidget {
  const Nearby({super.key});

  Future<void> _start(BuildContext c) async {
    final n = await askText(c, title: 'Start a room', note: 'Everyone in it can see this name.', initial: 'Our room', action: 'Start', max: 40);
    if (n != null && n.isNotEmpty && c.mounted) await _enter(c, RoomKey.fresh(n));
  }

  Future<void> _join(BuildContext c) async {
    final s = await go<String>(c, const Scanner(hint: 'Point at the code of the room'));
    if (s == null || !c.mounted) return;
    final k = RoomKey.parse(s);
    k == null ? toast(c, 'That is not the code of a room.') : await _enter(c, k);
  }

  Future<void> _enter(BuildContext c, RoomKey k) => attempt(c, () async {
    final r = await App.i.engine.enterRoom(k);
    if (c.mounted) go(c, RoomPage(r));
  });

  @override
  Widget build(BuildContext context) {
    final e = App.i.engine, more = const Icon(LucideIcons.chevronRight, size: i16);
    return Panel(title: 'Nearby', children: [
      ValueListenableBuilder(
        valueListenable: App.i.meshState,
        builder: (c, m, _) => Live(
          query: () async {
            final near = e.closeBy;
            return (e.sharing, await e.showsNear, [for (final p in await e.peers('contact')) if (near.contains(p.uid)) p], {for (final i in e.roomInvites.entries) (await e.peer(i.key))?.label ?? 'Someone': i.value}, e.room);
          },
          builder: (c, d) {
            final (sharing, shown, List<Peer> near, invites, room) = d;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Group(
                note: m.on ? null : 'Phones with Tacitly find each other over Bluetooth and pass messages along, locked, until they arrive. Photos and files go over Wi-Fi to someone close. It uses more battery.',
                children: [
                  SwitchListTile(
                    secondary: const Patch(LucideIcons.bluetooth, 234),
                    title: const Text('Nearby mode'),
                    subtitle: Text(m.problem ?? (!m.on ? 'Chat without internet' : m.near == 0 ? 'Looking for phones with Tacitly…' : 'Connected to ${m.near == 1 ? '1 phone' : '${m.near} phones'}')),
                    value: m.on,
                    onChanged: App.i.setMesh,
                  ),
                ],
              ),
              if (m.on) ...[
                ValueListenableBuilder(
                  valueListenable: meshSaving,
                  builder: (c, saving, _) => saving
                      ? const Group(children: [ListTile(leading: Patch(LucideIcons.batteryLow, 26), title: Text('Saving battery'), subtitle: Text('New phones are found more slowly until you charge'))])
                      : const SizedBox.shrink(),
                ),
                if (near.isNotEmpty)
                  Group(title: 'Near you now', children: [
                    for (final p in near) ListTile(leading: Avatar(p.label, id: p.uid, size: 36), title: Text(p.label), trailing: more, onTap: () => openChat(c, p.uid)),
                  ]),
                Group(title: 'Room', note: 'A chat for whoever is close, with hold to talk. Nothing in it is kept.', children: [
                  if (room != null)
                    ListTile(leading: const Patch(LucideIcons.doorOpen, 166), title: Text(room.invite.name), subtitle: const Text('You are in this room'), trailing: more, onTap: () => go(c, RoomPage(room)))
                  else ...[
                    for (final i in invites.entries) ListTile(leading: const Patch(LucideIcons.doorOpen, 166), title: Text('Join ${i.value.name}'), subtitle: Text('${i.key} asked you'), trailing: more, onTap: () => _enter(c, i.value)),
                    ListTile(leading: const Patch(LucideIcons.radio, 26), title: const Text('Start a room'), trailing: more, onTap: () => _start(c)),
                    ListTile(leading: const Patch(LucideIcons.scanLine, 190), title: const Text('Join a room'), subtitle: const Text('Scan its code'), trailing: more, onTap: () => _join(c)),
                  ],
                ]),
              ],
              Group(children: [
                ListTile(leading: const Patch(LucideIcons.lifeBuoy, 8), title: const Text('Check in'), subtitle: const Text('Say that you are safe, or need help'), trailing: more, onTap: () => go(c, const CheckIn())),
                ListTile(
                  leading: const Patch(LucideIcons.package, 43), title: const Text('Give someone the app'), subtitle: const Text('Sends it from this phone, no internet needed'), trailing: more, //
                  onTap: () => attempt(c, () async {
                    final f = await appFile();
                    if (f == null) throw const FormatException('This phone does not let the app be copied.');
                    await SharePlus.instance.share(ShareParams(files: [XFile(f, mimeType: 'application/vnd.android.package-archive')]));
                  }),
                ),
              ]),
              if (m.on)
                Group(title: 'Privacy', children: [
                  SwitchListTile(
                    secondary: const Patch(LucideIcons.radar, 284), title: const Text('Show contacts when I am near'), subtitle: const Text('Nobody else can tell'), //
                    value: shown, onChanged: (v) => attempt(c, () => e.setShowsNear(v)),
                  ),
                  SwitchListTile(
                    secondary: const Patch(LucideIcons.wifi, 190), title: const Text('Share internet for messages'), //
                    subtitle: const Text('Phones without signal send and receive through ones that have it. The server can then tell which accounts were near each other'),
                    value: sharing, onChanged: e.setSharing,
                  ),
                ]),
            ]);
          },
        ),
      ),
    ]);
  }
}
