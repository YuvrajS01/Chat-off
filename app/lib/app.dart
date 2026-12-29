import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:permission_handler/permission_handler.dart';
import 'package:ring/ring.dart';
import 'package:timezone/timezone.dart' show TZDateTime, UTC;
import 'package:unifiedpush_android/unifiedpush_android.dart';
import 'package:unifiedpush_platform_interface/data/push_endpoint.dart';

import 'core/calls.dart' hide Person;
import 'core/crypto.dart';
import 'core/engine.dart';
import 'core/mesh.dart';
import 'core/models.dart';
import 'core/reply.dart';
import 'core/tones.dart';
import 'core/update.dart' show appVersion;
import 'platform/platform.dart';
import 'ui/appearance.dart' show Backdrop;
import 'ui/glass.dart' show GlassEase;
import 'ui/phrases.dart' show phrases;
import 'ui/theme.dart' show Accent, Tone;

/// Runs apart from everything else when a button of a notification is tapped.
@pragma('vm:entry-point')
Future<void> _tapped(NotificationResponse r) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final chat = r.payload ?? '', text = (r.input ?? '').trim();
  switch (r.actionId) {
    case 'decline':
      return _decline();
    case 'read':
      await _act('read', chat, '');
    case 'later' || 'got': // A reminder that calls.
      await _act(r.actionId!, chat, '');
    case 'reply' when text.isNotEmpty:
      await Notices.sending(chat, text);
      if (!await _act('reply', chat, text)) await Notices.unsure(chat);
    case 'say': // Declines a call with a message.
      await _decline();
      if (text.isEmpty) return;
      await Notices.sending(chat, text);
      if (!await _act('reply', chat, text)) await Notices.unsure(chat);
  }
}

/// Whichever copy of us is running says no. If none is, we do it here.
Future<void> _decline() async {
  if (await Handover.decline()) return;
  await Background.run();
  await Handover.decline();
}

