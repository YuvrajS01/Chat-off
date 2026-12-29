import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/calls.dart' show CallPhase;
import '../core/reply.dart';
import '../core/tones.dart';
import '../core/update.dart';
import '../platform/platform.dart';
import 'about.dart';
import 'add.dart';
import 'agenda.dart';
import 'appearance.dart';
import 'calls.dart' show LightUp;
import 'details.dart' show EditBadge;
import 'help.dart';
import 'nearby.dart';
import 'photo.dart';
import 'phrases.dart';
import 'safe.dart';
import 'starred.dart';
import 'storage.dart';
import 'theme.dart';
import 'update.dart';
import 'widgets.dart';

class Settings extends StatefulWidget {
  const Settings({super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  final e = App.i.engine;

  @override
  Widget build(BuildContext context) {
    const more = Icon(LucideIcons.chevronRight, size: i16);
    return Panel(title: 'Settings', children: [
      Group(children: [
        Live(
          query: () async => e.name,
          builder: (c, name) => Padding(
            padding: const EdgeInsets.fromLTRB(s16, s16, s12, s16),
            child: Row(children: [
              Semantics(
                container: true, button: true, label: 'Change your photo', //
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => changePhoto(c, e.uid),
                  child: Stack(clipBehavior: Clip.none, children: [Avatar(name, id: e.uid, size: 64), const Positioned(right: -4, bottom: -4, child: EditBadge(size: 26))]),
                ),
              ),
              const SizedBox(width: s16),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(r8),
                  onTap: () => go(c, const AboutPage()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: s8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.titleLarge),
                      const SizedBox(height: s4),
                      Text(e.about.now.isEmpty ? 'What are you up to?' : e.about.now, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.bodyMedium!.copyWith(color: e.about.now.isEmpty ? Tone.of(c).signal : Tone.of(c).quiet)),
                    ]),
                  ),
                ),
              ),
              Tool('Change your name', LucideIcons.pencil, () async {
                final n = await askText(c, title: 'Your name', note: 'Everyone you chat with sees this name.', initial: name, action: 'Save');
                if (n != null && n.isNotEmpty) await e.rename(n);
              }),
            ]),
          ),
        ),
      ]),
      Group(children: [
        ListTile(leading: const Patch(LucideIcons.palette, 284), title: const Text('Appearance'), trailing: more, onTap: () => go(context, const Appearance())),
        ListTile(leading: const Patch(LucideIcons.shieldCheck, 212), title: const Text('Privacy'), trailing: more, onTap: () => go(context, const PrivacyPage())),
        if (isAndroid || canNotify) ListTile(leading: const Patch(LucideIcons.bell, 344), title: const Text('Notifications'), trailing: more, onTap: () => go(context, const NoticesPage())),
        ListTile(leading: const Patch(LucideIcons.calendarHeart, 8), title: const Text('Coming up'), trailing: more, onTap: () => go(context, const Agenda())),
        if (!App.i.meshSupported) ListTile(leading: const Patch(LucideIcons.lifeBuoy, 96), title: const Text('Check in'), trailing: more, onTap: () => go(context, const CheckIn())),
        ListTile(leading: const Patch(LucideIcons.star, 43), title: const Text('Starred messages'), trailing: more, onTap: () => go(context, const Starred())),
        ListTile(leading: const Patch(LucideIcons.messageSquareQuote, 140), title: const Text('Quick phrases'), trailing: more, onTap: () => go(context, const PhrasesPage())),
        ListTile(leading: const Patch(LucideIcons.hardDrive, 190), title: const Text('Storage'), trailing: more, onTap: () => go(context, const Storage())),
      ]),
      if (App.i.meshSupported)
        Group(children: [
          ValueListenableBuilder(
            valueListenable: App.i.meshState,
            builder: (c, m, _) => ListTile(
              leading: const Patch(LucideIcons.bluetooth, 234),
              title: const Text('Nearby'),
              subtitle: Text(!m.on ? 'Chat without internet' : m.near == 0 ? 'Looking for phones' : m.near == 1 ? '1 phone nearby' : '${m.near} phones nearby'),
              trailing: more,
              onTap: () => go(context, const Nearby()),
            ),
          ),
        ]),
      if (e.isPrimary)
        Group(title: 'Your account', children: [
          ListTile(leading: const Patch(LucideIcons.keyRound, 26), title: const Text('Recovery phrase'), subtitle: const Text('Brings your account back if you lose this device'), trailing: more, onTap: () => showPhrase(context)),
          ListTile(
            leading: const Patch(LucideIcons.archive, 166),
            title: const Text('Save a backup'),
            subtitle: const Text('Messages and contacts in a locked file, without photos'),
            onTap: () => attempt(context, () async {
              final d = await e.exportBackup();
              final n = DateTime.now();
              final u = await FilePicker.saveFile(fileName: 'tacitly-${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}.backup', bytes: d);
              if (u != null && context.mounted) toast(context, 'Backup saved');
            }),
          ),
          ListTile(leading: const Patch(LucideIcons.monitorSmartphone, 258), title: const Text('Linked devices'), trailing: more, onTap: () => go(context, const Devices())),
        ]),
      Group(title: 'About', children: [
        ListTile(leading: const Patch(LucideIcons.circleQuestionMark, 212), title: const Text('How Tacitly works'), trailing: more, onTap: () => go(context, const Help())),
        ListTile(leading: const Patch(LucideIcons.download, 26), title: const Text('Check for updates'), subtitle: const Text('You have version $appVersion'), trailing: more, onTap: () => go(context, const UpdatePage())),
        ListTile(leading: const Patch(LucideIcons.server, 140), title: const Text('Your server'), trailing: Text(e.server.host, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Tone.of(context).quiet))),
        ListTile(leading: const Patch(LucideIcons.scale, 318), title: const Text('Open source licences'), trailing: more, onTap: () => showLicensePage(context: context, applicationName: 'Tacitly', applicationLegalese: 'AGPL-3.0')),
      ]),
      Group(children: [
        ListTile(
          leading: Patch(e.isPrimary ? LucideIcons.trash2 : LucideIcons.logOut, 0),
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
        ListTile(
          leading: const Patch(LucideIcons.eraser, 0),
          title: Text(kIsWeb ? 'Erase this browser' : 'Erase this phone', style: TextStyle(color: Tone.of(context).danger)),
          subtitle: Text(e.isPrimary && !kIsWeb ? 'At once, also without internet. Or tap “Chats” three times' : 'At once, also without internet'),
          onTap: () => askErase(context),
        ),
      ]),
    ]);
  }
}

