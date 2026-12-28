import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/models.dart';
import '../platform/platform.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// This device and home networks, the only places to go without encryption.
final _near = RegExp(r'^(localhost|::1|.+\.local|127\.[\d.]+|10\.[\d.]+|192\.168\.[\d.]+|172\.(1[6-9]|2\d|3[01])\.[\d.]+)$');

Uri? parseRelay(String s) {
  var t = s.trim();
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'https://$t';
  final u = Uri.tryParse(t);
  if (u == null || u.host.isEmpty || !(u.scheme == 'https' || u.scheme == 'http' && _near.hasMatch(u.host))) return null;
  return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
}

class _Frame extends StatelessWidget {
  const _Frame({required this.children, this.back = false});
  final List<Widget> children;
  final bool back;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: back ? glassBar([Glass(child: Tool('Back', LucideIcons.arrowLeft, () => Navigator.maybePop(context), size: reach, color: Tone.of(context).ink))]) : null,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(s24),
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
  const Welcome({super.key, this.invitedBy});

  /// Whose link brought the person here.
  final Invite? invitedBy;

  @override
  Widget build(BuildContext context) {
    final x = Theme.of(context).textTheme, t = Tone.of(context);
    final out = App.i.engine.phase == Phase.signedOut, wide = isWide(context);
    const create = Text('Create an account'), link = Text(kIsWeb ? 'Link with your phone' : 'Link to another device');
    final from = out ? null : invitedBy;
    // Someone with an invite is most likely new, and so is someone on a phone's browser.
    final linkFirst = kIsWeb && wide && from == null;
    void toCreate() => go(context, Create(invitedBy: from), full: true);
    void toLink() => go(context, const LinkThis(), full: true);

    final words = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(out ? 'This device was signed out' : (from == null ? 'Messages that stay with you' : '${from.name.isEmpty ? 'Someone' : from.name} invited you to chat'), style: wide ? x.displayMedium : x.displaySmall),
      const SizedBox(height: s16),
      Text(
        out
            ? 'Your account moved to another device, or this one was removed. Everything stored here has been erased.'
            : from == null
            ? 'Private chats and calls, kept on your own devices. No phone number, no email.'
            : 'Tacitly is a private chat app. Pick a name and start chatting. No phone number, no email.',
        style: x.bodyLarge!.copyWith(color: t.quiet),
      ),
      const SizedBox(height: s24),
      // Someone who has the app wants the invite there, not here.
      if (from != null && onAndroidWeb) ...[
        FilledButton.icon(onPressed: () => openInApp(from.link), icon: const Mark(size: 16, color: Colors.white), label: const Text('Open in the Tacitly app')),
        const SizedBox(height: s8),
        OutlinedButton.icon(onPressed: () => attempt(context, () => launchUrl(Uri.parse('https://github.com/YuvrajS01/tacitly/releases/latest'), mode: LaunchMode.externalApplication)), icon: const Icon(LucideIcons.download, size: i16), label: const Text('Get the app')),
        Padding(padding: const EdgeInsets.fromLTRB(0, s24, 0, s12), child: Text('Or use it here in your browser', textAlign: TextAlign.center, style: x.bodySmall)),
      ],
      FilledButton(onPressed: linkFirst ? toLink : toCreate, child: linkFirst ? link : create),
      const SizedBox(height: s8),
      OutlinedButton(onPressed: linkFirst ? toCreate : toLink, child: linkFirst ? create : link),
      const SizedBox(height: s4),
      TextButton(style: TextButton.styleFrom(foregroundColor: t.quiet), onPressed: () => go(context, const Create(restore: true), full: true), child: const Text('I have a recovery phrase')),
    ]);
    final brand = Row(mainAxisSize: MainAxisSize.min, children: [const Mark(size: 18), const SizedBox(width: s8), ExcludeSemantics(child: Text('Tacitly', style: x.titleMedium))]);

    return Scaffold(
      backgroundColor: wide ? t.paper : t.side,
      body: wide
          ? Row(children: [
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(s40, s32, s40, s40),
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
                  child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(s40), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: const _Demo()))),
                ),
              ),
            ])
          : SafeArea(
              child: LayoutBuilder(
                builder: (_, k) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: k.maxHeight),
                    child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Padding(padding: const EdgeInsets.only(top: s16), child: brand),
                      if (k.maxHeight > 640) const Padding(padding: EdgeInsets.symmetric(horizontal: s24, vertical: s24), child: _Demo(short: true)),
                      Padding(padding: const EdgeInsets.fromLTRB(s24, 0, s24, s8), child: words),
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
        decoration: BoxDecoration(color: t.paper, borderRadius: BorderRadius.circular(r24), border: Border.all(color: t.line), boxShadow: t.shadow),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(s16, s12, s16, s12),
            child: Row(children: [
              const Avatar('Asha', size: 32),
              const SizedBox(width: s8),
              Expanded(child: Text('Asha', style: x.titleMedium)),
              Icon(LucideIcons.phone, size: i16, color: t.quiet),
              const SizedBox(width: s16),
              Icon(LucideIcons.video, size: i20, color: t.quiet),
            ]),
          ),
          const Divider(),
          AnimatedBuilder(
            animation: _a,
            builder: (_, _) => Padding(
              padding: const EdgeInsets.fromLTRB(s16, s8, s16, s16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, (mine, text)) in shown.indexed) _line(x, t, mine, text, ((_a.value * 5.2 - i * 1.15) * 2.6).clamp(0, 1)),
                Align(
                  alignment: shown.last.$1 ? Alignment.centerRight : Alignment.centerLeft,
                  child: Opacity(
                    opacity: ((_a.value - .8) * 8).clamp(0, 1),
                    child: Padding(
                      padding: const EdgeInsets.only(top: s8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('21:04', style: x.labelSmall),
                        if (shown.last.$1) ...[const SizedBox(width: s4), Tick(_a.value > .95 ? 3 : 2)],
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
          margin: const EdgeInsets.only(top: s8),
          padding: const EdgeInsets.symmetric(horizontal: s12, vertical: s8),
          decoration: BoxDecoration(color: mine ? t.mine : t.fill, borderRadius: BorderRadius.circular(r20)),
          child: Text(text, style: x.bodyLarge!.copyWith(color: mine ? t.onMine : t.ink)),
        ),
      ),
    ),
  );
}

