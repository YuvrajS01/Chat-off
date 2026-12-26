
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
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
    final x = Theme.of(context).textTheme;
    final out = App.i.engine.phase == Phase.signedOut;
    const create = Text('Create an account');
    final link = kIsWeb;
    return _Frame(children: [
      const Align(alignment: Alignment.centerLeft, child: Mark(size: 56)),
      const SizedBox(height: 28),
      Text(out ? 'This device was signed out' : 'Talk quietly', style: x.displaySmall),
      const SizedBox(height: 12),
      Text(
        out
            ? 'Your account moved to another device, or this one was removed. Everything stored here has been erased.'
            : 'No phone number, no email. Your messages live on your devices and nowhere else.',
        style: x.bodyLarge!.copyWith(color: Tone.of(context).quiet),
      ),
      const SizedBox(height: 36),
      if (link) ...[
        FilledButton(onPressed: () => go(context, const LinkThis()), child: const Text('Link with your phone')),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: () => go(context, const Create()), child: create),
      ] else ...[
        FilledButton(onPressed: () => go(context, const Create()), child: create),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: () => go(context, const LinkThis()), child: const Text('Link to another device')),
      ],
      const SizedBox(height: 10),
      TextButton(onPressed: () => go(context, const Create(restore: true)), child: const Text('Restore from recovery phrase')),
    ]);
  }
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
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: Tone.of(context).line)),
      child: QrImageView(data: data, padding: EdgeInsets.zero, semanticsLabel: 'QR code'),
    ),
  );
}