/// For when everything has to go right now.
Future<void> askErase(BuildContext c) async {
  final main = App.i.engine.isPrimary;
  final ok = await confirm(
    c,
    title: 'Erase everything here?',
    body: 'Every message, photo and key is erased from this ${kIsWeb ? 'browser' : 'phone'} at once${kIsWeb ? '' : ', and the app closes'}. It cannot be undone.\n\n'
        '${main ? 'Your account stays on the server. Only your recovery phrase brings it back, without your messages.' : 'Your main phone keeps its copy.'}',
    action: 'Erase now',
  );
  if (ok) await App.i.erase();
}

Widget _toggle(String key, IconData i, String title, String sub, {bool inverted = false, void Function(bool)? also, Future<bool> Function(bool)? may}) => Live(
  query: () async => (await App.i.engine.db.get(key) != null) != inverted,
  builder: (c, on) => SwitchListTile(
    secondary: Icon(i, size: i20),
    title: Text(title),
    subtitle: Text(sub),
    value: on,
    onChanged: (v) async {
      if (may != null && !await may(v)) return;
      await App.i.engine.db.set(key, v != inverted ? '1' : null);
      also?.call(v);
      App.i.engine.refresh();
    },
  ),
);

/// What others can see, and what this phone gives away.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => Panel(title: 'Privacy', children: [
      Group(title: 'What people see', children: [
        _toggle('no_read', LucideIcons.checkCheck, 'Read receipts', 'Let people see when you have read their messages', inverted: true),
        _toggle('no_typing', LucideIcons.messageCircleMore, 'Typing indicator', 'Show when you are writing, and see when others are. Turning it off works both ways', inverted: true),
        _toggle('no_clean', LucideIcons.link2Off, 'Clean links', 'Take out the parts of a link that tell shops and ad networks who passed it on', inverted: true),
        _toggle('relay_only', LucideIcons.globeLock, 'Hide my internet address in calls', 'Direct calls show it to the other person, and it hints at your rough location. This sends calls through the server instead, with a little delay', also: (v) => App.i.calls.relayOnly = v),
      ]),
      if (isAndroid)
        Group(title: 'On this phone', children: [
          _toggle('lock', LucideIcons.fingerprint, 'Lock Tacitly', 'Ask for your fingerprint, face or screen lock after a minute away', may: (v) async => v || await App.i.prove(), also: (v) async {
            if (!await App.i.setLock(v) && context.mounted) toast(context, 'Set up a screen lock on this phone first');
          }),
          _toggle('private_screen', LucideIcons.eyeOff, 'Hide from recent apps', 'Blocks screenshots, and leaves the preview in the app switcher blank', also: App.i.setPrivateScreen),
        ]),
      Group(title: 'Your invite link', children: [
        ListTile(
          leading: const Icon(LucideIcons.rotateCcw, size: i20),
          title: const Text('Make a new invite link'),
          subtitle: const Text('Do this if your link got around. Anyone using the old one will need your approval'),
          onTap: () async {
            await App.i.engine.resetInvite();
            if (context.mounted) toast(context, 'You have a new link. The old one now needs your approval');
          },
        ),
      ]),
    ]);
}