class Create extends StatefulWidget {
  const Create({super.key, this.restore = false, this.invitedBy});
  final bool restore;

  /// Their link says which server they use, so nobody has to type it.
  final Invite? invitedBy;
  @override
  State<Create> createState() => _CreateState();
}

class _CreateState extends State<Create> {
  late final _name = TextEditingController(), _relay = TextEditingController(text: _start), _code = TextEditingController(), _words = TextEditingController();
  late bool _advanced = _start.isEmpty;

  /// A page in a browser can only talk to the server it came from.
  late final String _start = kIsWeb || widget.restore ? defaultRelay : parseRelay(widget.invitedBy?.server ?? '')?.toString() ?? defaultRelay;

  final _codeFocus = FocusNode();

  /// Whether the server lets people in only with a code.
  bool _needsCode = false;
  bool _busy = false;
  Uint8List? _backup;
  String? _backupName, _error;

  @override
  void initState() {
    super.initState();
    final srv = parseRelay(_start);
    if (srv == null || widget.restore) return;
    App.i.engine.checkJoin(srv, '').then((v) => mounted && v == 'code' ? setState(() => _needsCode = true) : null);
  }

  @override
  void dispose() {
    for (final c in [_name, _relay, _code, _words]) {
      c.dispose();
    }
    _codeFocus.dispose();
    super.dispose();
  }

  /// Makes the account here now and tells the server about it later.
  bool _away = false;

