import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/timezone.dart' show TZDateTime, UTC;
import 'package:unifiedpush_android/unifiedpush_android.dart';
import 'package:unifiedpush_platform_interface/data/push_endpoint.dart';

import 'core/calls.dart';
import 'core/crypto.dart';
import 'core/engine.dart';
import 'core/mesh.dart';
import 'core/models.dart';
import 'core/tones.dart';
import 'platform/platform.dart';
import 'ui/appearance.dart' show Backdrop;
import 'ui/phrases.dart' show phrases;
import 'ui/theme.dart' show Accent;

/// Runs apart from everything else when Decline is tapped on a notification.
@pragma('vm:entry-point')
Future<void> _declined(NotificationResponse r) async {
  if (r.actionId != 'decline') return;
  WidgetsFlutterBinding.ensureInitialized();
  // Whichever copy of us is running says no. If none is, we do it here.
  if (await Handover.decline()) return;
  await App.declineAlone();
}

/// Whether our own pages are kept out of a shared screen just now.
bool screenCovered = false;

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// How one chat looks, where that differs from the others.
typedef ChatLook = ({Accent? accent, Backdrop? backdrop});

/// Ties the engine to the device: notifications, push, nearby mode, lifecycle.
class App with WidgetsBindingObserver {
  App._(this.engine) : calls = Calls(engine);

  /// Only what the pages read, without anything from the device.
  @visibleForTesting
  static App around(Engine e) => i = App._(e);

  static late App i;

  final Engine engine;
  final Calls calls;
  final meshState = ValueNotifier<({bool on, int near, String? problem})>((on: false, near: 0, problem: null));
  MeshRouter? _mesh;

  final themeMode = ValueNotifier(ThemeMode.system);
  Future<void> setThemeMode(ThemeMode m) async {
    themeMode.value = m;
    await engine.db.set('theme', m == ThemeMode.system ? null : m.name);
  }

  final accent = ValueNotifier(Accent.blue);
  Future<void> setAccent(Accent a) async {
    accent.value = a;
    await engine.db.set('accent', a.name);
  }

  /// How much larger or smaller than usual all text is.
  static const textSizes = [.92, 1.0, 1.1, 1.2, 1.3, 1.5, 1.75, 2.0];
  final textSize = ValueNotifier(1.0);
  Future<void> setTextSize(double v) async {
    textSize.value = v;
    await engine.db.set('text_size', v == 1 ? null : '$v');
  }

  /// Stronger text and lines, on top of what the device asks for.
  final contrast = ValueNotifier(false);
  Future<void> setContrast(bool on) async {
    contrast.value = on;
    await engine.db.set('contrast', on ? '1' : null);
  }

  /// Whether bars are clear, with what is behind them showing through.
  final glass = ValueNotifier(true);
  Future<void> setGlass(bool on) async {
    glass.value = on;
    await engine.db.set('solid', on ? null : '1');
  }

  /// Leaves out animations, on top of what the device asks for.
  final still = ValueNotifier(false);
  Future<void> setStill(bool on) async {
    still.value = on;
    await engine.db.set('still', on ? '1' : null);
  }

  /// Whether people without a photo get a drawn face instead of their letters.
  final faces = ValueNotifier(true);
  Future<void> setFaces(bool on) async {
    faces.value = on;
    await engine.db.set('letters', on ? null : '1');
  }

  final backdrop = ValueNotifier(Backdrop.doodles);
  Future<void> setBackdrop(Backdrop b) async {
    if (b != Backdrop.photo) await setBehind('', null);
    backdrop.value = b;
    await engine.db.set('backdrop', b.name);
  }

  /// Colours and backgrounds chosen for single chats. Only on this device.
  final looks = ValueNotifier<Map<String, ChatLook>>(const {});
  Future<void> setLook(String chat, ChatLook v) async {
    final plain = v.accent == null && v.backdrop == null;
    looks.value = {...looks.value, chat: v}..removeWhere((k, _) => plain && k == chat);
    if (v.backdrop != Backdrop.photo) await setBehind(chat, null);
    await engine.db.set('look:$chat', plain ? null : '${v.accent?.name ?? ''},${v.backdrop?.name ?? ''}');
  }

  /// Photos of our own behind messages, by chat, with all others under ''. Read
  /// when they are first needed.
  final _behind = <String, Future<Uint8List?>>{};

  /// Goes up whenever one of them changes.
  final behindSet = ValueNotifier(0);
  Future<Uint8List?> behind(String chat) => _behind[chat] ??= () async {
    final s = await engine.db.get('bg:$chat');
    return s == null ? null : base64Decode(s);
  }();
  Future<void> setBehind(String chat, Uint8List? d) async {
    await engine.db.set('bg:$chat', d == null ? null : base64Encode(d));
    _behind[chat] = Future.value(d);
    behindSet.value++;
  }

  static ChatLook _look(String s) {
    final p = s.split(',');
    return (accent: Accent.values.asNameMap()[p.first], backdrop: Backdrop.values.asNameMap()[p.last]);
  }

