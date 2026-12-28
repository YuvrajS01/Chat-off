import 'dart:async';
import 'dart:math' show pi;
import 'dart:typed_data';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ring/ring.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/photo.dart';
import 'effects.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

BoxDecoration _card(Tone t) => BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line));

/// How long until [ms] from now, in one or two words.
String untilWords(int ms) {
  final min = (ms / 60000).ceil();
  String n(int v, String one) => '$v $one${v == 1 ? '' : 's'}';
  if (ms < 60000) return n((ms / 1000).ceil().clamp(1, 60), 'second');
  if (min < 60) return n(min, 'minute');
  if (min < 48 * 60) return n((min / 60).round(), 'hour');
  if (min < 60 * 24 * 60) return n((min / 1440).round(), 'day');
  if (min < 730 * 24 * 60) return n((min / 1440 / 30.44).round(), 'month');
  return n((min / 1440 / 365.25).round(), 'year');
}

/// Asks once whether reminders may be exact. Without that, Android can hold one
/// back until long after it was of use.
Future<void> beOnTime(BuildContext c) async {
  final e = App.i.engine;
  if (await Notices.punctual() || await e.db.get('asked_punctual') != null || !c.mounted) return;
  await e.db.set('asked_punctual', '1');
  if (!c.mounted) return;
  if (await confirm(c, title: 'Be on time?', body: 'While Tacitly is closed, Android may hold reminders back for a while. You can allow Tacitly to be exact.', action: 'Allow', danger: false)) await Notices.askPunctual(e);
}

/// When a time capsule should open. Null when nothing was chosen.
Future<DateTime?> pickOpening(BuildContext c) => pickMoment(c, 'When should it open?', 'Nobody can read it before then, not even you.', far: true);

/// A moment still to come, with a few that are likely. [far] offers a year.
Future<DateTime?> pickMoment(BuildContext c, String title, String note, {bool far = false, Widget? also}) async {
  final n = DateTime.now(), today = DateTime(n.year, n.month, n.day);
  final evening = today.add(const Duration(hours: 20));
  final pick = await pickOne<DateTime?>(c, [
    if (!far) Pick(LucideIcons.clock4, 'In 20 minutes', n.add(const Duration(minutes: 20))),
    Pick(LucideIcons.clock, 'In an hour', n.add(const Duration(hours: 1))),
    // Late at night, the next morning is still today.
    if (n.hour < 5) Pick(LucideIcons.sun, 'This morning at ${clock(today.add(const Duration(hours: 8)).millisecondsSinceEpoch)}', DateTime(n.year, n.month, n.day, 8)),
    if (evening.isAfter(n.add(const Duration(hours: 1)))) Pick(LucideIcons.moon, 'Tonight at ${clock(evening.millisecondsSinceEpoch)}', evening),
    if (n.hour >= 5) Pick(LucideIcons.sun, 'Tomorrow morning', DateTime(n.year, n.month, n.day + 1, 8)),
    Pick(LucideIcons.calendarDays, 'In a week', DateTime(n.year, n.month, n.day + 7, n.hour, n.minute)),
    if (far) Pick(LucideIcons.cake, 'In a year', DateTime(n.year + 1, n.month, n.day, n.hour, n.minute)),
    Pick(LucideIcons.calendar, 'Pick a day and time', DateTime(0)),
  ], header: (c) => Padding(
    padding: EdgeInsets.fromLTRB(isDense(c) ? s16 : s24, isDense(c) ? s8 : 0, s16, s8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(c).textTheme.labelLarge),
      const SizedBox(height: s4),
      Text(note, style: Theme.of(c).textTheme.bodySmall),
      ?also,
    ]),
  ));
  if (pick == null || pick.year != 0 || !c.mounted) return pick;
  final day = await showDatePicker(context: c, firstDate: today, lastDate: DateTime(n.year + 10), initialDate: DateTime(n.year, n.month, n.day + 1), helpText: 'Day', initialEntryMode: DatePickerEntryMode.calendarOnly);
  if (day == null || !c.mounted) return null;
  final at = await showTimePicker(context: c, initialTime: const TimeOfDay(hour: 9, minute: 0), helpText: 'Time');
  if (at == null || !c.mounted) return null;
  final when = DateTime(day.year, day.month, day.day, at.hour, at.minute);
  if (when.isAfter(DateTime.now())) return when;
  toast(c, 'Pick a time that is still to come');
  return null;
}

