import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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
  Widget build(BuildContext context) {
    const more = Icon(LucideIcons.chevronRight, size: 17);
    Widget icon(IconData i) => Icon(i, size: 18);
    return Panel(title: 'Settings', children: [
      Group(children: [
        Live(
          query: () async => e.name,
          builder: (c, name) => ListTile(
            leading: Avatar(name, size: 44),
            title: Text(name, style: Theme.of(c).textTheme.titleMedium),
            subtitle: Text(e.server.host),
            trailing: icon(LucideIcons.pencil),
            onTap: () async {
              final n = await askText(c, title: 'Your name', initial: name, action: 'Save');
              if (n != null && n.isNotEmpty) await e.rename(n);
            },
          ),
        ),
      ]),
      const Group(title: 'Appearance', children: [_Appearance()]),
      Group(title: 'Privacy', children: [
        _toggle('no_read', 'Read receipts', 'Let people see when you have read their messages', inverted: true),
        _toggle('relay_only', 'Hide my IP address in calls', 'Send calls through the relay. May add a little delay', also: (v) => App.i.calls.relayOnly = v),
        if (isAndroid) _toggle('hide_preview', 'Hide notification content', 'Show only that a message arrived'),
        ListTile(
          title: const Text('Reset invite link'),
          subtitle: const Text('People using an old link will need your approval'),
          trailing: icon(LucideIcons.rotateCcw),
          onTap: () async {
            await e.resetInvite();
            if (context.mounted) toast(context, 'Your old link no longer adds people automatically');
          },
        ),
      ]),
      if (App.i.meshSupported)
        Group(title: 'Without internet', children: [
          ValueListenableBuilder(
            valueListenable: App.i.meshState,
            builder: (c, m, _) => SwitchListTile(
              title: const Text('Nearby mode'),
              subtitle: Text(m.problem ?? (m.on ? (m.near == 0 ? 'Looking for phones with Tacitly…' : 'Connected to ${m.near} nearby') : 'Send texts over Bluetooth, passed along by other Tacitly phones. Uses more battery')),
              value: m.on,
              onChanged: App.i.setMesh,
            ),
          ),
        ]),
      Group(title: 'Your account', children: [
        if (e.isPrimary) ...[
          ListTile(leading: icon(LucideIcons.keyRound), title: const Text('Recovery phrase'), subtitle: const Text('The only way back in if you lose this phone'), trailing: more, onTap: () => go(context, const PhrasePage())),
          ListTile(
            leading: icon(LucideIcons.archive),
            title: const Text('Save a backup'),
            subtitle: const Text('Messages and contacts, locked with your recovery phrase. Photos and files are not included'),
            onTap: () => attempt(context, () async {
              final d = await e.exportBackup();
              final n = DateTime.now();
              final u = await FilePicker.saveFile(fileName: 'tacitly-${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}.backup', bytes: d);
              if (u != null && context.mounted) toast(context, 'Backup saved');
            }),
          ),
          ListTile(leading: icon(LucideIcons.monitorSmartphone), title: const Text('Linked devices'), subtitle: const Text('Use Tacitly in a browser'), trailing: more, onTap: () => go(context, const Devices())),
        ],
        ListTile(leading: icon(LucideIcons.scale), title: const Text('Open source licences'), trailing: more, onTap: () => showLicensePage(context: context, applicationName: 'Tacitly', applicationLegalese: 'AGPL-3.0')),
      ]),
      Group(children: [
        ListTile(
          leading: Icon(e.isPrimary ? LucideIcons.trash2 : LucideIcons.logOut, size: 18, color: Tone.of(context).danger),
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
      ]),
    ]);
  }
}

class _Appearance extends StatelessWidget {
  const _Appearance();
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: App.i.themeMode,
    builder: (c, mode, _) {
      final t = Tone.of(c), x = Theme.of(c).textTheme;
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Row(children: [
          for (final (m, icon, label) in const [(ThemeMode.system, LucideIcons.monitor, 'Match device'), (ThemeMode.light, LucideIcons.sun, 'Light'), (ThemeMode.dark, LucideIcons.moon, 'Dark')])
            Expanded(
              child: Semantics(
                button: true, selected: mode == m, label: label, excludeSemantics: true, onTap: () => App.i.setThemeMode(m), //
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => App.i.setThemeMode(m),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    decoration: BoxDecoration(color: mode == m ? t.fill : t.fill.withValues(alpha: 0), borderRadius: BorderRadius.circular(8)),
                    child: Column(children: [
                      Icon(icon, size: 18, color: mode == m ? t.ink : t.quiet),
                      const SizedBox(height: 7),
                      Text(label, style: x.labelMedium!.copyWith(color: mode == m ? t.ink : t.quiet)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
    },
  );
}

class PhrasePage extends StatelessWidget {
  const PhrasePage({super.key});
  @override
  Widget build(BuildContext context) {
    final w = App.i.engine.recoveryPhrase.split(' '), x = Theme.of(context).textTheme, t = Tone.of(context);
    return Panel(title: 'Recovery phrase', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Write these twelve words on paper, in order. Anyone who has them can become you, and nobody can recover them for you.', style: x.bodyLarge),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.line)),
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
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Text('Open your relay’s address in a browser, choose “Link with your phone”, and scan the code it shows.', style: Theme.of(context).textTheme.bodyMedium),
    ),
    Live(
      query: App.i.engine.devices,
      builder: (c, all) => Group(children: [
        for (final d in all)
          ListTile(
            leading: Icon(d.current ? LucideIcons.smartphone : LucideIcons.laptop, size: 18),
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
      padding: const EdgeInsets.symmetric(horizontal: 16),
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
        icon: const Icon(LucideIcons.scanLine, size: 17),
        label: Text(_busy ? 'Linking…' : 'Link a device'),
      ),
    ),
  ]);
}