  Future<void> _go({bool later = false}) async {
    if (_busy) return;
    final srv = parseRelay(_relay.text);
    if (srv == null) {
      return setState(() {
        _advanced = true;
        _error = 'Enter the address of your server, like chat.example.com.';
      });
    }
    final entropy = widget.restore ? App.i.engine.phrase.decode(_words.text) : null;
    if (widget.restore && entropy == null) return setState(() => _error = 'Those twelve words are not a valid phrase. Check the spelling and order.');
    if (_name.text.trim().isEmpty && _backup == null) return setState(() => _error = 'Enter a name so people recognise you.');
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!widget.restore && !later) {
      final code = _code.text.trim(), no = await App.i.engine.checkJoin(srv, code);
      if (!mounted) return;
      if (no == 'code') {
        // Ready to type over, once the field is on screen.
        _code.selection = TextSelection(baseOffset: 0, extentOffset: _code.text.length);
        WidgetsBinding.instance.addPostFrameCallback((_) => _codeFocus.requestFocus());
      }
      if (no != null) {
        return setState(() {
          _busy = false;
          _needsCode |= no == 'code';
          _away = no == 'offline' && App.i.meshSupported;
          _error = switch (no) {
            'code' => code.isEmpty ? 'Enter the join code you were given.' : 'That join code is not right. Check it with the person who gave it to you.',
            'rate' => 'Too many wrong codes. Wait an hour, then try again.',
            _ => 'Could not reach the server. Check your internet connection and try again.',
          };
        });
      }
    }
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
    Widget label(String s) => Padding(padding: const EdgeInsets.only(top: s24, bottom: s8), child: Text(s, style: x.labelMedium));
    return _Frame(back: true, children: [
      Text(widget.restore ? 'Welcome back' : 'What should people call you?', style: x.headlineSmall),
      if (widget.restore) ...[
        const SizedBox(height: s8),
        Text('Enter the twelve words you wrote down. Your other devices will be signed out.', style: x.bodyMedium!.copyWith(color: t.quiet)),
        label('Recovery phrase'),
        TextField(controller: _words, minLines: 2, maxLines: 4, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(hintText: 'Twelve words')),
        const SizedBox(height: s8),
        OutlinedButton(
          onPressed: () async {
            final f = await FilePicker.pickFile();
            if (f == null) return;
            final d = await f.readAsBytes();
            unawaited(forgetPicked());
            setState(() {
              _backup = d;
              _backupName = f.name;
            });
          },
          child: Text(_backupName ?? 'Add a backup file (optional)', overflow: TextOverflow.ellipsis),
        ),
      ],
      label('Your name'),
      TextField(controller: _name, autofocus: !widget.restore, maxLength: 40, textCapitalization: TextCapitalization.words, decoration: InputDecoration(counterText: '', hintText: _backup == null ? null : 'Leave empty to keep your old name'), onSubmitted: (_) => _go()),
      if (!widget.restore && (_needsCode || _advanced)) ...[
        label(_needsCode ? 'Join code' : 'Join code, if you were given one'),
        TextField(controller: _code, focusNode: _codeFocus, autocorrect: false, enableSuggestions: false, onSubmitted: (_) => _go()),
        const SizedBox(height: s8),
        Text('The person who invited you has it. It keeps strangers out.', style: x.bodySmall),
      ],
      if (_advanced) ...[
        label('Server address'),
        TextField(controller: _relay, autocorrect: false, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'chat.example.com')),
        const SizedBox(height: s8),
        Text('The computer that passes messages between people. Everyone you chat with must use the same one.', style: x.bodySmall),
      ],
      if (!_advanced && _start != defaultRelay)
        Padding(padding: const EdgeInsets.only(top: s16), child: Text('You will join the server at ${parseRelay(_start)!.host}, like ${widget.invitedBy!.name.isEmpty ? 'the person who invited you' : widget.invitedBy!.name}.', style: x.bodySmall)),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: s16), child: Text(_error!, style: x.bodyMedium!.copyWith(color: t.danger))),
      const SizedBox(height: s24),
      FilledButton(onPressed: _busy ? null : _go, child: Text(_busy ? 'Setting up…' : (widget.restore ? 'Restore' : 'Create account'))),
      if (_away) ...[
        const SizedBox(height: s8),
        OutlinedButton(onPressed: _busy ? null : () => _go(later: true), child: const Text('Start without internet')),
        const SizedBox(height: s8),
        Text('You can chat with people nearby right away. The rest starts once you are online, where you may need a join code.', textAlign: TextAlign.center, style: x.bodySmall!.copyWith(color: t.quiet)),
      ],
      if (!_advanced) TextButton(onPressed: () => setState(() => _advanced = true), style: TextButton.styleFrom(foregroundColor: t.quiet), child: const Text('Use a different server')),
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
    if (srv == null) return toast(context, 'Enter the address of your server, like chat.example.com.');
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
      Text(kIsWeb ? 'Link this browser' : 'Link this device', style: x.headlineSmall),
      const SizedBox(height: s8),
      Text('This uses the account you already have. On your phone:', style: x.bodyMedium!.copyWith(color: t.quiet)),
      const SizedBox(height: s16),
      for (final (i, s) in const ['Open Tacitly, then Settings', 'Tap Linked devices, then Link a device', 'Point the camera at this code'].indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: s8),
          child: Row(children: [SizedBox(width: 22, child: Text('${i + 1}', style: x.labelLarge!.copyWith(color: t.quiet))), Expanded(child: Text(s, style: x.bodyMedium))]),
        ),
      const SizedBox(height: s24),
      if (_code == null) ...[
        TextField(controller: _relay, autocorrect: false, decoration: const InputDecoration(hintText: 'Server address')),
        const SizedBox(height: s12),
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
      padding: const EdgeInsets.all(s16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(r20), border: Border.all(color: Tone.of(context).line)),
      child: QrImageView(
        data: data, padding: EdgeInsets.zero, semanticsLabel: 'QR code', //
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
      ),
    ),
  );
}
