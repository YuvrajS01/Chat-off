import 'dart:convert';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'theme.dart';
import 'widgets.dart';

/// Things we write often. Only this device knows about them.
const maxPhrases = 30;

final phrases = ValueNotifier<List<String>>(const []);

Future<void> loadPhrases() async {
  try {
    phrases.value = [...(jsonDecode(await App.i.engine.db.get('phrases') ?? '[]') as List).cast<String>()];
  } catch (_) {
    phrases.value = const [];
  }
}

Future<void> _keep(List<String> all) async {
  await App.i.engine.db.set('phrases', all.isEmpty ? null : jsonEncode(all));
  phrases.value = all;
}

/// Phrases to put in a message by typing a slash.
class PhrasesPage extends StatefulWidget {
  const PhrasesPage({super.key});
  @override
  State<PhrasesPage> createState() => _PhrasesPageState();
}

class _PhrasesPageState extends State<PhrasesPage> {
  final _new = TextEditingController();

  @override
  void initState() {
    super.initState();
    loadPhrases();
  }

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final s = _new.text.trim(), all = phrases.value;
    if (s.isEmpty) return;
    if (all.contains(s)) return toast(context, 'You have that one already');
    if (all.length >= maxPhrases) return toast(context, 'There is room for $maxPhrases phrases');
    _new.clear();
    await _keep([...all, s]);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return Panel(title: 'Quick phrases', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s16, 0, s16, s16),
        child: Row(children: [
          Expanded(child: TextField(controller: _new, autofocus: isWide(context), maxLength: 500, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences, textInputAction: TextInputAction.done, onSubmitted: (_) => _add(), decoration: const InputDecoration(hintText: 'I am on my way', counterText: ''))),
          const SizedBox(width: s8),
          ValueListenableBuilder(valueListenable: _new, builder: (_, v, _) => FilledButton(onPressed: v.text.trim().isEmpty ? null : _add, child: const Text('Add'))),
        ]),
      ),
      ValueListenableBuilder(
        valueListenable: phrases,
        builder: (c, all, _) => all.isEmpty
            ? Padding(
                padding: const EdgeInsets.fromLTRB(s32, s24, s32, s24),
                child: Column(children: [
                  const Patch(LucideIcons.messageSquareQuote, 140),
                  const SizedBox(height: s16),
                  Text('Things you write often', style: x.titleMedium),
                  const SizedBox(height: s4),
                  Text('Add an address, a greeting or a reply. Then type / in a chat and pick it.', textAlign: TextAlign.center, style: x.bodyMedium!.copyWith(color: t.quiet)),
                ]),
              )
            : Group(note: 'Type / at the start of a message to pick one. They stay on this device.', children: [
                for (final (i, s) in all.indexed)
                  ListTile(
                    title: Text(s, maxLines: 3, overflow: TextOverflow.ellipsis),
                    trailing: Tool('Remove “${s.length > 30 ? '${s.characters.take(30)}…' : s}”', LucideIcons.x, () => _keep([...all]..removeAt(i))),
                    onTap: () async {
                      final n = await askText(c, title: 'Change phrase', initial: s, action: 'Save', max: 500, lines: 4);
                      if (n != null && n.isNotEmpty) await _keep([for (final (j, o) in all.indexed) j == i ? n : o]);
                    },
                  ),
              ]),
      ),
    ]);
  }
}