class NoticesPage extends StatelessWidget {
  const NoticesPage({super.key});

  Future<void> _keep(List<String> all) async {
    await setQuickReplies(App.i.engine.db, all);
    App.i.engine.refresh();
  }

  Future<void> _write(BuildContext c, List<String> all, int i) async {
    final s = await askText(c, title: 'Quick reply', initial: i < all.length ? all[i] : '', action: 'Save', max: 60, hint: 'On my way');
    if (s == null || s.isEmpty) return;
    final others = [...all];
    i < all.length ? others[i] = s : others.add(s);
    await _keep([...{...others}]);
  }

  @override
  Widget build(BuildContext context) => Panel(title: 'Notifications', children: [
      Group(note: 'To silence one chat, open it, tap ⋮ and choose “Mute”.', children: [
        if (canNotify)
          Live(
            query: () async => mayNotify && await App.i.engine.db.get('notify') == '1',
            builder: (c, on) => SwitchListTile(
              secondary: const Icon(LucideIcons.bellRing, size: i20), title: const Text('Notifications on this computer'), subtitle: const Text('Shown by your browser while this page is open. Nothing about them goes to anyone else'), //
              value: on,
              onChanged: (v) async {
                if (!await App.i.setNotices(v) && c.mounted) toast(c, 'Your browser does not allow it for this page. You can change that beside the address');
              },
            ),
          ),
        const LightUp(),
        _toggle('hide_preview', LucideIcons.bell, 'Hide notification content', 'Show only that a message arrived'),
      ]),
      if (isAndroid) const RingtoneChoice(),
      if (isAndroid)
        Live(
          query: () => quickReplies(App.i.engine.db),
          builder: (c, all) => Group(
            title: 'Quick replies', note: 'Tap “Reply” on a notification, or “Message” on a call, to send one. Not while Tacitly or the chat is locked, or while content is hidden.', //
            children: [
              for (final (i, s) in all.indexed)
                ListTile(
                  leading: const Icon(LucideIcons.reply, size: i20), title: Text(s, maxLines: 2, overflow: TextOverflow.ellipsis), //
                  onTap: () => _write(c, all, i),
                  trailing: Tool('Remove “$s”', LucideIcons.x, () => _keep([...all]..removeAt(i))),
                ),
              if (all.length < maxReplies) ListTile(leading: const Icon(LucideIcons.plus, size: i20), title: const Text('Add a quick reply'), onTap: () => _write(c, all, all.length)),
            ],
          ),
        ),
    ]);
}

