import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import 'widgets.dart';

/// Everything that works without internet.
class Nearby extends StatelessWidget {
  const Nearby({super.key});

  @override
  Widget build(BuildContext context) {
    final e = App.i.engine;
    return Panel(title: 'Nearby', children: [
      ValueListenableBuilder(
        valueListenable: App.i.meshState,
        builder: (c, m, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Group(
            note: m.on ? null : 'Phones with Tacitly find each other over Bluetooth and pass messages along, locked, until they arrive. It uses more battery.',
            children: [
              SwitchListTile(
                secondary: const Patch(LucideIcons.bluetooth, 234),
                title: const Text('Nearby mode'),
                subtitle: Text(m.problem ?? (!m.on ? 'Chat without internet' : m.near == 0 ? 'Looking for phones with Tacitly…' : 'Connected to ${m.near == 1 ? '1 phone' : '${m.near} phones'}')),
                value: m.on,
                onChanged: App.i.setMesh,
              ),
              if (m.on)
                Live(
                  query: () async => e.sharing,
                  builder: (c, on) => SwitchListTile(
                    secondary: const Patch(LucideIcons.wifi, 190),
                    title: const Text('Share internet for messages'),
                    subtitle: const Text('Phones without signal send and receive through ones that have it. The server can then tell which accounts were near each other'),
                    value: on,
                    onChanged: e.setSharing,
                  ),
                ),
            ],
          ),
        ]),
      ),
    ]);
  }
}