  /// True while the screen lock has to be passed first. Android only.
  final locked = ValueNotifier(false);
  bool _lock = false, _asking = false, _privateScreen = false;
  int _covers = 0;
  DateTime? _left;
  Future<int>? _leftAt;
  VoidCallback? _next;

  /// Chats with something unread, for the title of the browser tab.
  final unread = ValueNotifier(0);
  bool _counting = false;
  Future<void> _count() async {
    if (_counting) return;
    _counting = true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _counting = false;
    try {
      final r = await engine.db.one("SELECT count(DISTINCT m.chat) AS n FROM msgs m JOIN chats c ON c.id=m.chat WHERE m.status=0 AND m.sender<>? AND m.sender<>'' AND c.muted=0 AND c.archived=0", [engine.uid]);
      unread.value = r?['n'] as int? ?? 0;
    } catch (_) {
      unread.value = 0; // Signed out.
    }
  }

  /// Notices of the browser. False when it does not allow them.
  Future<bool> setNotices(bool on) async {
    final ok = !on || await askNotify();
    await engine.db.set('notify', on && ok ? '1' : '0');
    engine.refresh();
    return ok;
  }

  /// Turning the lock on asks for it once, so nobody is locked out by surprise.
  /// False when the phone has no screen lock to ask for.
  Future<bool> setLock(bool on) async {
    final passed = on ? await _ask() : false;
    _lock = passed ?? false;
    await engine.db.set('lock', _lock ? '1' : null);
    engine.refresh();
    return passed != null;
  }

  /// Asks for the screen lock before something that could give the account away.
  /// True as well where there is none to ask for.
  Future<bool> prove() async => await _ask() ?? true;

  /// Chats that ask for the screen lock of the phone each time they are opened.
  final shut = ValueNotifier<Set<String>>(const {});

  /// How many pages show something of a chat that was let through.
  final _open = <String, int>{};
  final _proved = <String>{};
  bool covered(String chat) => shut.value.contains(chat) && !_proved.contains(chat);

  void enter(String chat) => _open[chat] = (_open[chat] ?? 0) + 1;

  /// With its last page gone, the chat is locked again.
  void leave(String chat) {
    final n = (_open[chat] ?? 1) - 1;
    n > 0 ? _open[chat] = n : _open.remove(chat);
    if (n <= 0) _proved.remove(chat);
  }

  /// Asks once, also when two pages about the chat are side by side.
  Future<bool> uncover(String chat) => _uncovering[chat] ??= () async {
    try {
      if (!await prove()) return false;
      _proved.add(chat);
      return true;
    } finally {
      _uncovering.remove(chat);
    }
  }();
  final _uncovering = <String, Future<bool>>{};

  /// Goes back to the list of chats. Set by the home page.
  VoidCallback? onCover;
  void _coverAgain() {
    if (!_open.keys.any(shut.value.contains) || calls.phase != CallPhase.idle) return;
    _proved.clear();
    onCover?.call();
  }

  /// Null when the phone has no screen lock, false when it was not passed.
  Future<bool?> setShut(String chat, bool on) async {
    final ok = await _ask();
    if (on ? ok != true : ok == false) return ok;
    await engine.db.set('shut:$chat', on ? '1' : null);
    // It is being looked at right now.
    if (on) _proved.add(chat);
    shut.value = on ? {...shut.value, chat} : shut.value.difference({chat});
    // A notice from before could still say what was written.
    if (on) await Notices.clear(chat);
    engine.refresh();
    return true;
  }

  // Asking puts another screen in front, which must not count as leaving.
  Future<bool?> _ask() async {
    _asking = true;
    try {
      return await screenLock();
    } finally {
      _asking = false;
      _left = null;
    }
  }

  /// True while a call goes on behind the other pages.
  final callAside = ValueNotifier(false);

  /// The app shows as a small window above others.
  final pip = ValueNotifier(false);

  /// The phone itself is locked and only the call is in front of that. Nothing
  /// else of the app may show.
  final behindLock = ValueNotifier(false);
  int _lockTurn = 0;

  Future<void> _stopRinging(bool answered) async {
    final turn = ++_lockTurn;
    unawaited(Notices.cancelCall());
    if (answered) {
      final still = await answeredOverLock();
      if (turn == _lockTurn) behindLock.value = still;
      return;
    }
    // It may have been locked while it rang. Covered before we step back.
    if (await phoneLocked() && turn == _lockTurn) behindLock.value = true;
    await overLockScreen(false);
    // The lock screen takes a moment to come back.
    if (behindLock.value) await Future<void>.delayed(const Duration(milliseconds: 700));
    if (turn == _lockTurn) behindLock.value = false;
  }

  void _system(String what, Object? value) {
    switch (what) {
      case 'pip':
        pip.value = value == true;
      case 'pipAction':
        value == 'mic' ? calls.toggleMic() : calls.hangUp();
      case 'unlocked':
        behindLock.value = false;
      case 'screenEnded':
        calls.stopSharing();
    }
  }

