import 'dart:convert';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Chats put together under a name. Only this device knows about them.
typedef Folder = ({String name, Set<String> chats});

const _most = 8;

Future<List<Folder>> folders() async {
  try {
    return [for (final f in jsonDecode(await App.i.engine.db.get('folders') ?? '[]') as List) (name: f['n'] as String, chats: {...(f['c'] as List).cast<String>()})];
  } catch (_) {
    return const [];
  }
}

Future<void> _keep(List<Folder> all) async {
  await App.i.engine.db.set('folders', all.isEmpty ? null : jsonEncode([for (final f in all) {'n': f.name, 'c': [...f.chats]}]));
  App.i.engine.refresh();
}

/// Makes a folder, or changes the one called [name]. Gives back its new name,
/// empty when it was deleted.
class FolderPage extends StatefulWidget {
  const FolderPage({super.key, this.name});
  final String? name;
  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  late final _name = TextEditingController(text: widget.name ?? '');
  List<Folder> _all = const [];
  final _in = <String>{};
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    folders().then((all) {
      if (!mounted) return;
      setState(() {
        _all = all;
        _ready = true;
        _in.addAll(all.where((f) => f.name == widget.name).firstOrNull?.chats ?? const {});
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _done({bool delete = false}) async {
    final f = (name: _name.text.trim(), chats: _in), at = _all.indexWhere((o) => o.name == widget.name);
    await _keep([
      for (final (i, o) in _all.indexed)
        if (i != at) o else if (!delete) f,
      if (at < 0) f,
    ]);
    if (mounted) Navigator.pop(context, delete ? '' : f.name);
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context), name = _name.text.trim(), old = widget.name != null;
    final taken = const {'All', 'Unread', 'Groups'}.contains(name) || _all.any((f) => f.name == name && f.name != widget.name), full = !old && _all.length >= _most;
    return Panel(title: old ? 'Change folder' : 'New folder', children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(s16, 0, s16, s24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _name, autofocus: !old, maxLength: 20, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Family', counterText: '')),
          if (taken || full) Padding(padding: const EdgeInsets.only(top: s8), child: Text(full ? 'There is room for $_most folders.' : 'That name is taken.', style: x.bodySmall!.copyWith(color: t.danger))),
        ]),
      ),
      Live(
        query: () async => [for (final k in await App.i.engine.chats()) if (k.peer?.state != 'in') k],
        builder: (c, List<Chat> chats) => Group(title: 'Chats in it', note: 'Only this device knows about your folders.', children: [
          for (final k in chats)
            CheckboxListTile(
              value: _in.contains(k.id), secondary: Avatar(k.title, id: k.id, size: 36, group: k.isGroup), title: Text(k.title, maxLines: 1, overflow: TextOverflow.ellipsis), //
              onChanged: (v) => setState(() => v! ? _in.add(k.id) : _in.remove(k.id)),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: s16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(onPressed: !_ready || name.isEmpty || taken || full || _in.isEmpty ? null : _done, child: Text(old ? 'Save' : 'Make folder')),
          if (old) ...[
            const SizedBox(height: s8),
            TextButton.icon(onPressed: !_ready ? null : () => _done(delete: true), icon: Icon(LucideIcons.trash2, size: i16, color: t.danger), label: Text('Delete folder', style: TextStyle(color: t.danger))),
            Text('The chats stay where they are.', textAlign: TextAlign.center, style: x.bodySmall),
          ],
        ]),
      ),
    ]);
  }
}
