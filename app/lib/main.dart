import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'app.dart';
import 'core/calls.dart';
import 'core/models.dart';
import 'platform/platform.dart';
import 'ui/add.dart';
import 'ui/aside.dart';
import 'ui/call.dart';
import 'ui/dock.dart';
import 'ui/glass.dart';
import 'ui/home.dart';
import 'ui/lock.dart';
import 'ui/onboarding.dart';
import 'ui/reveal.dart';
import 'ui/stage.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Started by a push while closed: no screen, just fetch and notify.
  if (args.contains('--unifiedpush-bg')) return App.background();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Geist'], await rootBundle.loadString('assets/fonts/OFL-Geist.txt'));
  });
  // Right-click opens our own message menu instead of the browser's.
  if (kIsWeb) {
    await BrowserContextMenu.disableContextMenu();
    MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl('${const String.fromEnvironment('WEB_BASE')}zxing/reader.js');
  }
  try {
    await App.start();
  } catch (e, st) {
    debugPrint('$e\n$st');
    runApp(_Failed('$e'));
    return;
  }
  runApp(const TacitlyApp());
}

final navigator = GlobalKey<NavigatorState>();

class TacitlyApp extends StatefulWidget {
  const TacitlyApp({super.key});
  @override
  State<TacitlyApp> createState() => _TacitlyAppState();
}

class _TacitlyAppState extends State<TacitlyApp> {
  Phase _phase = App.i.engine.phase;
  Invite? _pending;
  late final StreamSubscription _sub;
  bool _inCall = false;

  @override
  void initState() {
    super.initState();
    _sub = App.i.engine.changes.listen((_) {
      final p = App.i.engine.phase;
      if (p == _phase) return;
      // Starting or cancelling a link happens on a page above Welcome, so stay there.
      const linking = {Phase.fresh, Phase.linking, Phase.signedOut};
      if (!linking.contains(p) || !linking.contains(_phase)) navigator.currentState?.popUntil((r) => r.isFirst);
      setState(() => _phase = p);
      _useInvite();
    });
    App.i.calls.addListener(_call);
    App.i.callAside.addListener(_call);
    if (kIsWeb) {
      _link(Uri.base);
    } else {
      AppLinks().uriLinkStream.listen(_link);
    }
  }

  void _link(Uri u) {
    if (!u.hasFragment) return;
    final i = Invite.parse('$u');
    if (i == null) return;
    // The welcome screen says who sent the invite.
    mounted ? setState(() => _pending = i) : _pending = i;
    WidgetsBinding.instance.addPostFrameCallback((_) => _useInvite());
  }

  void _useInvite() {
    final i = _pending;
    if (i == null || App.i.engine.phase != Phase.ready) return;
    _pending = null;
    App.i.whenFree(() {
      final c = navigator.currentContext;
      if (c != null) offerContact(c, i);
    });
  }

  void _call() {
    final busy = App.i.calls.phase != CallPhase.idle;
    if (busy && !_inCall && !App.i.callAside.value) {
      _inCall = true;
      navigator.currentState?.push(PageRouteBuilder(pageBuilder: (_, _, _) => const CallScreen())).then((_) => _inCall = false);
    }
    final e = App.i.calls.error;
    final c = navigator.currentContext;
    if (e != null && c != null && (!busy || App.i.calls.startedAt != null)) {
      App.i.calls.error = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => toast(c, e));
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    App.i.calls.removeListener(_call);
    App.i.callAside.removeListener(_call);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([App.i.themeMode, App.i.accent, App.i.textSize, App.i.contrast, App.i.still, if (kIsWeb) App.i.unread]),
    builder: (_, _) => MaterialApp(
    themeMode: App.i.themeMode.value, title: kIsWeb && App.i.unread.value > 0 ? '(${App.i.unread.value}) Tacitly' : 'Tacitly', navigatorKey: navigator, debugShowCheckedModeBanner: false, //
    theme: buildTheme(Brightness.light, App.i.accent.value, strong: App.i.contrast.value, dense: isDense(context)), darkTheme: buildTheme(Brightness.dark, App.i.accent.value, strong: App.i.contrast.value, dense: isDense(context)), //
    highContrastTheme: buildTheme(Brightness.light, App.i.accent.value, strong: true, dense: isDense(context)), highContrastDarkTheme: buildTheme(Brightness.dark, App.i.accent.value, strong: true, dense: isDense(context)),
    // See [Reveal], which does it instead.
    themeAnimationDuration: Duration.zero,
    // Menus open where the pointer last was.
    builder: (c, child) {
      use24 = prefers24 ?? MediaQuery.alwaysUse24HourFormatOf(c);
      final system = MediaQuery.textScalerOf(c).scale(14) / 14;
      // Pages without a bar at the top have no say in how the clock up there looks.
      return AnnotatedRegion(value: Theme.of(c).appBarTheme.systemOverlayStyle!, child: Listener(onPointerDown: (e) => lastPointer = e.position, behavior: HitTestBehavior.translucent, child: MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: App.i.textSize.value == 1 ? null : TextScaler.linear(system * App.i.textSize.value), disableAnimations: App.i.still.value ? true : null),
        child: GlassEase(child: PipGate(child: WaitingGate(child: Reveal(child: LockGate(child: CallAside(child: child!)))))),
      )));
    },
    home: switch (_phase) {
      Phase.loading => const Scaffold(),
      Phase.ready => const Home(),
      Phase.fresh || Phase.linking || Phase.signedOut => Welcome(invitedBy: _pending),
    },
  ));
}

class _Failed extends StatelessWidget {
  const _Failed(this.why);
  final String why;
  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: buildTheme(Brightness.light, Accent.neutral),
    darkTheme: buildTheme(Brightness.dark, Accent.neutral),
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(s32),
          child: Text('Tacitly could not open its storage.\n\n$why', textAlign: TextAlign.center),
        ),
      ),
    ),
  );
}
