import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../platform/platform.dart';
import 'add.dart';
import 'details.dart' show EditBadge;
import 'help.dart';
import 'photo.dart';
import 'theme.dart';
import 'widgets.dart';

class Settings extends StatefulWidget {
  const Settings({super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  final e = App.i.engine;

  Widget _toggle(String key, IconData i, String title, String sub, {bool inverted = false, void Function(bool)? also}) => Live(
    query: () async => (await e.db.get(key) != null) != inverted,
    builder: (c, on) => SwitchListTile(
      secondary: Icon(i, size: 18),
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
          builder: (c, name) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 10, 16),
            child: Row(children: [
              Semantics(
                container: true, button: true, label: 'Change your photo', //
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => changePhoto(c, e.uid),
                  child: Stack(clipBehavior: Clip.none, children: [Avatar(name, id: e.uid, size: 64), const Positioned(right: -4, bottom: -4, child: EditBadge(size: 26))]),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.titleLarge),
                  const SizedBox(height: 3),
                  Text('Only people you add see your photo', style: Theme.of(c).textTheme.bodySmall),
                ]),
              ),
              Tool('Change your name', LucideIcons.pencil, () async {
                final n = await askText(c, title: 'Your name', note: 'Everyone you chat with sees this name.', initial: name, action: 'Save');
                if (n != null && n.isNotEmpty) await e.rename(n);
              }),
            ]),
          ),
        ),
      ]),
      const Group(title: 'Appearance', children: [_Appearance()]),
      Group(title: 'Privacy', children: [
        _toggle('no_read', LucideIcons.checkCheck, 'Read receipts', 'Let people see when you have read their messages', inverted: true),
        _toggle('no_typing', LucideIcons.messageCircleMore, 'Typing indicator', 'Show when you are writing, and see when others are. Turning it off works both ways', inverted: true),
        _toggle('relay_only', LucideIcons.globeLock, 'Hide my internet address in calls', 'Direct calls show it to the other person, and it hints at your rough location. This sends calls through the server instead, with a little delay', also: (v) => App.i.calls.relayOnly = v),
        if (isAndroid) _toggle('hide_preview', LucideIcons.bell, 'Hide notification content', 'Show only that a message arrived'),
        if (isAndroid) ...[
          _toggle('lock', LucideIcons.fingerprint, 'Lock Tacitly', 'Ask for your fingerprint, face or screen lock after a minute away', also: (v) async {
            if (!await App.i.setLock(v) && context.mounted) toast(context, 'Set up a screen lock on this phone first');
          }),
          _toggle('private_screen', LucideIcons.eyeOff, 'Hide from recent apps', 'Blocks screenshots, and leaves the preview in the app switcher blank', also: App.i.setPrivateScreen),
        ],
        ListTile(
          leading: icon(LucideIcons.rotateCcw),
          title: const Text('Make a new invite link'),
          subtitle: const Text('Do this if your link got around. Anyone using the old one will need your approval'),
          onTap: () async {
            await e.resetInvite();
            if (context.mounted) toast(context, 'You have a new link. The old one now needs your approval');
          },
        ),
      ]),
      if (App.i.meshSupported)
        Group(title: 'Without internet', children: [
          ValueListenableBuilder(
            valueListenable: App.i.meshState,
            builder: (c, m, _) => SwitchListTile(
              secondary: icon(LucideIcons.bluetooth),
              title: const Text('Nearby mode'),
              subtitle: Text(m.problem ?? (m.on ? (m.near == 0 ? 'Looking for phones with Tacitly…' : 'Connected to ${m.near} nearby') : 'Send texts over Bluetooth when there is no internet. Other phones with Tacitly pass them along. Uses more battery')),
              value: m.on,
              onChanged: App.i.setMesh,
            ),
          ),
        ]),
      Group(title: 'Your account', children: [
        if (e.isPrimary) ...[
          ListTile(leading: icon(LucideIcons.keyRound), title: const Text('Recovery phrase'), subtitle: const Text('Twelve words that bring your account back if you lose this device'), trailing: more, onTap: () => go(context, const PhrasePage())),
          ListTile(
            leading: icon(LucideIcons.archive),
            title: const Text('Save a backup'),
            subtitle: const Text('A locked file with your messages and contacts, but not photos or files. It opens only with your recovery phrase'),
            onTap: () => attempt(context, () async {
              final d = await e.exportBackup();
              final n = DateTime.now();
              final u = await FilePicker.saveFile(fileName: 'tacitly-${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}.backup', bytes: d);
              if (u != null && context.mounted) toast(context, 'Backup saved');
            }),
          ),
          ListTile(leading: icon(LucideIcons.monitorSmartphone), title: const Text('Linked devices'), subtitle: const Text('Use this account on your computer'), trailing: more, onTap: () => go(context, const Devices())),
        ],
      ]),
      Group(title: 'About', children: [
        ListTile(leading: icon(LucideIcons.circleQuestionMark), title: const Text('How Tacitly works'), subtitle: const Text('Codes, privacy and what to do if you lose your phone'), trailing: more, onTap: () => go(context, const Help())),
        ListTile(leading: icon(LucideIcons.server), title: const Text('Your server'), trailing: Text(e.server.host, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Tone.of(context).quiet))),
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
              body: e.isPrimary ? 'This erases your messages on this device, removes your account from the server and signs out linked devices. It cannot be undone.' : 'Messages on this device will be erased. Your phone keeps its copy.',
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.themeMode, App.i.accent]),
    builder: (c, _) {
      final t = Tone.of(c), x = Theme.of(c).textTheme, mode = App.i.themeMode.value, accent = App.i.accent.value;
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              for (final (m, icon, label) in const [(ThemeMode.system, LucideIcons.monitor, 'Device'), (ThemeMode.light, LucideIcons.sun, 'Light'), (ThemeMode.dark, LucideIcons.moon, 'Dark')])
                Expanded(
                  child: Semantics(
                    button: true, selected: mode == m, label: label, excludeSemantics: true, onTap: () => App.i.setThemeMode(m), //
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => App.i.setThemeMode(m),
                      child: Container(
                        height: 36,
                        decoration: mode == m
                            ? BoxDecoration(color: t.dark ? const Color(0xFF3A3A3A) : t.paper, borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 3, offset: Offset(0, 1))])
                            : null,
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(icon, size: 16, color: mode == m ? t.ink : t.quiet),
                          const SizedBox(width: 7),
                          Text(label, style: x.labelMedium!.copyWith(color: mode == m ? t.ink : t.quiet)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 4, runSpacing: 4, alignment: WrapAlignment.spaceBetween, children: [
            for (final a in Accent.values)
              Semantics(
                button: true, selected: a == accent, label: '${a.label} accent', excludeSemantics: true, onTap: () => App.i.setAccent(a), //
                child: Tooltip(
                  message: a.label,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => App.i.setAccent(a),
                    child: Container(
                      width: 40, height: 40, padding: const EdgeInsets.all(5), //
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: a == accent ? t.ink : Colors.transparent, width: 2)),
                      child: DecoratedBox(
                        decoration: BoxDecoration(shape: BoxShape.circle, color: a == Accent.neutral ? t.quiet : a.fill),
                        child: a == accent ? const Icon(LucideIcons.check, size: 15, color: Colors.white) : null,
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      );
    },
  );
}

class PhrasePage extends StatefulWidget {
  const PhrasePage({super.key});
  @override
  State<PhrasePage> createState() => _PhrasePageState();
}

class _PhrasePageState extends State<PhrasePage> {
  @override
  void initState() {
    super.initState();
    App.i.coverScreen(true);
  }

  @override
  void dispose() {
    App.i.coverScreen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = App.i.engine.recoveryPhrase.split(' '), x = Theme.of(context).textTheme, t = Tone.of(context);
    return Panel(title: 'Recovery phrase', children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Write these twelve words on paper, in order, and keep them somewhere safe. If you lose this device, they are the only way to get your account back.\n\nNever share them. Anyone who has them can use your account.', style: x.bodyLarge),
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
          FilledButton(
            onPressed: () async {
              await App.i.engine.db.set('phrase_saved', '1');
              App.i.engine.refresh();
              if (!context.mounted) return;
              Navigator.pop(context);
              toast(context, 'Good. Keep those words safe');
            },
            child: const Text('I have written them down'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              if (!await copySecret(w.join(' '))) {
                if (context.mounted) await copyText(context, w.join(' '), 'Copied. Clear your clipboard after saving it');
              } else if (context.mounted) {
                toast(context, 'Copied. It is cleared again in a minute');
              }
            },
            child: const Text('Copy instead'),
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
      child: Text('On your computer, open ${App.i.engine.server.host} in a browser and choose “Link with your phone”. Then scan the code it shows.', style: Theme.of(context).textTheme.bodyLarge),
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
                        var told = true;
                        final ok = await attempt(c, () async => told = await App.i.engine.revokeDevice(d.id));
                        if (ok && !told && c.mounted) toast(c, 'You are offline. It is signed out as soon as you reconnect');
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
                // A code from somewhere else, such as a web page, would hand over the account.
                final mine = await confirm(
                  context,
                  title: 'Is this your own device?', danger: false, action: 'Link it', //
                  body: 'It will be able to read your messages and send new ones as you. Only continue if the code is on your own screen, at ${App.i.engine.server.host}.',
                );
                if (!mine || !context.mounted) return;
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
