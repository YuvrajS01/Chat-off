import 'dart:async';
import 'dart:convert';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/models.dart';
import '../platform/platform.dart';
import 'theme.dart';
import 'widgets.dart';

/// Someone says that they are fine, or that they need help.
class SafeCard extends StatelessWidget {
  const SafeCard(this.m, {super.key, required this.width});
  final Msg m;
  final double width;

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), b = m.body, help = m.isHelp, c = t.hue(help ? 8 : 140);
    final at = b['la'] == null ? null : '${(b['la'] as num).toStringAsFixed(5)}, ${(b['lo'] as num).toStringAsFixed(5)}', acc = b['acc'] as int? ?? 0;
    return Paper(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        ColoredBox(
          color: c.back,
          child: Padding(
            padding: const EdgeInsets.all(s16),
            child: Row(children: [
              Icon(help ? LucideIcons.lifeBuoy : LucideIcons.shieldCheck, size: i24, color: c.front),
              const SizedBox(width: s12),
              Expanded(child: Text(help ? 'I need help' : 'I’m safe', style: x.titleMedium!.copyWith(color: c.front))),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(s16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (m.text.isNotEmpty) Text(m.text, style: x.bodyLarge),
            if (m.text.isNotEmpty) const SizedBox(height: s8),
            Text([?at, if (at != null && acc > 0) 'within ${acc < 1000 ? '$acc m' : '${(acc / 1000).round()} km'}', if (b['bat'] != null) 'Battery ${b['bat']}%', if (at == null && b['bat'] == null) 'No place given'].join('\n'), style: x.bodySmall),
            if (at != null) ...[
              const SizedBox(height: s12),
              // Looking at a map tells whoever makes the map. So only on request.
              OutlinedButton.icon(
                icon: Icon(isAndroid ? LucideIcons.map : LucideIcons.copy, size: i16), label: Text(isAndroid ? 'Open in maps' : 'Copy the place'),
                onPressed: () => isAndroid ? attempt(context, () => launchUrl(Uri.parse('geo:${b['la']},${b['lo']}?q=${b['la']},${b['lo']}'), mode: LaunchMode.externalApplication)) : copyText(context, at, 'Copied'),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Tells chosen people how we are, in as few steps as possible.
class CheckIn extends StatefulWidget {
  const CheckIn({super.key});
  @override
  State<CheckIn> createState() => _CheckInState();
}

class _CheckInState extends State<CheckIn> {
  final _note = TextEditingController();
  Set<String>? _to;
  bool _help = false, _where = false, _busy = false;

  @override
  void initState() {
    super.initState();
    App.i.engine.db.get('checkin').then((v) {
      if (!mounted) return;
      final j = v == null ? const {} : jsonDecode(v) as Map;
      setState(() {
        _to = {...(j['to'] as List? ?? const []).cast<String>()};
        _where = j['where'] == 1;
      });
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send(Set<String> to) async {
    if (_busy) return;
    setState(() => _busy = true);
    final e = App.i.engine;
    var told = false;
    final ok = await attempt(context, () async {
      await e.db.set('checkin', jsonEncode({'to': [...to], 'where': _where ? 1 : 0}));
      // Help must not wait for satellites. The place follows when it is known.
      final find = _where ? whereAmI() : null, note = _note.text, help = _help, all = [...to];
      final at = await find?.timeout(const Duration(seconds: 5), onTimeout: () => null);
      await e.checkIn(all, help: help, note: note, at: at, battery: await batteryLeft());
      if (find == null || at != null) return;
      unawaited(find.then((late) => late == null ? null : e.checkIn(all, help: help, at: late)).catchError((_) {}));
      if (mounted) toast(context, 'Sent. Your place follows if the phone finds it');
      told = true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    if (!told) toast(context, 'Sent to ${to.length == 1 ? '1 person' : '${to.length} people'}');
    Navigator.pop(context);
  }

  Widget _side(bool help, IconData icon, String label) {
    final t = Tone.of(context), on = _help == help, c = t.hue(help ? 8 : 140);
    return Expanded(
      child: Semantics(
        button: true, selected: on, label: label, excludeSemantics: true, onTap: () => setState(() => _help = help), //
        child: Material(
          color: on ? c.back : t.raised,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: on ? c.front : t.line, width: on ? 1.5 : 1)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              feel();
              setState(() => _help = help);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: s24, horizontal: s8),
              child: Column(children: [
                Icon(icon, size: i32, color: on ? c.front : t.quiet),
                const SizedBox(height: s8),
                Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium!.copyWith(color: on ? c.front : t.ink)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Panel(title: 'Check in', children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(s16, 0, s16, s16),
      child: Row(children: [_side(false, LucideIcons.shieldCheck, 'I’m safe'), const SizedBox(width: s12), _side(true, LucideIcons.lifeBuoy, 'I need help')]),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(s16, 0, s16, s16),
      child: TextField(controller: _note, maxLength: 200, decoration: const InputDecoration(hintText: 'Add a note, if you like', counterText: '')),
    ),
    Live(
      query: () => App.i.engine.peers('contact'),
      builder: (c, List<Peer> people) {
        final to = {for (final p in people) if (_to?.contains(p.uid) ?? false) p.uid};
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (canLocate)
            Group(note: 'The place goes only to the people below, locked like every message.', children: [
              SwitchListTile(secondary: const Patch(LucideIcons.mapPin, 344), title: const Text('Say where I am'), value: _where, onChanged: (v) => setState(() => _where = v)),
            ]),
          if (people.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(horizontal: s16), child: Text('Add someone first, then you can tell them how you are.', style: Theme.of(c).textTheme.bodyMedium))
          else
            Group(title: 'Who should know', note: 'Remembered for next time.', children: [
              for (final p in people)
                CheckboxListTile(
                  value: to.contains(p.uid), secondary: Avatar(p.label, id: p.uid, size: 36), title: Text(p.label), //
                  onChanged: (v) => setState(() => _to = v! ? {...to, p.uid} : ({...to}..remove(p.uid))),
                ),
            ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: s16),
            child: FilledButton(
              style: _help ? FilledButton.styleFrom(backgroundColor: Tone.of(c).danger, foregroundColor: Colors.white) : null,
              onPressed: to.isEmpty || _busy ? null : () => _send(to),
              child: Text(_busy ? (_where ? 'Finding your place…' : 'Sending…') : _help ? 'Ask for help' : 'Say I’m safe'),
            ),
          ),
          if (_help)
            Padding(padding: const EdgeInsets.fromLTRB(s16, s12, s16, 0), child: Text('This tells the people you chose. It does not call the emergency services.', textAlign: TextAlign.center, style: Theme.of(c).textTheme.bodySmall)),
        ]);
      },
    ),
  ]);
}
