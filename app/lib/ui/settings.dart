import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'add.dart';
import 'theme.dart';
import 'widgets.dart';

class Settings extends StatefulWidget {
  const Settings({super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  final e = App.i.engine;

  Widget _toggle(String key, String title, String sub, {bool inverted = false, void Function(bool)? also}) => Live(
    query: () async => (await e.db.get(key) != null) != inverted,
    builder: (c, on) => SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      title: Text(title),
      subtitle: Text(sub),
      value: on,
      onChanged: (v) async {
        await e.db.set(key, v != inverted ? '1' : null);
        also?.call(v);
        e.refresh();
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Panel(title: 'Settings', children: [
    Live(
      query: () async => e.name,
      builder: (c, name) => ListTile(
        leading: Avatar(name),
        title: Text(name, style: Theme.of(c).textTheme.titleLarge),
        subtitle: Text(e.server.host),
        trailing: const Icon(Icons.edit_outlined, size: 20),
        onTap: () async {
          final n = await askText(c, title: 'Your name', initial: name, action: 'Save');
          if (n != null && n.isNotEmpty) await e.rename(n);
        },
      ),
    ),
    const SectionTitle('Privacy'),
    _toggle('no_read', 'Read receipts', 'Let people see when you have read their messages', inverted: true),
    _toggle('relay_only', 'Hide my IP address in calls', 'Send calls through the relay. May add a little delay', also: (v) => App.i.calls.relayOnly = v),
    if (isAndroid) _toggle('hide_preview', 'Hide notification content', 'Show only that a message arrived'),
    ListTile(
      title: const Text('Reset invite link'),
      subtitle: const Text('People using an old link will need your approval'),
      onTap: () async {
        await e.resetInvite();
        if (context.mounted) toast(context, 'Your old link no longer adds people automatically');
      },
    ),
    if (App.i.meshSupported) ...[
      const SectionTitle('Without internet'),
      ValueListenableBuilder(
        valueListenable: App.i.meshState,
        builder: (c, m, _) => SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: const Text('Nearby mode'),
          subtitle: Text(m.problem ?? (m.on ? (m.near == 0 ? 'Looking for phones with Tacitly…' : 'Connected to ${m.near} nearby') : 'Send texts over Bluetooth, passed along by other Tacitly phones. Uses more battery')),
          value: m.on,
          onChanged: App.i.setMesh,
        ),
      ),
    ],
    const SectionTitle('Your account'),
    if (e.isPrimary) ...[
      ListTile(title: const Text('Recovery phrase'), subtitle: const Text('The only way back in if you lose this phone'), trailing: const Icon(Icons.chevron_right), onTap: () => go(context, const PhrasePage())),
      ListTile(
        title: const Text('Save a backup'),
        subtitle: const Text('Messages and contacts, locked with your recovery phrase. Photos and files are not included'),
        onTap: () => attempt(context, () async {
          final d = await e.exportBackup();
          final n = DateTime.now();
          final u = await FilePicker.saveFile(fileName: 'tacitly-${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}.backup', bytes: d);
          if (u != null && context.mounted) toast(context, 'Backup saved');
        }),
      ),
      ListTile(title: const Text('Linked devices'), subtitle: const Text('Use Tacitly in a browser'), trailing: const Icon(Icons.chevron_right), onTap: () => go(context, const Devices())),
    ],
    ListTile(title: const Text('Open source licences'), onTap: () => showLicensePage(context: context, applicationName: 'Tacitly', applicationLegalese: 'AGPL-3.0')),
    ListTile(
      title: Text(e.isPrimary ? 'Delete account' : 'Sign out', style: TextStyle(color: Tone.of(context).danger)),
      onTap: () async {
        final ok = await confirm(
          context,
          title: e.isPrimary ? 'Delete your account?' : 'Sign out?',
          body: e.isPrimary ? 'This erases your messages here and your keys on the relay, and signs out linked devices. It cannot be undone.' : 'Messages on this device will be erased. Your phone keeps its copy.',
          action: e.isPrimary ? 'Delete' : 'Sign out',
        );
        if (ok && context.mounted) await attempt(context, e.deleteAccount);
      },
    ),
  ]);
}

class PhrasePage extends StatelessWidget {
  const PhrasePage({super.key});
  @override
  Widget build(BuildContext context) {
    final w = App.i.engine.recoveryPhrase.split(' '), x = Theme.of(context).textTheme, t = Tone.of(context);
    return Panel(title: 'Recovery phrase', children: [
      Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Write these twelve words on paper, in order. Anyone who has them can become you, and nobody can recover them for you.', style: x.bodyLarge),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              for (var col = 0; col < 2; col++)
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (var i = col * 6; i < col * 6 + 6; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [SizedBox(width: 26, child: Text('${i + 1}', style: x.bodySmall)), Flexible(child: Text(w[i], style: x.titleMedium))]),
                      ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () => copyText(context, w.join(' '), 'Copied. Clear your clipboard after saving it'),
            child: const Text('Copy'),
          ),
        ]),
      ),
    ]);
  }
}

class Devices extends StatefulWidget {
  const Devices({super.key});
  @override
  State<Devices> createState() => _DevicesState();
}

class _DevicesState extends State<Devices> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) => Panel(title: 'Linked devices', children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Text('Open your relay’s address in a browser, choose “Link with your phone”, and scan the code it shows.', style: Theme.of(context).textTheme.bodyMedium),
    ),
    Live(
      query: App.i.engine.devices,
      builder: (c, all) => Column(children: [
        for (final d in all)
          ListTile(
            leading: Icon(d.current ? Icons.smartphone : Icons.laptop),
            title: Text(d.name),
            trailing: d.current
                ? null
                : TextButton(
                    onPressed: () async {
                      if (await confirm(c, title: 'Remove ${d.name}?', body: 'It is signed out and its messages are erased when it next connects.', action: 'Remove') && c.mounted) {
                        await attempt(c, () => App.i.engine.revokeDevice(d.id));
                      }
                    },
                    child: const Text('Remove'),
                  ),
          ),
      ]),
    ),
    Padding(
      padding: const EdgeInsets.all(20),
      child: FilledButton.icon(
        onPressed: _busy
            ? null
            : () async {
                final code = await go<String>(context, const Scanner(hint: 'Point at the code in your browser'));
                if (code == null || !context.mounted) return;
                setState(() => _busy = true);
                final ok = await attempt(context, () => App.i.engine.linkDevice(code));
                if (!context.mounted) return;
                setState(() => _busy = false);
                if (ok) toast(context, 'Device linked');
              },
        icon: const Icon(Icons.qr_code_scanner),
        label: Text(_busy ? 'Linking…' : 'Link a device'),
      ),
    ),
  ]);
}