/// The same for what a notification asks. Only one copy ever takes it on, so
/// nothing is sent twice. False when that did not work out.
Future<bool> _act(String what, String chat, String text) async {
  final tapped = DateTime.now();
  for (var i = 0; i < 4; i++) {
    try {
      if (await Handover.act(what, chat, text, tapped) case final ok?) return ok;
      await Background.run();
    } catch (e) {
      debugPrint('$what: $e');
      return false; // Said in the notification, rather than lost.
    }
  }
  return false;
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
    if (turn != _lockTurn) return; // Something else rings by now.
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
        ? (calls.rung ? Tones.dial : Tones.seek)
        // Phones ring with their own ringtone.
        : p == CallPhase.ringing && kIsWeb
        ? Tones.ring
        : null;
    // It takes a moment to make, and is needed soon.
    if (p == CallPhase.calling) unawaited(Tones.dial.pcm);
    final once = p == CallPhase.idle && (_was == CallPhase.active || _was == CallPhase.calling)
        ? (calls.refused ? Tones.busy : Tones.end)
        : p == CallPhase.active && there != _there
        ? (there > _there ? Tones.join : (there > 0 ? Tones.left : null))
        : null;
    if (loop != _loop || once != null) {
      if (loop != null || once != null || _loop != null) playTone(loop ?? once);
      _loop = loop;
    }
    if (p == CallPhase.idle && _was != CallPhase.idle) {
      // Once the last sound is through. Calls that nobody answered had no
      // connection whose end would do this.
      Timer(const Duration(seconds: 2), () => calls.phase == CallPhase.idle ? unawaited(callSoundOver()) : null);
    }
    _was = p;
    _there = there;
  }

  /// The reminder that calls right now, on a screen like that of a call.
  final reminding = ValueNotifier<Msg?>(null);
  Timer? _giveUp, _nextRing;

  /// Whether a reminder covers the screen. People who call come first.
  bool get remindsNow => reminding.value != null && calls.phase == CallPhase.idle;

  /// How long “Later” is.
  static const snooze = Duration(minutes: 10);

  Future<void> _remindBy(Msg m) async {
    // It may have been answered from its notice before we heard of it.
    final now = await engine.message(m.id);
    // With one on screen already, its turn comes after that.
    if (now == null || !engine.ringsNow(now) || reminding.value != null) return;
    reminding.value = m;
    _giveUp?.cancel();
    _giveUp = Timer(Engine.ringFor - Duration(milliseconds: (DateTime.now().millisecondsSinceEpoch - m.ring).clamp(0, Engine.ringFor.inMilliseconds)), () => _missReminder().ignore());
    if (kIsWeb) unawaited(playTone(Tones.ring));
    final turn = ++_lockTurn, over = await overLockScreen(true);
    if (turn == _lockTurn) behindLock.value = over;
    if (reminding.value?.id == m.id) await Notices.ring(engine, m.ring, front: _visible && !pip.value);
  }

  /// Quiet again. Shows the next one, if there is any.
  Future<void> _doneReminding(Msg m) async {
    _giveUp?.cancel();
    reminding.value = null;
    if (kIsWeb) unawaited(playTone(null));
    // A call has the lock screen and the notices to itself by now.
    if (calls.phase == CallPhase.idle) unawaited(_stopRinging(false));
    // Several can be due at the same moment, and share one notice.
    await Notices.stopRing(m.ring);
  }

  /// [later], or done with it.
  Future<void> answerReminder({bool later = false}) async {
    final m = reminding.value;
    if (m == null) return;
    await _doneReminding(m);
    await engine.answerRing(m.id, later: later ? snooze : null);
    await catchReminders();
  }

  /// To the chat that it is about, once whatever is locked is open.
  Future<void> openReminder() async {
    final m = reminding.value;
    if (m == null) return;
    await answerReminder();
    onOpenChat?.call(m.chat);
  }

  /// Nobody was there, or somebody called. Leaves a notice instead.
  Future<void> _missReminder() async {
    final m = reminding.value;
    if (m == null) return;
    await _doneReminding(m);
    await _leaveReminder(m);
    await catchReminders();
  }

  Future<void> _leaveReminder(Msg m) async {
    await engine.missRing(m.id);
    await Notices.stopRing(m.ring);
    if (_visible && openChat == m.chat) return;
    if (await engine.chat(m.chat) case final c?) await Notices.message(engine, m, c);
  }

  /// Looks for reminders that began to call while we were closed or asleep.
  Future<void> catchReminders() async {
    if (engine.phase != Phase.ready) return;
    await engine.sweep();
    for (final m in await engine.ringing()) {
      calls.phase == CallPhase.idle ? await _remindBy(m) : await _leaveReminder(m);
    }
  }

  /// A tap on the notice of a reminder that calls. It may have stopped by now.
  Future<void> _openRing(int at) async {
    if (engine.phase != Phase.ready) return; // Still starting. The first page asks again.
    await catchReminders();
    if (reminding.value != null) return;
    if ((await engine.ringsAt(at)).firstOrNull case final m?) {
      await engine.missRing(m.id);
      onOpenChat?.call(m.chat);
    }
  }

  /// Answered from its notice.
  Future<void> _actOnReminder(String what, int at, DateTime tapped) async {
    // Android may have been first, while we slept. All that share the notice are answered.
    await catchReminders();
    while (reminding.value?.ring == at) {
      await answerReminder(later: what == 'later');
    }
    await Notices.act(engine, what, 'ring:$at', '', tapped);
  }

  @override
  Future<bool> didPopRoute() async {
    // Going back is no way to be done with it, but the pages below stay as they are.
    if (!remindsNow) return false;
    await answerReminder(later: true);
    return true;
  }

  /// Android wakes us for it when we are asleep. Awake, we are on time ourselves.
  Future<void> _awaitRing() async {
    final next = (await engine.upcoming()).where((r) => r.ring).firstOrNull;
    _nextRing?.cancel();
    if (next == null) return;
    final left = Duration(milliseconds: next.at - DateTime.now().millisecondsSinceEpoch);
    if (left < const Duration(days: 1)) _nextRing = Timer(left + const Duration(milliseconds: 20), () => engine.sweep().ignore());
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

  bool get _free => !locked.value && !behindLock.value && reminding.value == null && (calls.phase == CallPhase.idle || callAside.value);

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

  static Future<Engine> makeEngine() async {
    // None of these needs another, and each takes a phone a while.
    final (_, words, db) = await (_crypto ??= initCrypto(), rootBundle.loadString('assets/words.txt').then((s) => s.trim().split('\n')), openDb()).wait;
    return Engine(db: db, files: await openFiles(db), phrase: Phrase(words));
  }

  static Future<App> start() async {
    await Handover.takeForUi(() => i.engine.poke());
    final a = i = App._(await makeEngine());
    WidgetsBinding.instance.addObserver(a);
    unawaited(tidy());
    final (_, set) = await (Notices.init((chat) => Notices.ringOf(chat) is int ? a._openRing(Notices.ringOf(chat)!) : a.onOpenChat?.call(chat), answer: a._answer), a.engine.db.under(const [
      'relay_only', 'theme', 'accent', 'text_size', 'backdrop', 'look:', 'shut:', 'contrast', 'solid', 'still', 'letters', 'lock', 'private_screen', 'mesh', 'slow_glass', //
    ])).wait;
    Handover.onDecline = () => a.calls.waiting != null ? a.calls.declineWaiting() : a.calls.decline();
    a._answering = await Notices.launchedToAnswer();
    a.engine.incoming.listen((m) => a._notify(m));
    a.engine.unanswered.listen((m) async {
      if (a._visible && a.openChat == m.chat) return;
      await Notices.missed(a.engine, m.chat, video: m.video);
    });
    a.calls
      ..relayOnly = set['relay_only'] != null
      ..onRing = a._ring
      ..onStopRing = a._stopRinging
      ..onWaiting = a._waiting
      ..addListener(() {
        if (a.calls.phase != CallPhase.idle && a.reminding.value != null) a._missReminder().ignore();
      })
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
    a.reminding.addListener(a._goOn);
    a.behindLock
      ..addListener(a._goOn)
      ..addListener(a._callWindow);
    a.callAside.addListener(a._callWindow);
    onSystem(a._system);
    if (kIsWeb) {
      a.engine.changes.listen((_) => a._count());
      unawaited(a._count());
      // A call must not wait for its ringtone to be made.
      Timer(const Duration(seconds: 5), () => unawaited(Tones.ring.wav));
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
          a._awaitRing().ignore();
        });
      }
      if (!pushed && a.engine.online && a.engine.phase == Phase.ready && a.engine.vapid.isNotEmpty) {
        pushed = true;
        a._registerPush().catchError((Object e) => debugPrint('push: $e'));
      }
    });
    a.themeMode.value = ThemeMode.values.asNameMap()[set['theme']] ?? ThemeMode.system;
    a.accent.value = Accent.values.asNameMap()[set['accent']] ?? Accent.blue;
    final size = double.tryParse(set['text_size'] ?? '');
    if (textSizes.contains(size)) a.textSize.value = size!;
    a.backdrop.value = Backdrop.values.asNameMap()[set['backdrop']] ?? Backdrop.doodles;
    a.looks.value = {for (final e in set.entries) if (e.key.startsWith('look:')) e.key.substring(5): _look(e.value)};
    a.shut.value = {for (final k in set.keys) if (k.startsWith('shut:')) k.substring(5)};
    a.contrast.value = set['contrast'] != null;
    a.glass.value = set['solid'] == null;
    a.still.value = set['still'] != null;
    a.faces.value = set['letters'] == null;
    a._lock = a.locked.value = isAndroid && set['lock'] != null;
    if (set['private_screen'] != null) a.setPrivateScreen(true);
    await a.engine.open();
    Handover.onAct = (what, chat, text, tapped) => Notices.ringOf(chat) is int ? a._actOnReminder(what, Notices.ringOf(chat)!, tapped) : Notices.act(a.engine, what, chat, text, tapped);
    a._awaitRing().ignore();
    // Found out anew with every version, as either may have become faster.
    GlassEase.slow = set['slow_glass'] == appVersion;
    GlassEase.onSlow = () => a.engine.db.set('slow_glass', appVersion).ignore();
    if (set['mesh'] != null) unawaited(a.setMesh(true));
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
      catchReminders().ignore();
      _awaitRing().ignore();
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
  static bool hushed(Chat c, Msg m, String us) => !m.reminded && !(m.isHelp && !c.isGroup) && (m.quiet || c.muted && !(c.isGroup && m.mentions.containsValue(us)));

  Future<void> _notify(Msg m) async {
    Notices.came(m);
    if (engine.ringsNow(m)) return calls.phase == CallPhase.idle ? _remindBy(m) : _leaveReminder(m);
    if (_visible && openChat == m.chat) return;
    final c = await engine.chat(m.chat);
    if (c == null || hushed(c, m, engine.uid)) return;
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
    await Notices.call(engine, call, calls.caller!, video: calls.video, more: calls.guests.length, front: _visible && !pip.value);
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

  /// Runs without any screen when a push arrives and the app is closed.
  static Future<void> background() async {
    await _up.initializeCallback(
      onNewEndpoint: (_, _) async {},
      onRegistrationFailed: (_, _) async {},
      onUnregistered: (_) async {},
      onMessage: (_, _) => Background.run(),
    );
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

/// The copy of us that works without any screen, when the app is closed: it
/// fetches what is waiting, shows notifications, does what they ask, and stops.
/// One in each isolate, of which only one at a time has the database.
class Background {
  static Engine? _engine;
  static Timer? _idle, _ringing, _watch;
  static var _alive = DateTime.now();
  static Future<void>? _starting, _ending;
  static var _stop = false, _busy = 0;

  /// A call we said no to, should it be announced once more.
  static String? _refused;

  // The visible app asks for this too, perhaps while we are still starting.
  // It gets its answer only when our copy of the database is closed.
  static Future<void> _finish() => _ending ??= () async {
    _stop = true;
    _idle?.cancel();
    _watch?.cancel();
    _ringing?.cancel();
    _ringing = null;
    await _starting?.catchError((_) {});
    final e = _engine;
    _engine = null;
    await e?.close();
    Handover.release();
  }();

  static void _quiet() {
    _idle?.cancel();
    if (_stop) return;
    _idle = Timer(const Duration(seconds: 12), () => _ringing == null && _busy == 0 ? _finish() : _quiet());
  }

  /// Nobody rings any longer. [missed] when nobody chose so.
  static Future<void> _hush(Engine e, {bool missed = false}) async {
    _ringing?.cancel();
    _ringing = null;
    _quiet();
    await Notices.cancelCall();
    final on = await e.db.getJson('ringing');
    await e.db.set('ringing', null);
    if (missed && on.isNotEmpty) await e.missedCall(CallSignal(on['u'] as String, on['d'] as String, on['m'] as Map<String, dynamic>, DateTime.fromMillisecondsSinceEpoch(on['at'] as int)));
  }

  static Future<void> _decline(Engine e) async {
    _ringing?.cancel();
    _ringing = null;
    _quiet();
    _refused = ((await e.db.getJson('ringing'))['m'] as Map?)?['c'] as String? ?? _refused;
    await App.declineRinging(e);
  }

  static Future<void> _begin() async {
    if (!await Handover.takeForBackground(_finish, run)) return;
    await Notices.init((_) {});
    if (_stop) return;
    final e = await App.makeEngine();
    _engine = e; // From here on, _finish closes it.
    if (_stop) return;
    _quiet();
    e.incoming.listen((m) async {
      _quiet();
      Notices.came(m);
      if (m.sealed) await Notices.plan(e).catchError((Object x) => debugPrint('plan: $x'));
      if (e.ringsNow(m)) return; // Android calls for it, as we asked it to.
      final c = await e.chat(m.chat);
      if (c != null && !App.hushed(c, m, e.uid)) await Notices.message(e, m, c);
    });
    e.unanswered.listen((m) {
      _quiet();
      Notices.missed(e, m.chat, video: m.video).ignore();
    });
    // One at a time, so that the end of a call never overtakes its start.
    var last = Future<void>.value();
    e.calls.listen((s) => last = last.then((_) async {
      final a = s.data['a'];
      if (s.data['c'] == _refused) return;
      if (a == 'ring' && DateTime.now().difference(s.sentAt).inSeconds < 45) {
        // Opening the app from here answers with the screen, not this copy.
        await e.db.set('ringing', jsonEncode({'u': s.uid, 'd': s.device, 'm': s.data, 'at': s.sentAt.millisecondsSinceEpoch}));
        await Notices.call(e, s.data['c'] as String, s.uid, video: s.data['v'] == 1, more: (s.data['with'] as List?)?.length ?? 0);
        await e.signal(s.uid, {'c': s.data['c'], 'a': 'rung'}, dev: s.device);
        // In case we never hear that they gave up.
        _ringing?.cancel();
        _ringing = Timer(const Duration(seconds: 47), () => _hush(e, missed: true).ignore());
      } else if (a == 'end' || a == 'taken') {
        // Only whoever rings can stop, and only we can have answered.
        final on = await e.db.getJson('ringing');
        if ((on['m'] as Map?)?['c'] != s.data['c'] || s.uid != (a == 'end' ? on['u'] : e.uid)) return;
        await _hush(e, missed: a == 'end');
      } else if (a == 'missed' || a == 'ring') {
        if (((await e.db.getJson('ringing'))['m'] as Map?)?['c'] == s.data['c']) await _hush(e);
        await e.missedCall(s);
      }
    }).catchError((Object x) => debugPrint('call: $x')));
    await e.open();
    if (_stop) return;
    Handover.onDecline = () => _decline(e).ignore();
    Handover.onAct = (what, chat, text, tapped) async {
      _busy++;
      _quiet();
      try {
        await Notices.act(e, what, chat, text, tapped);
      } finally {
        _busy--;
        _quiet();
      }
    };
  }

  /// Starts, or has a look at once when already running.
  static Future<void> run() async {
    if (_engine != null || _starting != null) {
      _quiet();
      // The system may have put us to sleep since, and our connection with us.
      final gone = DateTime.now().difference(_alive).inSeconds > 5;
      _alive = DateTime.now();
      return gone ? _engine?.reconnect() : _engine?.poke();
    }
    await _ending;
    if (_starting != null) return;
    _stop = false;
    _ending = null;
    _alive = DateTime.now();
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 1), (_) {
      if (DateTime.now().difference(_alive).inSeconds < 5) _alive = DateTime.now();
    });
    try {
      await (_starting = _begin());
    } catch (x) {
      debugPrint('background: $x');
      unawaited(_finish());
    } finally {
      _starting = null;
      if (_engine == null) _watch?.cancel();
    }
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
      onDidReceiveBackgroundNotificationResponse: _tapped,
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

  /// When the reminder was due that a notice of ours is about.
  static int? ringOf(String payload) => payload.startsWith('ring:') ? int.tryParse(payload.substring(5)) : null;

  static Future<String?> launchChat() async {
    if (!isAndroid) return null;
    final d = await _n.getNotificationAppLaunchDetails(), c = d?.didNotificationLaunchApp ?? false ? _chatOf(d!.notificationResponse) : null;
    if (ringOf(c ?? '') case final at?) {
      unawaited(App.i._openRing(at));
      return null;
    }
    return c;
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
    final plain = moved || told || m.reminded || m.sender == e.uid || hide || request;
    await _n.show(
      id: _id(m.chat), title: title, body: body, payload: m.chat, //
      notificationDetails: NotificationDetails(android: _look(
        AndroidNotificationCategory.message,
        style: plain ? null : await _talk(e, m, c, text),
        actions: hide || request || !await mayAnswer(e, m.chat) ? null : [await _reply(e), _read],
      )),
    );
  }

  static AndroidNotificationDetails _look(AndroidNotificationCategory kind, {StyleInformation? style, List<AndroidNotificationAction>? actions, bool silent = false}) => AndroidNotificationDetails(
    'messages', 'Messages',
    importance: Importance.high, priority: Priority.high, category: kind, visibility: NotificationVisibility.private, //
    styleInformation: style, actions: actions, silent: silent,
  );

  /// Android shows the quick replies as buttons beside the text field, and asks
  /// to unlock the phone before it lets any of it through.
  static Future<AndroidNotificationAction> _reply(Engine e) async => AndroidNotificationAction(
    'reply', 'Reply',
    inputs: [AndroidNotificationActionInput(label: 'Message', choices: await quickReplies(e.db))],
    cancelNotification: false, semanticAction: SemanticAction.reply, //
  );
  static const _read = AndroidNotificationAction('read', 'Mark as read', semanticAction: SemanticAction.markAsRead);

  /// The last few messages that we have not read, as a small conversation.
  static Future<StyleInformation> _talk(Engine e, Msg m, Chat c, String text) async {
    final names = <String, String>{};
    final all = [for (final x in await e.messages(m.chat, limit: 20)) if (x.id != m.id && x.status == 0 && x.sender != e.uid && x.sender != '' && x.ts <= m.ts) x];
    return MessagingStyleInformation(
      const Person(name: 'You'),
      conversationTitle: c.isGroup ? c.title : null, groupConversation: c.isGroup, //
      messages: [
        for (final x in [...all.take(4).toList().reversed, m])
          Message(x.id == m.id ? text : x.summary, DateTime.fromMillisecondsSinceEpoch(x.ts), Person(key: x.sender, name: names[x.sender] ??= (await e.peer(x.sender))?.label ?? 'Someone')),
      ],
    );
  }

  static final _came = <({String chat, int ts, DateTime at})>[];

  /// Remembers when a message got here.
  static void came(Msg m) {
    _came.add((chat: m.chat, ts: m.ts, at: DateTime.now()));
    if (_came.length > 50) _came.removeAt(0);
  }

  /// Starting us to send a reply also fetches what was waiting. Nobody has seen
  /// that yet, so it must not count as read. Null when nothing new came.
  static int? _seen(String chat, DateTime tapped) {
    final after = [for (final c in _came) if (c.chat == chat && c.at.isAfter(tapped)) c.ts];
    return after.isEmpty ? null : after.reduce(min) - 1;
  }

  /// Newer versions of Android keep a notification that was just answered, until
  /// they have shown the update that says so.
  static Future<void> _clearAnswered(String chat) async {
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // A message that came meanwhile has buttons to answer it, and stays.
      if (_isSending(await _shown(chat))) {
        await clear(chat);
      } else if (i > 0) {
        return;
      }
    }
  }

  static const _sending = 'Sending: ';
  static bool _isSending(ActiveNotification? n) => n?.body?.startsWith(_sending) ?? false;

  /// The notification of [chat], if there is one just now.
  static Future<ActiveNotification?> _shown(String chat) async {
    final now = await _android?.getActiveNotifications().catchError((_) => const <ActiveNotification>[]);
    return now?.where((n) => n.id == _id(chat)).firstOrNull;
  }

  /// Does what was asked in a notification, and says there how it went.
  static Future<void> act(Engine e, String what, String chat, String text, DateTime tapped) async {
    if (ringOf(chat) case final at?) {
      // Woken for this, we may not have noticed yet that it is due.
      await e.sweep();
      for (final m in await e.ringsAt(at)) {
        await e.answerRing(m.id, later: what == 'later' ? App.snooze : null);
      }
      await stopRing(at);
      return plan(e);
    }
    final until = _seen(chat, tapped);
    if (what == 'read') {
      if (await readFromNotice(e, chat, until: until) == Acted.done && until == null) await clear(chat);
      return;
    }
    final went = await replyFromNotice(e, chat, text, until: until);
    if (went == Acted.done) return _clearAnswered(chat);
    // What came in meanwhile has a notification of its own in this place.
    if (await _shown(chat) case final n? when !_isSending(n)) return;
    switch (went) {
      case Acted.done:
        break;
      case Acted.waits:
        await _say(chat, 'Your reply is saved. It goes out when you are back online');
      case Acted.failed:
        await _say(chat, 'Your reply was not sent. Open the chat to try again');
    }
  }

  /// At once, so that nobody taps twice while we are still starting.
  static Future<void> sending(String chat, String text) => _say(chat, '$_sending$text');
  static Future<void> unsure(String chat) => _say(chat, 'Open the chat to see if your reply was sent');

  static Future<void> _say(String chat, String body) async {
    final was = (await _shown(chat))?.title;
    await _n.show(id: _id(chat), title: was ?? 'Tacitly', body: body, payload: chat, notificationDetails: NotificationDetails(android: _look(AndroidNotificationCategory.message, silent: true)));
  }

  static List<({int at, bool capsule, bool ring})>? _planned;
  static Object? _way;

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
    final exact = await punctual(), own = await e.db.get('ringtone') != 'phone';
    if ((exact, own) == _way && listEquals(next, _planned)) return;
    _way = (exact, own);
    // Until all of it is in place, the next change tries again.
    _planned = null;
    for (var i = 0; i < 20; i++) {
      await _n.cancel(id: 10 + i);
    }
    final mode = exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle;
    // Those that call right now have left the list, but not yet the phone.
    final calls = {for (final m in next) if (m.ring) m.at}, now = {for (final m in await e.ringing()) m.ring};
    for (final p in await _n.pendingNotificationRequests()) {
      if (p.id >= _ringId && !{...calls, ...now}.any((at) => p.id == _idOf(at) || p.id == _missedId(at))) await _n.cancel(id: p.id);
    }
    for (final at in calls) {
      await _n.zonedSchedule(
        id: _idOf(at), title: _ringTitle, body: _ringBody, payload: 'ring:$at', //
        // Awake, we are first, and take this one back.
        scheduledDate: TZDateTime.fromMillisecondsSinceEpoch(UTC, at + 2000), androidScheduleMode: mode,
        notificationDetails: NotificationDetails(android: _rings(own: own)),
      );
      await _n.zonedSchedule(
        id: _missedId(at), title: 'Tacitly', body: 'You missed a reminder', payload: 'ring:$at', //
        scheduledDate: TZDateTime.fromMillisecondsSinceEpoch(UTC, at + 2000 + Engine.ringFor.inMilliseconds + 3000), androidScheduleMode: mode,
        notificationDetails: const NotificationDetails(android: _reminders),
      );
    }
    for (final (i, m) in next.where((m) => !m.ring).indexed) {
      await _n.zonedSchedule(
        id: 10 + i, title: 'Tacitly', body: m.capsule ? 'A time capsule can be opened' : 'You wanted to be reminded of a message', //
        // A little later than ourselves, who can say more if we are running.
        scheduledDate: TZDateTime.fromMillisecondsSinceEpoch(UTC, m.at + 15000),
        androidScheduleMode: mode, notificationDetails: const NotificationDetails(android: _reminders),
      );
    }
    _planned = next;
  }

  static const _reminders = AndroidNotificationDetails('reminders', 'Reminders and time capsules', importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.reminder);

  // Above the ids of all chats. They follow from the moment, so that every copy
  // of us knows them.
  static const _ringId = 0x10000000;
  static int _idOf(int at) => _ringId + (at ~/ 1000) % _ringId;
  static int _missedId(int at) => _idOf(at) + _ringId;
  static const _ringTitle = 'A reminder is calling', _ringBody = 'You asked Tacitly to call you now';

  /// Rings like a call until somebody answers. In [front] of our own screen
  /// there is no banner. Android ties a sound to its channel, so there are four.
  static AndroidNotificationDetails _rings({required bool own, bool front = false}) => AndroidNotificationDetails(
    'reminder_calls${own ? '' : '_phone'}${front ? '_open' : ''}', 'Reminders that call${own ? '' : ', with your ringtone'}${front ? ', while Tacitly is open' : ''}',
    sound: own ? const RawResourceAndroidNotificationSound('tacitly_ring') : const UriAndroidNotificationSound('content://settings/system/ringtone'),
    audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    additionalFlags: Int32List.fromList([4]), // Keep ringing until answered or cancelled.
    vibrationPattern: Int64List.fromList([0, 900, 700, 900, 700]),
    actions: const [AndroidNotificationAction('later', 'In 10 minutes'), AndroidNotificationAction('got', 'Got it')],
    importance: front ? Importance.defaultImportance : Importance.max, priority: front ? Priority.defaultPriority : Priority.max, //
    category: AndroidNotificationCategory.reminder, visibility: NotificationVisibility.public,
    fullScreenIntent: !front, ongoing: true, onlyAlertOnce: true, timeoutAfter: Engine.ringFor.inMilliseconds,
  );

  /// Calls about what is due at [at], unless Android has begun to already.
  static Future<void> ring(Engine e, int at, {required bool front}) async {
    if (kIsWeb) return await _off(e) ? null : notice(_ringTitle, _ringBody, tag: 'ring', open: () {}, stay: true);
    if (!isAndroid) return;
    if (!(await _n.pendingNotificationRequests()).any((p) => p.id == _idOf(at))) return;
    await _n.cancel(id: _idOf(at));
    await _n.show(id: _idOf(at), title: _ringTitle, body: _ringBody, payload: 'ring:$at', notificationDetails: NotificationDetails(android: _rings(own: await e.db.get('ringtone') != 'phone', front: front)));
  }

  static Future<void> stopRing(int at) async {
    if (kIsWeb) return unnotice('ring');
    if (!isAndroid) return;
    await _n.cancel(id: _idOf(at));
    await _n.cancel(id: _missedId(at));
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
      notificationDetails: NotificationDetails(android: _look(AndroidNotificationCategory.missedCall, actions: hide || !await mayAnswer(e, chat) ? null : [await _reply(e)])),
    );
  }

  static Future<void> clear(String chat) async {
    if (kIsWeb) return unnotice(chat);
    if (isAndroid) await _n.cancel(id: _id(chat));
  }

  /// [quiet] while we are in another call already, in [front] while our own screen shows it.
  static Future<void> call(Engine e, String call, String from, {required bool video, int more = 0, bool quiet = false, bool front = false}) async {
    if (!isAndroid && !kIsWeb || kIsWeb && await _off(e)) return;
    final hide = await _hide(e);
    final who = hide ? 'Tacitly' : (await e.peer(from))?.label ?? 'Someone';
    // Nobody should answer to people they did not expect.
    final body = '${video ? 'Incoming video call' : 'Incoming call'}${more == 0 ? '' : more == 1 ? ', with 1 other person' : ', with $more other people'}';
    if (kIsWeb) return notice(who, body, tag: 'call', open: () {}, stay: true);
    final payload = await proof(e, call), photo = hide ? null : e.photo(from), color = Tone.forCalls(from);
    if (quiet) {
      return _n.show(
        id: _callId, title: who, body: body, payload: payload, //
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'calls_waiting', 'Calls while you are in a call',
            playSound: false, importance: Importance.max, priority: Priority.max, category: AndroidNotificationCategory.call, //
            actions: const [_no, AndroidNotificationAction('answer', 'End and answer', showsUserInterface: true, titleColor: Color(0xff15803d))],
            largeIcon: photo == null ? null : ByteArrayAndroidBitmap(photo),
            ongoing: true, timeoutAfter: 45000, visibility: NotificationVisibility.public,
          ),
        ),
      );
    }
    // Android's own look for calls: a face, and large buttons to answer or decline.
    if (await Ring.show(
      id: _callId, name: who, body: body, video: video, payload: payload, photo: photo, shown: front, own: await e.db.get('ringtone') != 'phone', //
      letter: hide || who.isEmpty ? '' : who.characters.first.toUpperCase(), back: color.back.toARGB32(), front: color.front.toARGB32(),
      note: !hide && ((await e.peer(from))?.verified ?? false) ? 'Verified by you' : null,
      chat: !hide && await mayAnswer(e, from) ? from : null,
      // A thumb up is no way to decline a call.
      replies: [for (final r in await quickReplies(e.db)) if (RegExp(r'\p{L}', unicode: true).hasMatch(r)) r],
    )) {
      return;
    }
    await _n.show(
      id: _callId, title: who, body: body, payload: payload, //
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'calls', 'Calls',
          sound: const UriAndroidNotificationSound('content://settings/system/ringtone'),
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          additionalFlags: Int32List.fromList([4]), // Keep ringing until answered or cancelled.
          vibrationPattern: Int64List.fromList([0, 900, 700, 900, 700]),
          actions: const [_no, AndroidNotificationAction('answer', 'Answer', showsUserInterface: true)],
          importance: Importance.max, priority: Priority.max, category: AndroidNotificationCategory.call, //
          fullScreenIntent: true, ongoing: true, timeoutAfter: 45000, visibility: NotificationVisibility.public,
        ),
      ),
    );
  }

  static const _no = AndroidNotificationAction('decline', 'Decline', titleColor: Color(0xffb91c1c));

  static Future<void> cancelCall() async {
    if (kIsWeb) return unnotice('call');
    if (!isAndroid) return;
    await Ring.stop();
    await _n.cancel(id: _callId);
  }
}
