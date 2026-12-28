import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'keep.dart' show beOnTime, untilWords;
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// A page torn from a calendar.
class DayTile extends StatelessWidget {
  const DayTile(this.ts, {super.key, this.over = false});
  final int ts;
  final bool over;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, d = DateTime.fromMillisecondsSinceEpoch(ts);
    return ExcludeSemantics(
      child: Container(
        width: s48, clipBehavior: Clip.antiAlias, //
        decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r12), border: Border.all(color: t.line)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: double.infinity, padding: const EdgeInsets.symmetric(vertical: s2), color: over ? t.fill : t.stop, alignment: Alignment.center, //
            child: Text(monthName(d.month), textScaler: TextScaler.noScaling, style: x.labelSmall!.copyWith(fontWeight: FontWeight.w600, color: over ? t.quiet : Colors.white)),
          ),
          Padding(padding: const EdgeInsets.symmetric(vertical: s4), child: Text('${d.day}', textScaler: TextScaler.noScaling, style: x.titleLarge!.copyWith(color: over ? t.quiet : t.ink))),
        ]),
      ),
    );
  }
}

/// Something to do together: when, where, and who is coming.
class PlanCard extends StatelessWidget {
  const PlanCard(this.m, {super.key, required this.width, required this.names, required this.onWho, required this.canAnswer});
  final Msg m;
  final double width;
  final Map<String, String> names;

  /// Opens the list of who said what.
  final VoidCallback onWho;
  final bool canAnswer;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, e = App.i.engine;
    final left = m.planned - DateTime.now().millisecondsSinceEpoch, over = left < -3 * 3600000, ours = m.votes[e.uid]?.firstOrNull;
    List<String> said(int i) => [for (final v in m.votes.entries) if (v.value.contains(i)) v.key];
    final coming = said(0), maybe = said(1).length;
    void answer(int i) {
      feel();
      if (i == 0 && ours != 0) burst(context, '🎉');
      attempt(context, () async {
        await e.vote(m, i);
        if (((await e.message(m.id))?.remind ?? 0) > 0 && context.mounted) await beOnTime(context);
      });
    }

    return Container(
      width: width, padding: const EdgeInsets.all(s16), //
      decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(r20), border: Border.all(color: t.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DayTile(m.planned, over: over),
          const SizedBox(width: s12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.text, style: x.titleMedium),
              const SizedBox(height: s4),
              Text('${whichDay(m.planned)} at ${clock(m.planned)}', style: x.bodySmall!.copyWith(color: t.ink)),
              if (m.place.isNotEmpty) Text(m.place, style: x.bodySmall),
              const SizedBox(height: s2),
              Text(over ? 'It is over' : left <= 0 ? 'Happening now' : 'In ${untilWords(left)}', style: x.labelSmall),
            ]),
          ),
        ]),
        const SizedBox(height: s16),
        Row(children: [
          for (final (i, (icon, label)) in const [(LucideIcons.check, 'Going'), (LucideIcons.circleQuestionMark, 'Maybe'), (LucideIcons.x, 'No')].indexed) ...[
            if (i > 0) const SizedBox(width: s8),
            Expanded(child: _Say(icon, label, on: ours == i, onTap: canAnswer && !over ? () => answer(i) : null)),
          ],
        ]),
        const SizedBox(height: s8),
        InkWell(
          borderRadius: BorderRadius.circular(r8),
          onTap: m.votes.isEmpty ? null : onWho,
          child: Container(
            constraints: BoxConstraints(minHeight: control(context)), padding: const EdgeInsets.symmetric(vertical: s8), //
            child: Row(children: [
              for (final u in coming.take(5)) Padding(padding: const EdgeInsets.only(right: s4), child: Avatar(u == e.uid ? e.name : names[u] ?? '', id: u, size: 24)),
              if (coming.isNotEmpty) const SizedBox(width: s4),
              Expanded(child: Text([coming.isEmpty ? 'Nobody yet' : '${coming.length} going', if (maybe > 0) '$maybe maybe'].join(', '), style: x.labelSmall)),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Say extends StatelessWidget {
  const _Say(this.icon, this.label, {required this.on, required this.onTap});
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, front = on ? t.onMain : (onTap == null ? t.quiet : t.ink);
    return Semantics(
      button: true, selected: on, enabled: onTap != null, label: label, excludeSemantics: true, onTap: onTap, //
      child: Spring(
        on: on, from: .9,
        child: Material(
          color: on ? t.main : t.fill, shape: const StadiumBorder(), clipBehavior: Clip.antiAlias, //
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: control(context)), alignment: Alignment.center, padding: const EdgeInsets.all(s8), //
              child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: i16, color: front), const SizedBox(width: s4), Text(label, style: x.labelMedium!.copyWith(color: front))])),
            ),
          ),
        ),
      ),
    );
  }
}

