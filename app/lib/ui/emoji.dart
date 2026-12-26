import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'theme.dart';
import 'widgets.dart';

/// A choice of the emoji people really use, small enough to look through.
const _sets = <(IconData, String, String)>[
  (LucideIcons.smile, 'Faces', '😀 😃 😄 😁 😆 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😋 😛 😜 🤪 🤨 🧐 🤓 😎 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🤭 🤫 😶 😐 😑 😬 🙄 😯 😮 😲 🥱 😴 🤤 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 😈 💀 👻 🤖 🎃 😺'),
  (LucideIcons.hand, 'People', '👋 ✋ 👌 🤌 🤏 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 👏 🙌 🫶 👐 🤝 🙏 ✍️ 💅 💪 👀 🧠 👶 🧒 👩 👨 🧓 🙅 🙆 💁 🙋 🤦 🤷 🏃 💃 🕺 👯 👪'),
  (LucideIcons.heart, 'Hearts', '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💯 ✨ 🔥 💥 💫 ⭐ 🌟 💦 💤 ✅ ❌ ❓ ❗ ⚠️ 🚫 ➕ 🔔 🎵'),
  (LucideIcons.leaf, 'Nature', '🐶 🐱 🐭 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🦆 🦉 🐝 🦋 🐢 🐍 🐙 🐟 🐬 🐳 🐘 🌵 🌲 🌴 🌱 🍀 🍁 🌸 🌹 🌻 🌙 ☀️ ⛅ 🌧️ ⛈️ ❄️ 🌈 🌊'),
  (LucideIcons.coffee, 'Food', '🍎 🍊 🍋 🍌 🍉 🍇 🍓 🥭 🍍 🥥 🥑 🍅 🌶️ 🌽 🥕 🍞 🧀 🥚 🍳 🥞 🍗 🍔 🍟 🍕 🌮 🌯 🥗 🍝 🍜 🍛 🍣 🍚 🍦 🍩 🍪 🎂 🍰 🍫 🍿 ☕ 🍵 🥤 🍺 🍻 🥂 🍷 🍽️'),
  (LucideIcons.plane, 'Things to do', '⚽ 🏀 🏏 🏸 🎾 🏓 🎱 🏆 🥇 🎮 🎲 🧩 🎨 🎬 🎤 🎧 🎸 🎹 🎉 🎊 🎁 🎈 📷 💻 📱 💡 📚 ✏️ 📌 📅 💰 💼 🔑 🔒 🛒 🏠 🏖️ 🏕️ ⛰️ 🚗 🚕 🚌 🚲 🏍️ 🚆 ✈️ 🚀 ⛵ 🗺️ ⏰ 🎟️'),
];

/// Recently used ones come first.
Future<String?> pickEmoji(BuildContext c, {double lift = 0}) async {
  final e = App.i.engine, recent = [...(await e.db.get('emoji') ?? '').split(' ').where((s) => s.isNotEmpty)];
  if (!c.mounted) return null;
  final pick = await popover<String>(c, (_) => _Picker(recent), width: 344, padding: EdgeInsets.zero, lift: lift);
  if (pick != null) await e.db.set('emoji', [pick, ...recent.where((r) => r != pick)].take(16).join(' '));
  return pick;
}

class _Picker extends StatefulWidget {
  const _Picker(this.recent);
  final List<String> recent;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  int _at = 0;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme, wide = isWide(context);
    Widget grid(Iterable<String> all) => GridView.extent(
      maxCrossAxisExtent: wide ? 42 : 50, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), //
      children: [
        for (final s in all)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.pop(context, s),
            child: Center(child: Text(s, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: wide ? 22 : 27, height: 1.2))),
          ),
      ],
    );
    Widget head(String s) => Padding(padding: const EdgeInsets.fromLTRB(6, 10, 6, 6), child: Text(s, style: x.labelSmall!.copyWith(fontWeight: FontWeight.w500)));
    return SizedBox(
      height: wide ? 348 : 392,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(key: ValueKey(_at), padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
            if (_at == 0 && widget.recent.isNotEmpty) ...[head('Recent'), grid(widget.recent)],
            head(_sets[_at].$2),
            grid(_sets[_at].$3.split(' ')),
          ]),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (final (i, s) in _sets.indexed)
              IconButton(
                tooltip: s.$2, isSelected: i == _at, onPressed: () => setState(() => _at = i), //
                icon: Icon(s.$1, size: 18, color: i == _at ? t.ink : t.quiet),
                style: IconButton.styleFrom(fixedSize: const Size.square(40), backgroundColor: i == _at ? t.fill : null, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
              ),
          ]),
        ),
      ]),
    );
  }
}
