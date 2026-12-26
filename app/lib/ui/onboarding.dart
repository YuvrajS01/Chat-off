
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// Two people's bubbles slide together once, and the part they share lights up.
class Welcome extends StatefulWidget {
  const Welcome({super.key});
  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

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
    final x = Theme.of(context).textTheme;
    final out = App.i.engine.phase == Phase.signedOut;
    final size = MediaQuery.sizeOf(context), side = size.width >= 840;
    const create = Text('Create an account'), link = Text(kIsWeb ? 'Link with your phone' : 'Link to another device');
    final main = FilledButton.styleFrom(backgroundColor: Tone.mint, foregroundColor: Tone.night.onBrand);
    final other = OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0x66FFFFFF), width: 1.5));
    void toCreate() => go(context, const Create());
    void toLink() => go(context, const LinkThis());

    final art = AnimatedBuilder(
      animation: _a,
      builder: (_, _) => Mark(
        size: side ? (size.width * .38).clamp(280, 520) : (size.height * .36).clamp(150, size.width * .78),
        apart: 1 - Curves.easeOutBack.transform(_a.value), first: Tone.mint, shared: Colors.white, //
      ),
    );
    final words = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(out ? 'This device was signed out' : 'Just between you', style: x.displayMedium!.copyWith(color: Colors.white)),
        const SizedBox(height: 14),
        Text(
          out
              ? 'Your account moved to another device, or this one was removed. Everything stored here has been erased.'
              : 'Chat and call without a phone number or email. Your messages stay on your devices.',
          style: x.bodyLarge!.copyWith(color: const Color(0xFFD3E9E0), fontSize: 17),
        ),
        const SizedBox(height: 30),
        FilledButton(style: main, onPressed: kIsWeb ? toLink : toCreate, child: kIsWeb ? link : create),
        const SizedBox(height: 10),
        OutlinedButton(style: other, onPressed: kIsWeb ? toCreate : toLink, child: kIsWeb ? create : link),
        const SizedBox(height: 6),
        TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: () => go(context, const Create(restore: true)), child: const Text('Restore from recovery phrase')),
      ]),
    );
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Tone.evergreen),
      child: Scaffold(
        backgroundColor: Tone.evergreen,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (_, k) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: k.maxHeight, minWidth: k.maxWidth),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(28, side ? 28 : 44, 28, side ? 28 : 16),
                  child: side
                      ? Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [words, art])
                      : Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [art, const SizedBox(height: 32), words]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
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
      Text(widget.restore ? 'Welcome back' : 'What should people call you?', style: x.displaySmall),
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
      Text('Link this device', style: x.displaySmall),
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
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(44).copyWith(bottomRight: const Radius.circular(8)), border: Border.all(color: Tone.of(context).line, width: 1.5)),
      child: QrImageView(
        data: data, padding: EdgeInsets.zero, semanticsLabel: 'QR code', //
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.circle, color: Tone.evergreen),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Tone.evergreen),
      ),
    ),
  );
}