/// When to be reminded, and whether that should ring like a call.
Future<({DateTime at, bool ring})?> pickReminder(BuildContext c, {required bool ring, String title = 'Remind me', String note = 'Only you will know. The chat is marked as unread then.'}) async {
  var on = ring;
  final at = await pickMoment(c, title, note, also: Padding(
    padding: const EdgeInsets.only(top: s8),
    child: StatefulBuilder(builder: (c, set) => MergeSemantics(child: InkWell(
      borderRadius: BorderRadius.circular(r12), onTap: () => set(() => on = !on), //
      child: Row(children: [
        Icon(LucideIcons.phoneIncoming, size: isDense(c) ? i16 : i20, color: Tone.of(c).quiet),
        SizedBox(width: isDense(c) ? s8 : s16),
        Expanded(child: Text('Ring like a call', style: isDense(c) ? Theme.of(c).textTheme.bodyMedium : Theme.of(c).textTheme.bodyLarge)),
        Switch(value: on, onChanged: (v) => set(() => on = v)),
      ]),
    ))),
  ));
  return at == null ? null : (at: at, ring: on);
}

/// Sets a reminder, sees to it that Android lets it through, and says when it comes.
Future<void> setReminder(BuildContext c, String id, ({DateTime at, bool ring}) r) async {
  await App.i.engine.remind(id, r.at, ring: r.ring);
  if (c.mounted) await beOnTime(c);
  if (r.ring && c.mounted) await _lightUp(c);
  final at = r.at.millisecondsSinceEpoch;
  if (c.mounted) toast(c, '${r.ring ? 'Tacitly will call you' : 'You will be reminded'} ${dayLabel(at).toLowerCase()} at ${clock(at)}');
}

/// Asks once whether something that rings may light up a locked phone.
Future<void> _lightUp(BuildContext c) async {
  final db = App.i.engine.db;
  if (await Ring.mayLightUp() || await db.get('light_up') != null) return;
  await db.set('light_up', '1');
  if (!c.mounted) return;
  if (await confirm(c, title: 'Show it on a locked phone?', body: 'Android shows only a small notice while your phone is locked, until you allow more.', action: 'Allow', danger: false)) await Ring.askLightUp();
}

/// Writes a note that calls when its time has come.
Future<void> callMe(BuildContext c, String notes) async {
  final text = await askText(c, title: 'What should we call you about?', hint: 'Take the cake out of the oven', action: 'Pick a time', max: 300, lines: 4);
  if (text == null || text.isEmpty || !c.mounted) return;
  final r = await pickReminder(c, ring: true, title: 'When should we call?', note: 'It is kept here as a note. Only this device calls.');
  if (r == null || !c.mounted) return;
  await attempt(c, () async {
    final id = await App.i.engine.sendText(notes, text);
    if (c.mounted) await setReminder(c, id, r);
  });
}

/// A message that stays shut until its moment, with the wait drawn as a ring.
class CapsuleCard extends StatefulWidget {
  const CapsuleCard(this.m, {super.key, required this.width});
  final Msg m;
  final double width;
  @override
  State<CapsuleCard> createState() => _CapsuleCardState();
}

class _CapsuleCardState extends State<CapsuleCard> {
  Timer? _t;

  int get _left => widget.m.opens - DateTime.now().millisecondsSinceEpoch;

  void _wait() {
    _t?.cancel();
    if (_left <= 0) return;
    // Only as often as the words can change.
    _t = Timer(Duration(milliseconds: _left < 61000 ? 1000 : 30000), () {
      if (mounted) setState(_wait);
    });
  }

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _open() async {
    feel();
    if (await attempt(context, () => App.i.engine.openCapsule(widget.m.id)) && mounted) celebrate(context, 'confetti');
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, m = widget.m, left = _left, due = left <= 0;
    final whole = m.opens - m.ts, done = due || whole <= 0 ? 1.0 : (1 - left / whole).clamp(0.0, 1.0);
    return Container(
      width: widget.width, padding: const EdgeInsets.all(s16), decoration: _card(t), //
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox.square(
            dimension: 46,
            child: CustomPaint(
              painter: _Ring(done, t.line, t.signal),
              child: Spring(on: due, from: .5, child: Icon(due ? LucideIcons.gift : LucideIcons.lock, size: i20, color: due ? t.signal : t.quiet)),
            ),
          ),
          const SizedBox(width: s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Time capsule', style: x.labelLarge),
              const SizedBox(height: s4),
              Text(due ? 'Ready to be opened' : 'Opens in ${untilWords(left)}', style: x.bodySmall),
              if (!due) Text('${_day(m.opens)}, ${clock(m.opens)}', style: x.labelSmall),
            ]),
          ),
        ]),
        if (due) ...[const SizedBox(height: s12), FilledButton(onPressed: _open, child: const Text('Open it'))],
      ]),
    );
  }

  static String _day(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts), n = DateTime.now();
    final ahead = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
    return ahead == 1 ? 'Tomorrow' : dayLabel(ts);
  }
}