/// Which ringtone calls have. Ours is heard when chosen, for as long as this is
/// on screen.
class RingtoneChoice extends StatefulWidget {
  const RingtoneChoice({super.key, this.play = playTone});
  final Future<void> Function(Tones?, {bool aloud}) play;
  @override
  State<RingtoneChoice> createState() => _RingtoneChoiceState();
}

class _RingtoneChoiceState extends State<RingtoneChoice> {
  bool _heard = false;
  late final _life = AppLifecycleListener(onHide: _quiet);

  @override
  void initState() {
    super.initState();
    _life; // Starts listening.
  }

  @override
  void dispose() {
    _life.dispose();
    _quiet();
    super.dispose();
  }

  /// Leaves the sounds of a call alone.
  void _quiet() {
    if (!_heard) return;
    _heard = false;
    if (App.i.calls.phase == CallPhase.idle) unawaited(widget.play(null));
  }

  Future<void> _choose(bool own) async {
    await App.i.engine.db.set('ringtone', own ? null : 'phone');
    if (!own) return _quiet();
    // The page may be gone by now.
    if (!mounted || App.i.calls.phase != CallPhase.idle) return;
    _heard = true;
    await widget.play(Tones.ring, aloud: true);
  }

  Widget _tune(String title, String note, bool on, Future<void> Function() choose) => Semantics(
    inMutuallyExclusiveGroup: true, checked: on, //
    child: ListTile(
      leading: Icon(on ? LucideIcons.circleCheckBig : LucideIcons.circle, size: i20), title: Text(title), subtitle: Text(note), //
      onTap: () async {
        await choose();
        App.i.engine.refresh();
      },
    ),
  );

  @override
  Widget build(BuildContext context) => Live(
    query: () async => await App.i.engine.db.get('ringtone') != 'phone',
    builder: (c, own) => Group(title: 'Ringtone', children: [
      _tune('Tacitly', 'Tap to hear it', own, () => _choose(true)),
      _tune('Same as your phone', 'The one you chose in Android’s settings', !own, () => _choose(false)),
    ]),
  );
}

/// The words are the account, so a borrowed phone must not show them.
Future<void> showPhrase(BuildContext c) async {
  if (await App.i.prove() && c.mounted) await go(c, const PhrasePage());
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
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Write these twelve words on paper, in order, and keep them somewhere safe. If you lose this device, they are the only way to get your account back.\n\nNever share them. Anyone who has them can use your account.', style: x.bodyLarge),
          const SizedBox(height: s24),
          Container(
            padding: const EdgeInsets.all(s16),
            decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
            child: Row(children: [
              for (var col = 0; col < 2; col++)
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (var i = col * 6; i < col * 6 + 6; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: s8),
                        child: Row(children: [SizedBox(width: 26, child: Text('${i + 1}', style: x.bodySmall)), Flexible(child: Text(w[i], style: x.titleMedium))]),
                      ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: s16),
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
          const SizedBox(height: s8),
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
      padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
      child: Text('On your computer, open ${App.i.engine.server.host} in a browser and choose “Link with your phone”. Then scan the code it shows.', style: Theme.of(context).textTheme.bodyLarge),
    ),
    Live(
      query: App.i.engine.devices,
      builder: (c, all) => Group(children: [
        for (final d in all)
          ListTile(
            leading: Icon(d.current ? LucideIcons.smartphone : LucideIcons.laptop, size: i20),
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
      padding: const EdgeInsets.symmetric(horizontal: s16),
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
                if (!mine || !await App.i.prove() || !context.mounted) return;
                setState(() => _busy = true);
                final ok = await attempt(context, () => App.i.engine.linkDevice(code));
                if (!context.mounted) return;
                setState(() => _busy = false);
                if (ok) toast(context, 'Device linked');
              },
        icon: const Icon(LucideIcons.scanLine, size: i16),
        label: Text(_busy ? 'Linking…' : 'Link a device'),
      ),
    ),
  ]);
}