  /// Android asks the person first, and wants a notice up before it lets us.
  Future<bool> _askScreen() async {
    if (!await Helper.requestCapturePermission()) return false;
    if (await screenService(true)) {
      coverScreen(true); // Our own chats stay out of what the others see.
      _covered = screenCovered = true;
      return true;
    }
    _doneScreen();
    return false;
  }

  bool _covered = false;
  void _doneScreen() {
    if (_covered) coverScreen(false);
    _covered = screenCovered = false;
    screenService(false);
  }

  CallPhase _was = CallPhase.idle;
  int _there = 0;
  Tones? _loop;

  /// What is heard of a call besides the people in it.
  void _sounds() {
    final p = calls.phase, there = calls.others.where((o) => o.connected).length;
    final loop = calls.waiting != null
        ? Tones.wait
        : p == CallPhase.calling && calls.open
        ? Tones.dial
        // Phones ring with their own ringtone.
        : p == CallPhase.ringing && kIsWeb
        ? Tones.ring
        : null;
    final once = p == CallPhase.idle && (_was == CallPhase.active || _was == CallPhase.calling)
        ? (calls.refused ? Tones.busy : Tones.end)
        : p == CallPhase.active && there != _there
        ? (there > _there ? Tones.join : (there > 0 ? Tones.left : null))
        : null;
    if (loop != _loop || once != null) {
      if (loop != null || once != null || _loop != null) playTone(loop ?? once);
      _loop = loop;
    }
    _was = p;
    _there = there;
  }

  bool _awake = false;
  Object? _pipNow;

  /// Keeps the screen on during a video call, and lets it shrink to a window.
  void _callWindow() {
    final on = calls.pictures && (calls.phase == CallPhase.active || calls.phase == CallPhase.calling);
    if (on != _awake) stayAwake(_awake = on);
    // While we show our screen, a window of ours would only be in the way.
    final small = on && !behindLock.value && !calls.sharing;
    final next = (on: small, leave: small && !callAside.value, muted: !calls.micOn, shape: calls.others.length > 1 ? (3, 4) : (9, 16));
    if (next != _pipNow && (small || _pipNow != null)) {
      setPip(on: next.on, leave: next.leave, muted: next.muted, shape: next.shape);
      _pipNow = small ? next : null;
    }
    if (pip.value && calls.phase == CallPhase.idle) closePip();
  }

  bool get _free => !locked.value && !behindLock.value && (calls.phase == CallPhase.idle || callAside.value);

  /// Runs [f] once the app is unlocked and no call covers the screen. Only the
  /// last one waiting counts.
  void whenFree(VoidCallback f) {
    if (!locked.value && !behindLock.value && (calls.phase == CallPhase.calling || calls.phase == CallPhase.active)) callAside.value = true;
    _free ? f() : _next = f;
  }