class _Ring extends CustomPainter {
  _Ring(this.done, this.back, this.front);
  final double done;
  final Color back, front;
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 3..strokeCap = StrokeCap.round, r = (Offset.zero & s).deflate(1.5);
    c.drawArc(r, 0, 2 * pi, false, p..color = back);
    if (done > 0) c.drawArc(r, -pi / 2, 2 * pi * done, false, p..color = front);
  }

  @override
  bool shouldRepaint(_Ring o) => o.done != done || o.back != back || o.front != front;
}

/// Stands for a photo that can be opened one time.
class OnceCard extends StatelessWidget {
  const OnceCard(this.m, {super.key, required this.width, required this.group});
  final Msg m;
  final double width;
  final bool group;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, mine = m.sender == App.i.engine.uid, ready = !mine && !m.spent;
    final card = Container(
      width: width, padding: const EdgeInsets.all(s16), //
      child: Row(children: [
        Container(
          width: s40, height: s40, alignment: Alignment.center, //
          decoration: BoxDecoration(shape: BoxShape.circle, color: ready ? t.main : t.fill),
          child: m.spent ? Icon(LucideIcons.check, size: i20, color: t.quiet) : Text('1', style: x.titleMedium!.copyWith(color: ready ? t.onMain : t.quiet, height: 1)),
        ),
        const SizedBox(width: s12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ready ? 'View photo' : 'Photo', style: x.labelLarge),
            const SizedBox(height: s4),
            Text(m.spent ? (mine && group ? 'Opened by everyone' : 'Opened') : (ready ? 'You can open it once' : (group ? 'Each person can open it once' : 'They can open it once')), style: x.bodySmall),
          ]),
        ),
      ]),
    );
    return Material(
      color: t.raised, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r20), side: BorderSide(color: t.line)), clipBehavior: Clip.antiAlias, //
      child: ready ? InkWell(onTap: () => go(context, OnceView(m), full: true), child: card) : card,
    );
  }
}

/// The photo itself. Leaving this page, or the app, is the end of it.
class OnceView extends StatefulWidget {
  const OnceView(this.m, {super.key});
  final Msg m;
  @override
  State<OnceView> createState() => _OnceViewState();
}

class _OnceViewState extends State<OnceView> with WidgetsBindingObserver {
  late final Future<Uint8List> _f = _get();

  Future<Uint8List> _get() async {
    final d = await App.i.engine.openOnce(widget.m.id), n = photoPixels(d);
    // As for any other photo: a tiny file can unpack into an enormous picture.
    if (n == 0 || n > 64000000) throw const FormatException('This picture cannot be shown here.');
    return d;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    App.i.coverScreen(true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) Navigator.maybePop(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    App.i.coverScreen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: buildTheme(Brightness.dark, App.i.accent.value),
    child: Builder(builder: (context) {
      final x = Theme.of(context).textTheme;
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, titleSpacing: 4, title: const Text('Gone when you close it')),
        body: Column(children: [
          Expanded(
            child: FutureBuilder(
              future: _f,
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(s32), child: Text(explain(s.error!), textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: Colors.white))));
                if (!s.hasData) return const Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)));
                return InteractiveViewer(maxScale: 6, child: SizedBox.expand(child: Image.memory(s.data!, fit: BoxFit.contain, semanticLabel: 'Photo', errorBuilder: (_, _, _) => const Icon(LucideIcons.imageOff, color: Colors.white))));
              },
            ),
          ),
          if (widget.m.text.isNotEmpty) SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(s16), child: Text(widget.m.text, textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis, style: x.bodyLarge!.copyWith(color: Colors.white)))),
        ]),
      );
    }),
  );
}
