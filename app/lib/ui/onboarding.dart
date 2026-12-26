
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app.dart';
import '../core/models.dart';
import '../platform/platform.dart';
import 'theme.dart';
import 'widgets.dart';

Uri? parseRelay(String s) {
  var t = s.trim();
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'https://$t';
  final u = Uri.tryParse(t);
  if (u == null || u.host.isEmpty || !(u.scheme == 'https' || u.scheme == 'http')) return null;
  return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
}

class _Frame extends StatelessWidget {
  const _Frame({required this.children, this.back = false});
  final List<Widget> children;
  final bool back;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: back ? AppBar() : null,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    ),
  );
}

class Welcome extends StatelessWidget {
  const Welcome({super.key});

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    final out = App.i.engine.phase == Phase.signedOut, wide = isWide(context);
    const create = Text('Create an account'), link = Text(kIsWeb ? 'Link with your phone' : 'Link to another device');
    void toCreate() => go(context, const Create());
    void toLink() => go(context, const LinkThis());

    final words = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(out ? 'This device was signed out' : 'Messages that stay with you', style: x.displaySmall!.copyWith(fontSize: wide ? 46 : 34)),
      const SizedBox(height: 14),
      Text(
        out
            ? 'Your account moved to another device, or this one was removed. Everything stored here has been erased.'
            : 'Encrypted chats and calls, kept on your own devices. No phone number, no email.',
        style: x.bodyLarge!.copyWith(color: t.quiet, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 26),
      FilledButton(onPressed: kIsWeb ? toLink : toCreate, child: kIsWeb ? link : create),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: kIsWeb ? toCreate : toLink, child: kIsWeb ? create : link),
      const SizedBox(height: 4),
      TextButton(style: TextButton.styleFrom(foregroundColor: t.quiet), onPressed: () => go(context, const Create(restore: true)), child: const Text('Restore from recovery phrase')),
    ]);
    final brand = Row(mainAxisSize: MainAxisSize.min, children: [const Mark(size: 18), const SizedBox(width: 10), ExcludeSemantics(child: Text('Tacitly', style: x.titleMedium))]);

    return Scaffold(
      backgroundColor: wide ? t.paper : t.side,
      body: wide
          ? Row(children: [
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(40, 32, 40, 40),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    brand,
                    Expanded(child: Center(child: SingleChildScrollView(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: words)))),
                  ]),
                ),
              ),
              Expanded(
                flex: 6,
                child: Container(
                  height: double.infinity,
                  decoration: BoxDecoration(color: t.side, border: Border(left: BorderSide(color: t.line))),
                  child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(40), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: const _Demo()))),
                ),
              ),
            ])
          : SafeArea(
              child: LayoutBuilder(
                builder: (_, k) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: k.maxHeight),
                    child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Padding(padding: const EdgeInsets.only(top: 18), child: brand),
                      if (k.maxHeight > 640) const Padding(padding: EdgeInsets.symmetric(horizontal: 24, vertical: 20), child: _Demo(short: true)),
                      Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: words),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }
}

/// A short conversation that plays once, made of the app's own parts.
class _Demo extends StatefulWidget {
  const _Demo({this.short = false});
  final bool short;
  @override
  State<_Demo> createState() => _DemoState();
}

class _DemoState extends State<_Demo> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _a.value = 1;
    } else if (_a.value == 0) {
      _a.forward();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    const lines = [(false, 'Are we still on for the lake?'), (true, 'Yes, leaving at nine'), (false, 'I will bring chai'), (true, 'Then I will bring everything else')];
    final shown = widget.short ? lines.take(3).toList() : lines;
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(16), border: Border.all(color: t.line), boxShadow: t.shadow),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 16, 11),
            child: Row(children: [
              const Avatar('Asha', size: 30),
              const SizedBox(width: 10),
              Expanded(child: Text('Asha', style: x.titleMedium)),
              Icon(LucideIcons.phone, size: 17, color: t.quiet),
              const SizedBox(width: 18),
              Icon(LucideIcons.video, size: 18, color: t.quiet),
            ]),
          ),
          const Divider(),
          AnimatedBuilder(
            animation: _a,
            builder: (_, _) => Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, (mine, text)) in shown.indexed) _line(x, t, mine, text, ((_a.value * 5.2 - i * 1.15) * 2.6).clamp(0, 1)),
                Align(
                  alignment: shown.last.$1 ? Alignment.centerRight : Alignment.centerLeft,
                  child: Opacity(
                    opacity: ((_a.value - .8) * 8).clamp(0, 1),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('21:04', style: x.labelSmall),
                        if (shown.last.$1) ...[const SizedBox(width: 4), Tick(_a.value > .95 ? 3 : 2)],
                      ]),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _line(TextTheme x, Tone t, bool mine, String text, double v) => Opacity(
    opacity: v,
    child: Transform.translate(
      offset: Offset(0, 6 * (1 - Curves.easeOutCubic.transform(v))),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(color: mine ? t.ink : t.fill, borderRadius: BorderRadius.circular(16)),
          child: Text(text, style: x.bodyLarge!.copyWith(color: mine ? t.paper : t.ink, height: 1.4)),
        ),
      ),
    ),
  );
}