  void _goOn() {
    if (_next == null || !_free) return;
    final f = _next!;
    _next = null;
    // The call page closes first.
    WidgetsBinding.instance.addPostFrameCallback((_) => f());
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> unlock() async {
    if (_asking) return;
    // Without a screen lock on the phone there is nothing to wait for.
    if (await _ask() ?? true) locked.value = false;
  }

  void setPrivateScreen(bool on) {
    _privateScreen = on;
    secureScreen(on || _covers > 0);
  }

  /// Keeps one page off screenshots, whatever the setting says.
  void coverScreen(bool on) {
    _covers += on ? 1 : -1;
    secureScreen(_privateScreen || _covers > 0);
  }

  bool _visible = true;

  /// The chat on screen, which should not also raise notifications.
  String? openChat;
  void Function(String chat)? onOpenChat;

  /// The encryption library refuses to be started twice, and the copy without a
  /// screen makes a new engine each time it is woken.
  static Future<void>? _crypto;

  static Future<Engine> _makeEngine() async {
    await (_crypto ??= initCrypto());
    final words = (await rootBundle.loadString('assets/words.txt')).trim().split('\n');
    final db = await openDb();
    return Engine(db: db, files: await openFiles(db), phrase: Phrase(words));
  }

  static Future<App> start() async {
    await Handover.takeForUi(() => i.engine.poke());
    final a = i = App._(await _makeEngine());
    WidgetsBinding.instance.addObserver(a);
    unawaited(tidy());
    await Notices.init((chat) => a.onOpenChat?.call(chat), answer: a._answer);
    Handover.onDecline = () => a.calls.waiting != null ? a.calls.declineWaiting() : a.calls.decline();
    a._answering = await Notices.launchedToAnswer();
    a.engine.incoming.listen((m) => a._notify(m));
    a.engine.unanswered.listen((m) async {
      if (a._visible && a.openChat == m.chat) return;
      await Notices.missed(a.engine, m.chat, video: m.video);
    });
    a.calls
      ..relayOnly = await a.engine.db.get('relay_only') != null
      ..onRing = a._ring
      ..onStopRing = a._stopRinging
      ..onWaiting = a._waiting
      ..addListener(a._sounds)
      ..addListener(a._keepAlive)
      ..addListener(a._callWindow)
      ..addListener(() {
        if (a.calls.phase == CallPhase.idle || a.calls.phase == CallPhase.ringing) a.callAside.value = false;
      })
      ..addListener(a._goOn);
    if (isAndroid) {
      a.calls
        ..askScreen = a._askScreen
        ..doneScreen = a._doneScreen;
    }
    a.locked.addListener(a._goOn);
    a.behindLock
      ..addListener(a._goOn)
      ..addListener(a._callWindow);
    a.callAside.addListener(a._callWindow);
    onSystem(a._system);
    if (kIsWeb) {
      a.engine.changes.listen((_) => a._count());
      unawaited(a._count());
    }
    var pushed = false;
    Timer? soon;
    a.engine.changes.listen((_) {
      // The next account must not carry on with the packets of this one.
      if (a._mesh != null && a.engine.phase == Phase.signedOut) unawaited(a.setMesh(false));
      // Nor see what was only meant for the eyes of this one.
      if (a.engine.phase == Phase.signedOut && (a._behind.isNotEmpty || a.looks.value.isNotEmpty || phrases.value.isNotEmpty)) {
        a._behind.clear();
        a.looks.value = const {};
        phrases.value = const [];
        if (a.backdrop.value == Backdrop.photo) a.backdrop.value = Backdrop.doodles;
      }
      if (isAndroid) {
        soon ??= Timer(const Duration(seconds: 1), () {
          soon = null;
          Notices.plan(a.engine).catchError((Object e) => debugPrint('plan: $e'));
        });
      }
      if (!pushed && a.engine.online && a.engine.phase == Phase.ready && a.engine.vapid.isNotEmpty) {
        pushed = true;
        a._registerPush().catchError((Object e) => debugPrint('push: $e'));
      }
    });
    a.themeMode.value = ThemeMode.values.asNameMap()[await a.engine.db.get('theme')] ?? ThemeMode.system;
    a.accent.value = Accent.values.asNameMap()[await a.engine.db.get('accent')] ?? Accent.blue;
    final size = double.tryParse(await a.engine.db.get('text_size') ?? '');
    if (textSizes.contains(size)) a.textSize.value = size!;
    a.backdrop.value = Backdrop.values.asNameMap()[await a.engine.db.get('backdrop')] ?? Backdrop.doodles;
    a.looks.value = {for (final r in await a.engine.db.all("SELECT k,v FROM kv WHERE k LIKE 'look:%'")) (r['k'] as String).substring(5): _look(r['v'] as String)};
    a.shut.value = {for (final r in await a.engine.db.all("SELECT k FROM kv WHERE k LIKE 'shut:%'")) (r['k'] as String).substring(5)};
    a.contrast.value = await a.engine.db.get('contrast') != null;
    a.glass.value = await a.engine.db.get('solid') == null;
    a.still.value = await a.engine.db.get('still') != null;
    a.faces.value = await a.engine.db.get('letters') == null;
    a._lock = a.locked.value = isAndroid && await a.engine.db.get('lock') != null;
    if (await a.engine.db.get('private_screen') != null) a.setPrivateScreen(true);
    await a.engine.open();
    if (await a.engine.db.get('mesh') != null) unawaited(a.setMesh(true));
    return a;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    meshVisible(_mesh?.transport, _visible);
    if (_visible) {
      engine.poke();
      // It may have been allowed to be on time while we were away.
      Notices.plan(engine).catchError((Object e) => debugPrint('plan: $e'));
    }
    // Android stops the camera of an app that cannot be seen. As a small window it can.
    if (isAndroid) calls.hidden(state == AppLifecycleState.paused || state == AppLifecycleState.hidden);
    if (state == AppLifecycleState.paused && !_asking && _left == null) {
      _left = DateTime.now();
      _leftAt = uptime();
    }
    if (_visible && !_asking) {
      if (_left != null) {
        final away = DateTime.now().difference(_left!).inSeconds;
        if (away < 0 || away >= 60) _lockUp();
        unawaited(_checkAway(_leftAt!));
      }
      _left = null;
    }
  }

  /// The clock on the wall can be set back. The time since the phone started cannot.
  Future<void> _checkAway(Future<int> left) async {
    if (await uptime() - await left >= 60000) _lockUp();
  }

  void _lockUp() {
    if (_lock) locked.value = true;
    _coverAgain();
  }

  /// Naming someone in a group gets through even when they muted it, and so
  /// does asking for help.
  static bool _hushed(Chat c, Msg m, String us) => !m.reminded && !(m.isHelp && !c.isGroup) && (m.quiet || c.muted && !(c.isGroup && m.mentions.containsValue(us)));

  Future<void> _notify(Msg m) async {
    if (_visible && openChat == m.chat) return;
    final c = await engine.chat(m.chat);
    if (c == null || _hushed(c, m, engine.uid)) return;
    await Notices.message(engine, m, c);
  }

  /// What came with a tap on Answer before that call was loaded.
  String? _answering;

  /// Other apps can pretend that Answer was tapped, but do not know the [proof]
  /// that our own notification carries. It fits only the call it was made for.
  Future<void> _answer(String proof) async {
    final next = calls.waiting?.id, ringing = calls.phase == CallPhase.ringing ? calls.id : null;
    if (next != null && proof == await Notices.proof(engine, next)) {
      if (calls.waiting?.id == next) await answerWaiting();
    } else if (ringing != null && proof == await Notices.proof(engine, ringing)) {
      if (calls.id == ringing) await calls.accept();
    } else {
      _answering = proof;
      await resumeRinging();
    }
  }

  Future<void> _ring() async {
    final call = calls.id!, proof = await Notices.proof(engine, call);
    if (calls.id != call || calls.phase != CallPhase.ringing) return;
    if (_answering == proof) {
      _answering = null;
      await Notices.cancelCall();
      return calls.accept();
    }
    final turn = ++_lockTurn;
    final shut = await overLockScreen(true);
    if (turn == _lockTurn) behindLock.value = shut;
    await Notices.call(engine, call, calls.caller!, video: calls.video, more: calls.guests.length);
  }

  /// Someone else calls while we talk: a quiet notice, for when another app is open.
  void _waiting(bool on) {
    if (!on) {
      unawaited(Notices.cancelCall());
    } else if (!_visible || pip.value) {
      final w = calls.waiting!;
      unawaited(Notices.call(engine, w.id, w.uid, video: w.video, more: w.more, quiet: true));
    }
  }

  /// Ends this call for the one that is waiting, and shows it.
  Future<void> answerWaiting() async {
    callAside.value = false;
    await calls.answerWaiting();
  }

  bool _aliveMesh = false, _aliveCall = false;
  void _keepAlive() {
    final call = calls.phase == CallPhase.active || calls.phase == CallPhase.calling;
    final mesh = _mesh != null;
    if (call == _aliveCall && mesh == _aliveMesh) return;
    _aliveCall = call;
    _aliveMesh = mesh;
    keepAlive(mesh: mesh, call: call);
  }

  // --------------------------------------------------------------- nearby mode

  /// Erases everything on this device, whether or not there is a connection.
  Future<void> erase() async {
    // The key first. Whatever happens after that, nothing can be read again.
    if (await eraseAll()) return;
    if (calls.phase != CallPhase.idle) unawaited(calls.hangUp().catchError((_) {}));
    await setMesh(false).catchError((_) {});
    await engine.erase().catchError((_) {});
    await startOver();
  }

  bool get meshSupported => isAndroid;

  Future<void> setMesh(bool on) async {
    await engine.db.set('mesh', on ? '1' : null);
    if (!on) {
      engine.mesh = null;
      await _mesh?.stop();
      _mesh = null;
      meshState.value = (on: false, near: 0, problem: null);
      return _keepAlive();
    }
    if (_mesh != null) return;
    final t = bleTransport();
    if (t == null) return;
    // Wi-Fi only makes files possible. Without it everything else still works.
    final ok = await [Permission.bluetoothScan, Permission.bluetoothAdvertise, Permission.bluetoothConnect, Permission.nearbyWifiDevices].request();
    if (ok.entries.any((s) => s.key != Permission.nearbyWifiDevices && !s.value.isGranted)) {
      await engine.db.set('mesh', null);
      meshState.value = (on: false, near: 0, problem: 'Allow nearby devices in system settings to use this.');
      return;
    }
    final m = MeshRouter(transport: t, device: engine.device, deliver: (b) async {
      await engine.receive(b, mesh: true);
      unawaited(engine.pump());
    });
    m.onChange = () {
      if (_mesh != m) return;
      if (m.neighbours > meshState.value.near) engine.met();
      meshState.value = (on: true, near: m.neighbours, problem: null);
      unawaited(engine.pump());
    };
    try {
      await engine.resume(m);
      await m.start();
    } catch (e) {
      await engine.db.set('mesh', null);
      final off = '$e'.contains('off');
      meshState.value = (on: false, near: 0, problem: off ? 'Turn on Bluetooth first.' : 'This phone cannot do nearby messaging.');
      return;
    }
    _mesh = m;
    engine.direct = lanDirect();
    await checkDirect(engine.direct);
    engine.mesh = m;
    meshState.value = (on: true, near: 0, problem: null);
    _keepAlive();
  }

  // --------------------------------------------------------------------- push

  Future<void> _registerPush() async {
    if (!isAndroid) return;
    await Notices.askPermission();
    final up = _up;
    await up.initializeCallback(
      onNewEndpoint: (PushEndpoint e, _) async {
        final k = e.pubKeySet;
        if (k == null) return;
        await engine.setPush(jsonEncode({'endpoint': e.url, 'keys': {'p256dh': k.pubKey, 'auth': k.auth}})).catchError((_) {});
      },
      onRegistrationFailed: (r, _) async => debugPrint('push registration: $r'),
      onUnregistered: (_) => engine.setPush(null).catchError((_) {}),
      onMessage: (_, _) async => engine.poke(),
    );
    if (!await up.tryUseCurrentOrDefaultDistributor()) {
      final all = await up.getDistributors(const []);
      if (all.isEmpty) return;
      // Prefer a push app the person installed over the built-in Google fallback.
      await up.saveDistributor(all.firstWhere((d) => !d.startsWith('io.github.yuvrajs01'), orElse: () => all.first));
    }
    await up.register('default', const [], null, engine.vapid);
  }

  static UnifiedPushAndroid get _up => UnifiedPushAndroid();

  /// Runs without any screen when a push arrives and the app is closed: fetch
  /// what is waiting, show notifications, and stop.
  static Future<void> background() async {
    Engine? e;
    Timer? idle, ringing;
    var alive = DateTime.now();
    Future<void>? starting, ending;
    var stop = false;

    // The visible app asks for this too, perhaps while we are still starting.
    // It gets its answer only when our copy of the database is closed.
    Future<void> finish() => ending ??= () async {
      stop = true;
      idle?.cancel();
      ringing?.cancel();
      ringing = null;
      await starting?.catchError((_) {});
      final en = e;
      e = null;
      await en?.close();
      Handover.release();
    }();

    void quiet() {
      idle?.cancel();
      idle = Timer(const Duration(seconds: 12), () => ringing == null ? finish() : quiet());
    }

    /// Nobody rings any longer. [missed] when nobody chose so.
    Future<void> hush(Engine en, {bool missed = false}) async {
      ringing?.cancel();
      ringing = null;
      quiet();
      await Notices.cancelCall();
      final on = await en.db.getJson('ringing');
      await en.db.set('ringing', null);
      if (missed && on.isNotEmpty) await en.missedCall(CallSignal(on['u'] as String, on['d'] as String, on['m'] as Map<String, dynamic>, DateTime.fromMillisecondsSinceEpoch(on['at'] as int)));
    }

    Future<void> begin() async {
      if (!await Handover.takeForBackground(finish)) return;
      await Notices.init((_) {});
      if (stop) return;
      final en = await _makeEngine();
      e = en; // From here on, finish closes it.
      Handover.onDecline = () {
        ringing?.cancel();
        ringing = null;
        quiet();
        declineRinging(en).ignore();
      };
      if (stop) return;
      quiet();
      en.incoming.listen((m) async {
        quiet();
        if (m.sealed) await Notices.plan(en).catchError((Object e) => debugPrint('plan: $e'));
        final c = await en.chat(m.chat);
        if (c != null && !_hushed(c, m, en.uid)) await Notices.message(en, m, c);
      });
      en.unanswered.listen((m) {
        quiet();
        Notices.missed(en, m.chat, video: m.video).ignore();
      });
      // One at a time, so that the end of a call never overtakes its start.
      var last = Future<void>.value();
      en.calls.listen((s) => last = last.then((_) async {
        final a = s.data['a'];
        if (a == 'ring' && DateTime.now().difference(s.sentAt).inSeconds < 45) {
          // Opening the app from here answers with the screen, not this copy.
          await en.db.set('ringing', jsonEncode({'u': s.uid, 'd': s.device, 'm': s.data, 'at': s.sentAt.millisecondsSinceEpoch}));
          await Notices.call(en, s.data['c'] as String, s.uid, video: s.data['v'] == 1, more: (s.data['with'] as List?)?.length ?? 0);
          await en.signal(s.uid, {'c': s.data['c'], 'a': 'rung'}, dev: s.device);
          // In case we never hear that they gave up.
          ringing?.cancel();
          ringing = Timer(const Duration(seconds: 47), () => hush(en, missed: true).ignore());
        } else if (a == 'end' || a == 'taken') {
          // Only whoever rings can stop, and only we can have answered.
          final on = await en.db.getJson('ringing');
          if ((on['m'] as Map?)?['c'] != s.data['c'] || s.uid != (a == 'end' ? on['u'] : en.uid)) return;
          await hush(en, missed: a == 'end');
        } else if (a == 'missed' || a == 'ring') {
          if (((await en.db.getJson('ringing'))['m'] as Map?)?['c'] == s.data['c']) await hush(en);
          await en.missedCall(s);
        }
      }).catchError((Object e) => debugPrint('call: $e')));
      await en.open();
    }

    Future<void> run() async {
      if (e != null || starting != null) {
        quiet();
        // The system may have put us to sleep since, and our connection with us.
        final gone = DateTime.now().difference(alive).inSeconds > 5;
        alive = DateTime.now();
        return gone ? e?.reconnect() : e?.poke();
      }
      await ending;
      if (starting != null) return;
      stop = false;
      ending = null;
      try {
        await (starting = begin());
      } catch (e) {
        debugPrint('background: $e');
        unawaited(finish());
      } finally {
        starting = null;
      }
    }

    Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().difference(alive).inSeconds < 5) alive = DateTime.now();
    });
    await _up.initializeCallback(
      onNewEndpoint: (_, _) async {},
      onRegistrationFailed: (_, _) async {},
      onUnregistered: (_) async {},
      onMessage: (_, _) => run(),
    );
  }

  /// Declines the call that rang while the app was closed.
  static Future<void> declineAlone() async {
    if (!await Handover.takeForBackground(() async {})) return;
    Engine? e;
    try {
      e = await _makeEngine();
      await e.open();
      await declineRinging(e);
      // Sent before we stop.
      for (var i = 0; i < 40 && await e.db.one("SELECT 1 FROM jobs WHERE expires IS NOT NULL LIMIT 1") != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } finally {
      await e?.close();
      Handover.release();
    }
  }

  static Future<void> declineRinging(Engine e) async {
    final j = await e.db.getJson('ringing');
    if (j.isEmpty) return Notices.cancelCall();
    await e.db.set('ringing', null);
    await Notices.cancelCall();
    final s = CallSignal(j['u'] as String, j['d'] as String, j['m'] as Map<String, dynamic>, DateTime.fromMillisecondsSinceEpoch(j['at'] as int));
    await e.signal(e.uid, {'c': s.data['c'], 'a': 'taken'});
    await e.signal(s.uid, {'c': s.data['c'], 'a': 'decline'}, dev: s.device);
    await e.missedCall(s, tell: false);
    await e.pump();
  }

  /// Picks up a call that started ringing while the app was closed.
  Future<void> resumeRinging() async {
    final j = await engine.db.getJson('ringing');
    if (j.isEmpty) return calls.phase == CallPhase.ringing ? null : Notices.cancelCall();
    await engine.db.set('ringing', null);
    await calls.receive(CallSignal(j['u'] as String, j['d'] as String, j['m'] as Map<String, dynamic>, DateTime.fromMillisecondsSinceEpoch(j['at'] as int)));
  }
}

