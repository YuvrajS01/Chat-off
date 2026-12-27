import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'about.dart';
import 'add.dart';
import 'details.dart';
import 'home.dart';
import 'play.dart';
import 'theme.dart';
import 'widgets.dart';

/// Everyone we have added, by name, with what they say about themselves.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key, required this.wide, this.selected});
  final bool wide;
  final String? selected;
  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  static String _letter(String s) {
    final c = s.isEmpty ? '#' : s.characters.first.toUpperCase();
    return c.toLowerCase() == c ? '#' : c;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = widget.wide;
    return Live(
      query: () async => [...await App.i.engine.peers('contact'), ...await App.i.engine.peers('out')]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())),
      builder: (c, all) {
        final q = _find.text.trim().toLowerCase();
        final some = [for (final p in all) if (q.isEmpty || p.label.toLowerCase().contains(q) || p.name.toLowerCase().contains(q) || p.about.toLowerCase().contains(q)) p];
        // Headings only help once the list is longer than a glance.
        final letters = q.isEmpty && all.length > 8;
        return Column(children: [
          TopBar('People', wide: wide, tools: [if (wide) Tool('Add someone', LucideIcons.userPlus, () => go(c, const AddPerson()), color: t.ink)]),
          if (all.length > 5)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: TextField(
                controller: _find, onChanged: (_) => setState(() {}), //
                decoration: InputDecoration(
                  hintText: 'Find someone', prefixIcon: Icon(LucideIcons.search, size: 16, color: t.quiet), prefixIconConstraints: const BoxConstraints(minWidth: 38), //
                  suffixIcon: q.isEmpty ? null : Tool('Clear', LucideIcons.x, () => setState(_find.clear), size: 32),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(8, 0, 8, wide ? 24 : 96),
              itemCount: some.length + 2,
              itemBuilder: (c, i) {
                if (i == 0) return q.isEmpty ? Padding(padding: const EdgeInsets.only(bottom: 4), child: MyCard(wide: wide)) : const SizedBox.shrink();
                if (i == some.length + 1) {
                  if (some.isNotEmpty) return const SizedBox.shrink();
                  return all.isEmpty ? const Padding(padding: EdgeInsets.only(top: 48), child: NobodyYet()) : Padding(padding: const EdgeInsets.all(28), child: Text('Nobody called “${_find.text.trim()}”.', textAlign: TextAlign.center, style: x.bodySmall));
                }
                final p = some[i - 1], head = letters && (i == 1 || _letter(some[i - 2].label) != _letter(p.label));
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (head) Padding(padding: const EdgeInsets.fromLTRB(12, 14, 12, 4), child: Semantics(header: true, child: Text(_letter(p.label), style: x.labelSmall!.copyWith(fontWeight: FontWeight.w600)))),
                  _person(c, p, t, x),
                ]);
              },
            ),
          ),
        ]);
      },
    );
  }

  Widget _person(BuildContext c, Peer p, Tone t, TextTheme x) {
    final wide = widget.wide, about = p.state == 'out' ? 'Has not accepted yet' : p.about;
    return Material(
      color: p.uid == widget.selected ? t.fill : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openChat(c, p.uid),
        onLongPress: () => go(c, Details(p.uid)),
        onSecondaryTap: () => go(c, Details(p.uid)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 10 : 12, wide ? 8 : 10, wide ? 2 : 4, wide ? 8 : 10),
          child: Row(children: [
            Avatar(p.label, id: p.uid, size: wide ? 36 : 44),
            SizedBox(width: wide ? 11 : 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.labelLarge! : x.titleMedium!).copyWith(height: 1.3, fontWeight: FontWeight.w500))),
                  if (p.verified) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(LucideIcons.shieldCheck, size: 13, color: t.quiet, semanticLabel: 'Safety code checked')),
                ]),
                if (about.isNotEmpty) Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: (wide ? x.bodySmall! : x.bodyMedium!).copyWith(color: t.quiet, height: 1.4)),
              ]),
            ),
            Tool('About ${p.label}', LucideIcons.info, () => go(c, Details(p.uid)), size: 44),
          ]),
        ),
      ),
    );
  }
}

/// Shown where contacts would be, before there are any.
class NobodyYet extends StatelessWidget {
  const NobodyYet({super.key});
  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(children: [
        const Pals(size: 84),
        const SizedBox(height: 20),
        Text('Nobody here yet', style: x.titleLarge),
        const SizedBox(height: 6),
        Text('Send someone your link, or scan their code if you are together.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
        const SizedBox(height: 18),
        FilledButton(onPressed: () => go(context, const AddPerson()), child: const Text('Add someone')),
      ]),
    );
  }
}
