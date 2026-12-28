import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/update.dart';
import '../platform/platform.dart';
import 'theme.dart';
import 'widgets.dart';

enum _At { looking, latest, newer, none, offline }

/// Looks for a newer version when opened, never by itself: the app asks GitHub,
/// which learns the address it is asked from. A browser asks our own server.
class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key, this.look});

  /// Asks the server. Only tests bring their own.
  final Future<Found> Function(Uri server)? look;
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  final _server = App.i.engine.server;
  String get _from => kIsWeb ? _server.host : 'GitHub';
  var _at = _At.looking;
  Offer? _offer;
  Download? _load;
  double? _done;
  String? _file;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _load?.stop();
    super.dispose();
  }

  Future<void> _look() async {
    setState(() => _at = _At.looking);
    var at = _At.offline;
    try {
      final f = await (widget.look ?? lookForUpdate)(_server);
      _offer = f.offer;
      at = f.newer ? _At.newer : f.offer == null && !kIsWeb ? _At.none : _At.latest;
    } catch (_) {}
    if (mounted) setState(() => _at = at);
  }

  Future<void> _get() async {
    if (kIsWeb) return reloadApp();
    if (_done != null) return;
    final load = _load = Download(_offer!.file, _offer!.size);
    setState(() => _done = 0);
    final ok = await attempt(context, () async {
      final f = await load.run((d) {
        // Not for every piece that arrives, only when there is something to see.
        if (mounted && (d - (_done ?? 0) >= .005 || d == 1)) setState(() => _done = d);
      });
      if (!mounted) return;
      _file = f;
      await _install();
    });
    if (mounted) setState(() => _done = null);
    if (!ok) _file = null;
  }

  Future<void> _install() async {
    if (await installUpdate(_file!, _offer!)) return;
    _file = null;
    throw const FormatException('This file is not the update it should be, so it was deleted. Try again later.');
  }

  Future<void> _again() async {
    await attempt(context, _install);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, o = _offer;
    final (icon, hue, title, text) = switch (_at) {
      _At.looking => (LucideIcons.refreshCw, 212.0, 'Checking for updates', 'Asking $_from'),
      _At.latest => (LucideIcons.check, 140.0, 'You are up to date', 'Tacitly $appVersion is the latest version.'),
      _At.newer => (LucideIcons.gift, 284.0, o == null ? 'A new version is ready' : 'Tacitly ${o.version} is ready', o == null ? 'It opens as soon as the page loads again. Your chats stay as they are.' : 'You have $appVersion. The new one is a download of ${fileSize(o.size)}. Your chats stay as they are.'),
      _At.none => (LucideIcons.packageOpen, 43.0, 'Nothing for this phone', 'You have Tacitly $appVersion. The newest release has no download that fits this phone. You can look at all of them on GitHub.'),
      _At.offline => (LucideIcons.wifiOff, 8.0, 'Could not check', '$_from did not answer. You have Tacitly $appVersion.'),
    };
    return Panel(title: 'Updates', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s32, s24, s32, s24),
        child: Column(children: [
          Patch(icon, hue),
          const SizedBox(height: s16),
          Semantics(liveRegion: true, child: Text(title, textAlign: TextAlign.center, style: x.titleLarge)),
          const SizedBox(height: s4),
          Text(text, textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
          const SizedBox(height: s24),
          switch (_at) {
            _At.looking => const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            _At.newer when _done != null => Column(children: [
                ClipRRect(borderRadius: BorderRadius.circular(r8), child: LinearProgressIndicator(value: _done, minHeight: 8, color: t.main, backgroundColor: t.fill, semanticsLabel: 'Downloading')),
                const SizedBox(height: s8),
                Text(_done == 1 ? 'Checking the download' : '${(_done! * 100).round()}% of ${fileSize(o!.size)}. Keep this page open', textAlign: TextAlign.center, style: x.bodySmall),
              ]),
            _At.newer when _file != null => FilledButton.icon(onPressed: _again, icon: const Icon(LucideIcons.package, size: i16), label: const Text('Install')),
            _At.newer => FilledButton.icon(onPressed: _get, icon: const Icon(kIsWeb ? LucideIcons.refreshCw : LucideIcons.download, size: i16), label: const Text(kIsWeb ? 'Load it now' : 'Download and install')),
            _At.none => OutlinedButton.icon(onPressed: () => attempt(context, () => launchUrl(releases, mode: LaunchMode.externalApplication)), icon: const Icon(LucideIcons.externalLink, size: i16), label: const Text('Open GitHub')),
            _ => OutlinedButton(onPressed: _look, child: const Text('Check again')),
          },
        ]),
      ),
      if (_at == _At.newer && o != null && o.notes.isNotEmpty)
        Group(title: 'What is new', children: [
          for (final n in o.notes) ListTile(leading: Icon(LucideIcons.sparkle, size: i16, color: t.quiet), title: Text(n, style: x.bodyMedium)),
        ]),
      if (_at == _At.newer && !kIsWeb)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin(context)),
          child: Text('Android asks you to confirm. The first time, it also asks whether Tacitly may install apps. Only an update made with the same key as your app can take its place.\n\nThe download comes from GitHub, which sees your internet address, but not who you are or anything you write.\n\nGoogle may ask to scan the app first. That sends them the app, not your chats.', style: x.bodySmall),
        ),
    ]);
  }
}