class Notices {
  static final _n = FlutterLocalNotificationsPlugin();
  static const _callId = 1;

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _n.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static Future<void> init(void Function(String chat) open, {void Function(String proof)? answer}) async {
    if (kIsWeb) _open = open;
    if (!isAndroid) return;
    await _n.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_tacitly')),
      onDidReceiveBackgroundNotificationResponse: _declined,
      onDidReceiveNotificationResponse: (r) {
        if (r.actionId == 'answer') return answer?.call(r.payload ?? '');
        if (_chatOf(r) case final c?) open(c);
      },
    );
  }

  /// Shows that a tap on Answer came from our own notification of that call.
  static Future<String> proof(Engine e, String call) async {
    var k = await e.db.get('answer_key');
    if (k == null) await e.db.set('answer_key', k = b64(randomBytes(32)));
    return 'call:${b64(sha256(utf8.encode('$k|$call')))}';
  }

  /// The chat to open, unless it was about a call.
  static String? _chatOf(NotificationResponse? r) => (r?.payload ?? '').isEmpty || r!.payload!.startsWith('call:') ? null : r.payload;

  static Future<String?> launchChat() async {
    if (!isAndroid) return null;
    final d = await _n.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp ?? false ? _chatOf(d!.notificationResponse) : null;
  }

  static Future<String?> launchedToAnswer() async {
    if (!isAndroid) return null;
    final d = await _n.getNotificationAppLaunchDetails();
    final r = d?.didNotificationLaunchApp ?? false ? d!.notificationResponse : null;
    return r?.actionId == 'answer' ? r!.payload : null;
  }

  static Future<void> askPermission() async => _android?.requestNotificationsPermission();

  static int _id(String chat) => 100 + (chat.hashCode & 0xffffff);

  static void Function(String chat)? _open;

  /// Also while our screen is being shared, where everyone would read along.
  static Future<bool> _hide(Engine e, [String chat = '']) async => await e.db.get('hide_preview') != null || chat != '' && await e.db.get('shut:$chat') != null || !kIsWeb && screenCovered;

  static Future<void> message(Engine e, Msg m, Chat c) async {
    if (!isAndroid && !kIsWeb) return;
    if (kIsWeb && await _off(e)) return;
    final hide = await _hide(e, m.chat);
    // Told about a game again after a move, not when it is first sent.
    final moved = (m.board?.moves ?? 0) > 0;
    final told = m.given.values.any((s) => s != null);
    final who = c.isGroup && !moved && !told ? '${(await e.peer(m.sender))?.label ?? 'Someone'}: ' : '';
    final text = m.reminded ? 'Reminder: ${m.summary}' : told ? 'An answer to “${m.text}”' : !moved ? (m.sealed && m.opens <= DateTime.now().millisecondsSinceEpoch ? 'A time capsule can be opened' : m.summary) : '${m.turn == e.uid ? 'Your turn' : m.winner == null ? 'A draw' : 'Game over'} in ${m.text}';
    final request = c.peer?.state == 'in';
    final title = hide ? 'Tacitly' : c.title, body = hide ? 'New message' : (request ? 'Wants to chat with you' : '$who$text');
    if (kIsWeb) return notice(title, body, tag: m.chat, open: () => _open?.call(m.chat));
    await _n.show(
      id: _id(m.chat),
      title: title,
      body: body,
      payload: m.chat,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'messages', 'Messages',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          visibility: NotificationVisibility.private,
        ),
      ),
    );
  }

  static List<({int at, bool capsule})>? _planned;
  static bool? _exact;

  /// Whether Android lets us be on time while closed. Newer phones may let a
  /// reminder wait, nearly as long again as it was set for, unless told otherwise.
  static Future<bool> punctual() async => !isAndroid || (await _android?.canScheduleExactNotifications() ?? false);

  /// Opens the page of Android where that is allowed.
  static Future<bool> askPunctual(Engine e) async {
    final ok = await _android?.requestExactAlarmsPermission() ?? false;
    await plan(e);
    return ok;
  }

  /// Leaves the next few moments with Android, which can tell about them while
  /// we are closed. It keeps them where others might look, so they say nothing
  /// about who or what.
  static Future<void> plan(Engine e) async {
    if (!isAndroid) return;
    final next = await e.upcoming();
    final exact = await punctual();
    if (exact == _exact && listEquals(next, _planned)) return;
    _exact = exact;
    // Until all of it is in place, the next change tries again.
    _planned = null;
    for (var i = 0; i < 20; i++) {
      await _n.cancel(id: 10 + i);
    }
    for (final (i, m) in next.indexed) {
      await _n.zonedSchedule(
        id: 10 + i, title: 'Tacitly', body: m.capsule ? 'A time capsule can be opened' : 'You wanted to be reminded of a message', //
        // A little later than ourselves, who can say more if we are running.
        scheduledDate: TZDateTime.fromMillisecondsSinceEpoch(UTC, m.at + 15000),
        androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: const NotificationDetails(android: AndroidNotificationDetails('reminders', 'Reminders and time capsules', importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.reminder)),
      );
    }
    _planned = next;
  }

  /// Not wanted, or already seen in the list of chats.
  static Future<bool> _off(Engine e) async => looking || await e.db.get('notify') != '1';

  static Future<void> missed(Engine e, String chat, {required bool video}) async {
    if (!isAndroid && !kIsWeb || kIsWeb && await _off(e)) return;
    final hide = await _hide(e, chat), title = hide ? 'Tacitly' : (await e.chat(chat))?.title ?? 'Tacitly';
    final body = video ? 'Missed video call' : 'Missed call';
    if (kIsWeb) return notice(title, body, tag: chat, open: () => _open?.call(chat));
    await _n.show(
      id: _id(chat), title: title, body: body, payload: chat, //
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'messages', 'Messages',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.missedCall,
          visibility: NotificationVisibility.private,
        ),
      ),
    );
  }

  static Future<void> clear(String chat) async {
    if (kIsWeb) return unnotice(chat);
    if (isAndroid) await _n.cancel(id: _id(chat));
  }

  /// [quiet] while we are in another call already.
  static Future<void> call(Engine e, String call, String from, {required bool video, int more = 0, bool quiet = false}) async {
    if (!isAndroid && !kIsWeb || kIsWeb && await _off(e)) return;
    final hide = await _hide(e);
    final who = hide ? 'Tacitly' : (await e.peer(from))?.label ?? 'Someone';
    // Nobody should answer to people they did not expect.
    final body = '${video ? 'Incoming video call' : 'Incoming call'}${more == 0 ? '' : more == 1 ? ', with 1 other person' : ', with $more other people'}';
    if (kIsWeb) return notice(who, body, tag: 'call', open: () {}, stay: true);
    final payload = await proof(e, call);
    if (quiet) {
      return _n.show(
        id: _callId, title: who, body: body, payload: payload, //
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'calls_waiting', 'Calls while you are in a call',
            playSound: false, importance: Importance.max, priority: Priority.max, category: AndroidNotificationCategory.call, //
            actions: [_no, AndroidNotificationAction('answer', 'End and answer', showsUserInterface: true)],
            ongoing: true, timeoutAfter: 45000, visibility: NotificationVisibility.public,
          ),
        ),
      );
    }
    final details = AndroidNotificationDetails(
          'calls', 'Calls',
          sound: const UriAndroidNotificationSound('content://settings/system/ringtone'),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          additionalFlags: Int32List.fromList([4]), // Keep ringing until answered or cancelled.
          vibrationPattern: Int64List.fromList([0, 900, 700, 900, 700]),
          actions: const [_no, AndroidNotificationAction('answer', 'Answer', showsUserInterface: true)],
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
          ongoing: true,
          timeoutAfter: 45000,
          visibility: NotificationVisibility.public,
    );
    try {
      // Android lets a closed app stand still ten seconds after waking it. As a
      // service we keep listening, so the ringing ends when they give up.
      await _android!.startForegroundService(id: _callId, title: who, body: body, payload: payload, notificationDetails: details, startType: AndroidServiceStartType.startNotSticky);
    } catch (_) {
      await _n.show(id: _callId, title: who, body: body, payload: payload, notificationDetails: NotificationDetails(android: details));
    }
  }

  static const _no = AndroidNotificationAction('decline', 'Decline');

  static Future<void> cancelCall() async {
    if (kIsWeb) return unnotice('call');
    if (!isAndroid) return;
    await _android?.stopForegroundService().catchError((_) {});
    await _n.cancel(id: _callId);
  }
}
