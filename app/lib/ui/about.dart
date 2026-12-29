import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/checks.dart' show maxAbout;
import '../core/emoji.dart';
import 'appearance.dart' show ProfileTop;
import 'emoji.dart';
import 'photo.dart';
import 'theme.dart';
import 'widgets.dart';

/// The emoji a line about someone starts with, which also goes beside their name.
String moodOf(String about) {
  final first = about.isEmpty ? '' : about.characters.first;
  return onlyEmoji(first) ? first : '';
}

/// Ourselves, as our contacts see us. Leads to changing it.
class MyCard extends StatelessWidget {
  const MyCard({super.key, this.wide = false});
  final bool wide;
  @override
  Widget build(BuildContext context) => Live(
    query: () async => (App.i.engine.name, App.i.engine.about.now),
    builder: (c, d) {
      final (name, about) = d;
      final t = Tone.of(c), x = Theme.of(c).textTheme;
      return Semantics(
        button: true, label: about.isEmpty ? 'Say something about yourself' : 'Your about line: $about. Change it', excludeSemantics: true, onTap: () => go(c, const AboutPage()), //
        child: InkWell(
          borderRadius: BorderRadius.circular(r12),
          onTap: () => go(c, const AboutPage()),
          child: Padding(
            padding: EdgeInsets.fromLTRB(s8, wide ? s8 : s12, s12, wide ? s8 : s12),
            child: Row(children: [
              Avatar(name, id: App.i.engine.uid, size: wide ? 36 : s48),
              SizedBox(width: s12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: x.titleMedium),
                  const SizedBox(height: s2),
                  Text(about.isEmpty ? 'What are you up to?' : about, maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.bodySmall! : x.bodyMedium!).copyWith(color: about.isEmpty ? t.signal : t.quiet)),
                ]),
              ),
              Icon(LucideIcons.pencil, size: i16, color: t.quiet),
            ]),
          ),
        ),
      );
    },
  );
}

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});
  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const _ready = [
    ('👋', 'Available'), ('💼', 'At work'), ('📚', 'Studying'), ('🎬', 'At the movies'), ('🚗', 'Driving'), ('🔕', 'Can’t talk, text only'), //
    ('😴', 'Sleeping'), ('🌴', 'On holiday'), ('🤒', 'Not feeling well'), ('🔋', 'Battery about to die'),
  ];

  final _was = App.i.engine.about;
  late final _text = TextEditingController();
  late String _emoji;

  /// Null keeps it until it is changed. The end it already has is [_same].
  Duration? _time;
  static const _same = Duration(microseconds: 1);

  @override
  void initState() {
    super.initState();
    final now = _was.now;
    _emoji = moodOf(now);
    _text.text = now.substring(_emoji.length).trim();
    if (now.isNotEmpty && _was.until > 0) _time = _same;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _line => [_emoji, _text.text.trim()].where((s) => s.isNotEmpty).join(' ');

  Future<void> _save(String line) async {
    final n = DateTime.now();
    final time = _time == _same ? DateTime.fromMillisecondsSinceEpoch(_was.until).difference(n) : _time;
    // The end came while this page was open.
    if (time != null && time.isNegative) line = '';
    if (!await attempt(context, () => App.i.engine.setAbout(line, time: time)) || !mounted) return;
    toast(context, line.isEmpty ? 'Cleared' : 'Your contacts can see it now');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, n = DateTime.now(), had = _was.now.isNotEmpty;
    return Panel(title: 'About you', children: [
      ProfileTop(
        App.i.engine.uid,
        child: Stack(clipBehavior: Clip.none, children: [
          Semantics(
            container: true, button: true, label: 'Change your photo', excludeSemantics: true, onTap: () => changePhoto(context, App.i.engine.uid), //
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => changePhoto(context, App.i.engine.uid),
              child: Live(query: () async => App.i.engine.name, builder: (_, n) => Avatar(n, id: App.i.engine.uid, size: 96)),
            ),
          ),
          Positioned(
            right: -6, bottom: -4, //
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : steady,
              switchInCurve: lively, switchOutCurve: const Interval(.5, 1),
              transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
              child: _emoji.isEmpty
                  ? const SizedBox.shrink()
                  : Container(
                      key: ValueKey(_emoji), width: s40, height: s40, alignment: Alignment.center, //
                      decoration: BoxDecoration(color: t.raised, shape: BoxShape.circle, border: Border.all(color: t.line)),
                      child: ExcludeSemantics(child: Text(_emoji, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: i20, height: 1.15))),
                    ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: s24),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            MergeSemantics(child: Semantics(
              label: _emoji.isEmpty ? 'Choose an emoji' : 'Change the emoji, now $_emoji',
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.square(s48), fixedSize: const Size.square(s48), padding: EdgeInsets.zero),
                onPressed: () async {
                  final s = await pickEmoji(context);
                  if (s != null && mounted) setState(() => _emoji = s);
                },
                child: ExcludeSemantics(child: _emoji.isEmpty ? Icon(LucideIcons.smilePlus, size: i20, color: t.quiet) : Text(_emoji, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: i20, height: 1.15))),
              ),
            )),
            const SizedBox(width: s8),
            Expanded(
              child: TextField(
                controller: _text, maxLength: maxAbout - 16, onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.sentences, //
                onSubmitted: (_) => _line.isEmpty ? null : _save(_line),
                decoration: const InputDecoration(hintText: 'What are you up to?', counterText: ''),
              ),
            ),
          ]),
          const SizedBox(height: s16),
          Semantics(header: true, child: Text('Clear it after', style: x.labelLarge)),
          const SizedBox(height: s8),
          Wrap(spacing: s8, children: [
            if (had && _was.until > 0) Pill('At ${untilTime(_was.until)}', on: _time == _same, onTap: () => setState(() => _time = _same)),
            for (final (v, s) in [
              (null, 'Never'), (const Duration(hours: 1), '1 hour'), (const Duration(hours: 4), '4 hours'), //
              (DateTime(n.year, n.month, n.day + 1).difference(n), 'Today'), (const Duration(days: 7), 'A week'),
            ])
              Pill(s, on: s == 'Today' ? _today : !_today && _time == v, onTap: () => setState(() {
                _time = v;
                _today = s == 'Today';
              })),
          ]),
          const SizedBox(height: s16),
          FilledButton(onPressed: _line.isEmpty || (_line == _was.now && _time == (_was.until > 0 ? _same : null)) ? null : () => _save(_line), child: const Text('Save')),
          if (had) Padding(padding: const EdgeInsets.only(top: s8), child: TextButton(onPressed: () => _save(''), child: const Text('Clear it now'))),
          const SizedBox(height: s24),
        ]),
      ),
      Group(title: 'Or choose one', note: 'Only people you have added see this. It is locked on its way, like your messages.', children: [
        for (final (e, s) in _ready)
          ListTile(
            leading: ExcludeSemantics(child: Text(e, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: i20))), title: Text(s), //
            trailing: _was.now == '$e $s' ? Icon(LucideIcons.check, size: i16, color: t.signal, semanticLabel: 'Now') : null, onTap: () => _save('$e $s'),
          ),
      ]),
    ]);
  }

  /// "Today" is a different length each time, so it is remembered by name.
  bool _today = false;
}
