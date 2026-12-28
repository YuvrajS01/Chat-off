import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/models.dart';
import 'chat.dart';
import 'details.dart';
import 'onboarding.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> offerContact(BuildContext from, Invite i) async {
  // The page that asked is closed on the way to the chat; this context stays.
  final c = Navigator.of(from).context;
  // Android can hand us the same link again when it brings the app back.
  if ((await App.i.engine.peer(i.uid))?.state == 'contact') return c.mounted ? openChat(c, i.uid) : null;
  if (!c.mounted) return;
  final n = i.name.isEmpty ? 'this person' : i.name;
  final twin = i.name.isEmpty ? null : await App.i.engine.namesake(i.uid, i.name);
  if (!c.mounted) return;
  final same = twin == null ? '' : 'You already have a contact called ${twin.label}. This is a different account, so make sure you know who it is.\n\n';
  if (!await confirm(c, title: 'Add $n?', body: '${same}They will see your name and can message you.', action: 'Add', danger: false)) return;
  if (!c.mounted) return;
  await attempt(c, () async {
    final chat = await App.i.engine.addContact(i);
    if (!c.mounted) return;
    openChat(c, chat);
    // Best done now, while it is clear who is who.
    final p = await App.i.engine.peer(chat);
    if (twin != null && p != null && p.nick.isEmpty && c.mounted) await editNick(c, p);
  });
}

class AddPerson extends StatelessWidget {
  const AddPerson({super.key});

  Future<void> _scan(BuildContext c) async {
    final s = await go<String>(c, const Scanner(hint: 'Point at their Tacitly code'));
    if (s != null && c.mounted) await _use(c, s);
  }

  Future<void> _use(BuildContext c, String s) async {
    final i = Invite.parse(s);
    if (i == null) return toast(c, 'That is not a Tacitly link or code.');
    await offerContact(c, i);
  }

  @override
  Widget build(BuildContext context) => Panel(title: 'Add someone', children: [
    Live(
      query: App.i.engine.invite,
      builder: (c, i) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(children: [
          QrCard(i.code),
          const SizedBox(height: s16),
          Text('If you are together, let them scan this from “Add someone” in Tacitly. If not, send them your link.', textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodyMedium!.copyWith(color: Tone.of(c).quiet)),
          if (App.i.meshSupported)
            ValueListenableBuilder(
              valueListenable: App.i.meshState,
              builder: (c, m, _) => m.on || App.i.engine.online
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: s16),
                      child: Notice(LucideIcons.bluetooth, 'No internet? Turn on Nearby mode on both phones first. Then scanning works without it.', children: [
                        Padding(padding: const EdgeInsets.only(top: s8), child: OutlinedButton(onPressed: () => App.i.setMesh(true), child: const Text('Turn on Nearby mode'))),
                      ]),
                    ),
            ),
          const SizedBox(height: s16),
          Wrap(alignment: WrapAlignment.center, spacing: s8, runSpacing: s8, children: [
            FilledButton.icon(onPressed: () => copyText(c, i.link, 'Link copied'), icon: const Icon(LucideIcons.link, size: i16), label: const Text('Copy link')),
            OutlinedButton.icon(onPressed: () => SharePlus.instance.share(ShareParams(text: i.link)), icon: const Icon(LucideIcons.share, size: i16), label: const Text('Share')),
          ]),
        ]),
      ),
    ),
    const SizedBox(height: s32),
    Group(title: 'Have their code or link?', children: [
      ListTile(leading: const Icon(LucideIcons.scanLine, size: i20), title: const Text('Scan their code'), trailing: const Icon(LucideIcons.chevronRight, size: i16), onTap: () => _scan(context)),
      ListTile(
        leading: const Icon(LucideIcons.clipboard, size: i20),
        title: const Text('Paste a link'),
        trailing: const Icon(LucideIcons.chevronRight, size: i16),
        onTap: () async {
          final s = await askText(context, title: 'Paste their link', action: 'Add', max: 2000, lines: 3);
          if (s != null && s.isNotEmpty && context.mounted) await _use(context, s);
        },
      ),
    ]),
  ]);
}

class Scanner extends StatefulWidget {
  const Scanner({super.key, required this.hint});
  final String hint;
  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> {
  bool _done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
    body: Stack(alignment: Alignment.bottomCenter, children: [
      MobileScanner(
        onDetect: (b) {
          final v = b.barcodes.firstOrNull?.rawValue;
          if (v == null || _done) return;
          _done = true;
          Navigator.pop(context, v);
        },
        errorBuilder: (_, _) => const Center(
          child: Padding(padding: EdgeInsets.all(s32), child: Text('Allow the camera to scan codes, or go back and paste a link.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white))),
        ),
      ),
      Padding(padding: const EdgeInsets.all(s48), child: Text(widget.hint, style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Colors.white))),
    ]),
  );
}

class NewGroup extends StatefulWidget {
  const NewGroup({super.key});
  @override
  State<NewGroup> createState() => _NewGroupState();
}

class _NewGroupState extends State<NewGroup> {
  final _name = TextEditingController();
  final _picked = <String>{};
  bool _busy = false;

  @override
  Widget build(BuildContext context) => Panel(title: 'New group', children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
      child: TextField(controller: _name, autofocus: true, maxLength: 40, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Group name', counterText: '')),
    ),
    PeoplePicker(picked: _picked, onChanged: () => setState(() {})),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: s16),
      child: FilledButton(
        onPressed: _busy || _name.text.trim().isEmpty || _picked.isEmpty
            ? null
            : () async {
                setState(() => _busy = true);
                final ok = await attempt(context, () async {
                  final id = await App.i.engine.createGroup(_name.text.trim(), _picked.toList());
                  if (context.mounted) {
                    Navigator.pop(context);
                    openChat(context, id);
                  }
                });
                if (!ok && mounted) setState(() => _busy = false);
              },
        child: const Text('Create group'),
      ),
    ),
  ]);
}

class PeoplePicker extends StatelessWidget {
  const PeoplePicker({super.key, required this.picked, required this.onChanged, this.exclude = const {}});
  final Set<String> picked, exclude;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) => Live(
    query: () => App.i.engine.peers('contact'),
    builder: (c, all) {
      final people = [for (final p in all) if (!exclude.contains(p.uid)) p];
      if (people.isEmpty) {
        return Padding(padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24), child: Text('Add someone first, then you can put them in a group.', style: Theme.of(c).textTheme.bodySmall));
      }
      return Group(title: 'Members', children: [
        for (final p in people)
          CheckboxListTile(
            value: picked.contains(p.uid),
            onChanged: (v) {
              v! ? picked.add(p.uid) : picked.remove(p.uid);
              onChanged();
            },
            secondary: Avatar(p.label, id: p.uid, size: 36),
            title: Text(p.label),
            subtitle: p.nick.isEmpty || p.name.isEmpty ? null : Text('Calls themselves ${p.name}'),
          ),
      ]);
    },
  );
}
