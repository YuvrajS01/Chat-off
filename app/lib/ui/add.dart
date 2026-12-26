import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../core/models.dart';
import 'chat.dart';
import 'onboarding.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> offerContact(BuildContext c, Invite i) async {
  final n = i.name.isEmpty ? 'this person' : i.name;
  if (!await confirm(c, title: 'Add $n?', body: 'They will see your name and can message you.', action: 'Add', danger: false)) return;
  if (!c.mounted) return;
  await attempt(c, () async {
    final chat = await App.i.engine.addContact(i);
    if (c.mounted) openChat(c, chat);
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
    if (i == null) return toast(c, 'That is not a Tacitly invite.');
    await offerContact(c, i);
  }

  @override
  Widget build(BuildContext context) => Panel(title: 'Add someone', children: [
    Live(
      query: App.i.engine.invite,
      builder: (c, i) => Column(children: [
        const SizedBox(height: 12),
        QrCard(i.link),
        const SizedBox(height: 22),
        Text('Let them scan this, or send your link.', style: Theme.of(c).textTheme.bodyLarge),
        const SizedBox(height: 14),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          TextButton.icon(
            onPressed: () => copyText(c, i.link, 'Link copied'),
            icon: const Icon(Icons.link_rounded, size: 20),
            label: const Text('Copy link'),
          ),
          TextButton.icon(onPressed: () => SharePlus.instance.share(ShareParams(text: i.link)), icon: const Icon(Icons.ios_share_rounded, size: 20), label: const Text('Share')),
        ]),
      ]),
    ),
    const SizedBox(height: 20),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilledButton.icon(onPressed: () => _scan(context), icon: const Icon(Icons.qr_code_scanner_rounded), label: const Text('Scan their code')),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () async {
            final s = await askText(context, title: 'Paste their link', action: 'Add', max: 2000, lines: 3);
            if (s != null && s.isNotEmpty && context.mounted) await _use(context, s);
          },
          child: const Text('Paste a link'),
        ),
      ]),
    ),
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
          child: Padding(padding: EdgeInsets.all(32), child: Text('Allow the camera to scan codes, or go back and paste a link.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white))),
        ),
      ),
      Padding(padding: const EdgeInsets.all(48), child: Text(widget.hint, style: const TextStyle(color: Colors.white, fontSize: 16))),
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
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: TextField(controller: _name, autofocus: true, maxLength: 40, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Group name', counterText: '')),
    ),
    const SectionTitle('Members'),
    PeoplePicker(picked: _picked, onChanged: () => setState(() {})),
    Padding(
      padding: const EdgeInsets.all(20),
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
        return Padding(padding: const EdgeInsets.all(20), child: Text('Add someone first, then you can put them in a group.', style: Theme.of(c).textTheme.bodySmall));
      }
      return Column(children: [
        for (final p in people)
          CheckboxListTile(
            value: picked.contains(p.uid),
            activeColor: Tone.of(c).brand,
            checkColor: Tone.of(c).onBrand,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            onChanged: (v) {
              v! ? picked.add(p.uid) : picked.remove(p.uid);
              onChanged();
            },
            secondary: Avatar(p.label, id: p.uid, size: 46),
            title: Text(p.label),
          ),
      ]);
    },
  );
}