/// Makes a plan: what, when and where.
class NewPlan extends StatefulWidget {
  const NewPlan(this.chat, {super.key});
  final String chat;
  @override
  State<NewPlan> createState() => _NewPlanState();
}

class _NewPlanState extends State<NewPlan> {
  final _what = TextEditingController(), _where = TextEditingController();
  late DateTime _day;
  TimeOfDay _time = const TimeOfDay(hour: 19, minute: 0);
  bool _busy = false;

  DateTime get _at => DateTime(_day.year, _day.month, _day.day, _time.hour, _time.minute);
  bool get _late => !_at.isAfter(DateTime.now());

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _day = DateTime(n.year, n.month, n.day + (n.hour < 17 ? 0 : 1));
    _what.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _what.dispose();
    _where.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final n = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: DateTime(n.year, n.month, n.day), lastDate: DateTime(n.year + 5), initialDate: _day, helpText: 'Day', initialEntryMode: DatePickerEntryMode.calendarOnly);
    if (d != null && mounted) setState(() => _day = d);
  }

  Future<void> _pickTime() async {
    final at = await showTimePicker(context: context, initialTime: _time, helpText: 'Time');
    if (at != null && mounted) setState(() => _time = at);
  }

  Future<void> _send() async {
    // It may have passed while this page was open.
    if (_late) return setState(() {});
    setState(() => _busy = true);
    final ok = await attempt(context, () async {
      await App.i.engine.sendPlan(widget.chat, _what.text, _at, place: _where.text);
      if (mounted) await beOnTime(context);
    });
    if (!mounted) return;
    ok ? Navigator.pop(context, true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), ts = _at.millisecondsSinceEpoch;
    const more = Icon(LucideIcons.chevronRight, size: i16);
    return Panel(title: 'New plan', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s16, 0, s16, s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('What', style: x.labelLarge),
          const SizedBox(height: s8),
          TextField(controller: _what, autofocus: true, maxLength: 300, textInputAction: TextInputAction.next, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Dinner at ours', counterText: '')),
          const SizedBox(height: s16),
          Text('Where, if you like', style: x.labelLarge),
          const SizedBox(height: s8),
          TextField(controller: _where, maxLength: 100, textInputAction: TextInputAction.done, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'A place or an address', counterText: '')),
        ]),
      ),
      Group(title: 'When', children: [
        ListTile(leading: const Icon(LucideIcons.calendarDays, size: i20), title: Text(whichDay(ts)), trailing: more, onTap: _pickDay),
        ListTile(leading: const Icon(LucideIcons.clock, size: i20), title: Text(clock(ts)), trailing: more, onTap: _pickTime),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_late) Padding(padding: const EdgeInsets.only(bottom: s8), child: Text('That time has passed. Pick a later one.', style: x.bodySmall!.copyWith(color: t.danger))),
          FilledButton(onPressed: _busy || _late || _what.text.trim().isEmpty ? null : _send, child: Text(_busy ? 'Sending…' : 'Send plan')),
          const SizedBox(height: s8),
          Text('Whoever says “Going” is reminded an hour before, and so are you.', textAlign: TextAlign.center, style: x.bodySmall),
        ]),
      ),
    ]);
  }
}