class Create extends StatefulWidget {
  const Create({super.key, this.restore = false});
  final bool restore;
  @override
  State<Create> createState() => _CreateState();
}

class _CreateState extends State<Create> {
  final _name = TextEditingController(), _relay = TextEditingController(text: defaultRelay), _code = TextEditingController(), _words = TextEditingController();
  late bool _advanced = defaultRelay.isEmpty;
  bool _busy = false;
  Uint8List? _backup;
  String? _backupName, _error;

  Future<void> _go() async {
    final srv = parseRelay(_relay.text);
    if (srv == null) {
      return setState(() {
        _advanced = true;
        _error = 'Enter the address of your relay, like chat.example.com.';
      });
    }
    final entropy = widget.restore ? App.i.engine.phrase.decode(_words.text) : null;
    if (widget.restore && entropy == null) return setState(() => _error = 'Those twelve words are not a valid phrase. Check the spelling and order.');
    if (_name.text.trim().isEmpty && _backup == null) return setState(() => _error = 'Enter a name so people recognise you.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await App.i.engine.createAccount(displayName: _name.text.trim(), srv: srv, entropy: entropy, joinCode: _code.text.trim(), backup: _backup);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _backup == null ? 'Could not set up the account. Try again.' : 'That backup does not belong to this phrase.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    Widget label(String s) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 6), child: Text(s, style: x.labelMedium));
    return _Frame(back: true, children: [
      Text(widget.restore ? 'Welcome back' : 'What should people call you?', style: x.headlineSmall),
      if (widget.restore) ...[
        const SizedBox(height: 8),
        Text('Restoring signs out your other devices.', style: x.bodyMedium!.copyWith(color: t.quiet)),
        label('Recovery phrase'),
        TextField(controller: _words, minLines: 2, maxLines: 4, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(hintText: 'Twelve words')),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () async {
            final f = await FilePicker.pickFile();
            if (f == null) return;
            final d = await f.readAsBytes();
            setState(() {
              _backup = d;
              _backupName = f.name;
            });
          },
          child: Text(_backupName ?? 'Add a backup file (optional)', overflow: TextOverflow.ellipsis),
        ),
      ],
      label('Name'),
      TextField(controller: _name, autofocus: !widget.restore, maxLength: 40, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(counterText: ''), onSubmitted: (_) => _go()),
      if (_advanced) ...[
        label('Relay address'),
        TextField(controller: _relay, autocorrect: false, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'chat.example.com')),
        label('Join code, if the relay needs one'),
        TextField(controller: _code, autocorrect: false),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_error!, style: x.bodyMedium!.copyWith(color: t.danger))),
      const SizedBox(height: 24),
      FilledButton(onPressed: _busy ? null : _go, child: Text(_busy ? 'Setting up…' : (widget.restore ? 'Restore' : 'Create account'))),
      if (!_advanced) TextButton(onPressed: () => setState(() => _advanced = true), child: const Text('Relay settings')),
    ]);
  }
}

class LinkThis extends StatefulWidget {
  const LinkThis({super.key});
  @override
  State<LinkThis> createState() => _LinkThisState();
}

class _LinkThisState extends State<LinkThis> {
  final _relay = TextEditingController(text: defaultRelay);
  String? _code;

  @override
  void initState() {
    super.initState();
    if (defaultRelay.isNotEmpty) _start();
  }

  Future<void> _start() async {
    final srv = parseRelay(_relay.text);
    if (srv == null) return toast(context, 'Enter the address of your relay, like chat.example.com.');
    final c = await App.i.engine.startLinking(srv);
    if (mounted) setState(() => _code = c);
  }

  @override
  void dispose() {
    App.i.engine.cancelLinking();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    return _Frame(back: true, children: [
      Text('Link this device', style: x.headlineSmall),
      const SizedBox(height: 8),
      Text('On your main phone, open Settings, then Linked devices, and scan this code.', style: x.bodyMedium!.copyWith(color: t.quiet)),
      const SizedBox(height: 24),
      if (_code == null) ...[
        TextField(controller: _relay, autocorrect: false, decoration: const InputDecoration(hintText: 'Relay address')),
        const SizedBox(height: 12),
        FilledButton(onPressed: _start, child: const Text('Show code')),
      ] else
        QrCard(_code!),
    ]);
  }
}

/// Always dark on white: many scanners fail on inverted codes.
class QrCard extends StatelessWidget {
  const QrCard(this.data, {super.key});
  final String data;
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      constraints: const BoxConstraints(maxWidth: 264),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Tone.of(context).line)),
      child: QrImageView(
        data: data, padding: EdgeInsets.zero, semanticsLabel: 'QR code', //
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
      ),
    ),
  );
}
