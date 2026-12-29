import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as fvod;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/crypto.dart';
import '../core/db.dart';
import '../core/direct.dart';
import '../core/engine.dart';
import '../core/mesh.dart';
import '../core/tones.dart';
import '../core/update.dart';
import 'lan.dart';

export 'lan.dart';

Future<void> initCrypto() {
  FileCipher.load = fvod.init;
  return fvod.init();
}

// Never resetOnError: a passing keystore fault would delete the key, and with it
// everything on this phone.
const _keystore = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false), iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device));

/// The database key lives in the Android Keystore or iOS Keychain.
Future<Db> openDb() async {
  final dir = await getApplicationSupportDirectory();
  final file = File(p.join(dir.path, 'tacitly.db'));
  String? key;
  for (var tries = 0; ; tries++) {
    try {
      key = await _keystore.read(key: 'db');
      break;
    } catch (_) {
      if (tries == 3) rethrow; // Shown as an error. Nothing is deleted.
      await Future<void>.delayed(Duration(milliseconds: 300 << tries));
    }
  }
  if (key == null) {
    // No key means nothing here can be read again, for example after a restore.
    for (final s in ['', '-wal', '-shm', '-journal']) {
      final f = File('${file.path}$s');
      if (await f.exists()) await f.delete();
    }
    final files = Directory(p.join(dir.path, 'files'));
    if (await files.exists()) await files.delete(recursive: true);
    key = randomBytes(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await _keystore.write(key: 'db', value: key);
  }
  final hex = key;
  return Db(
    NativeDatabase.createInBackground(
      file,
      setup: (db) {
        if (db.select('PRAGMA cipher').isEmpty) {
          throw StateError('Refusing to run without database encryption.');
        }
        db.execute("PRAGMA key = \"x'$hex'\"");
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('PRAGMA secure_delete = ON');
        // A power cut must never bring back a key that was used already.
        db.execute('PRAGMA synchronous = FULL');
      },
    ),
  );
}

/// Attachments stay encrypted on disk; their keys are in the database.
class _DiskFiles implements FileStore {
  _DiskFiles(this.dir);
  final Directory dir;
  File _f(String id) => File(p.join(dir.path, p.basename(id)));
  @override
  Future<void> write(String id, Uint8List d) async {
    await dir.create(recursive: true);
    await _f(id).writeAsBytes(d, flush: true);
  }

  @override
  Future<Uint8List?> read(String id) async => await _f(id).exists() ? await _f(id).readAsBytes() : null;
  @override
  Future<void> delete(String id) async {
    if (await _f(id).exists()) await _f(id).delete();
  }

  @override
  Future<Map<String, int>> sizes() async => {
    if (await dir.exists())
      await for (final f in dir.list()) if (f is File) p.basename(f.path): await f.length(), //
  };

  @override
  Future<void> wipe() async {
    if (await dir.exists()) await dir.delete(recursive: true);
    await tidy();
  }
}

Future<FileStore> openFiles(Db db) async =>
    _DiskFiles(Directory(p.join((await getApplicationSupportDirectory()).path, 'files')));

/// Players need a file. It is removed again when [done] is called.
Future<({Uri uri, Future<void> Function() done})> playable(Uint8List data, String mime) async {
  final f = File(p.join((await getTemporaryDirectory()).path, 'play-${newId()}.${mime.contains('webm') ? 'webm' : mime == 'audio/aac' ? 'aac' : 'm4a'}'));
  await f.writeAsBytes(data);
  return (uri: f.uri, done: () async {
    if (await f.exists()) await f.delete();
  });
}

Future<String> recordingPath() async => p.join((await getTemporaryDirectory()).path, 'rec-${newId()}.m4a');
Future<Uint8List> takeRecording(String path) async {
  final f = File(path);
  final d = await f.readAsBytes();
  await f.delete();
  return d;
}

/// Removes unencrypted sound files that a crash left behind.
Future<void> tidy() async {
  try {
    await for (final f in (await getTemporaryDirectory()).list()) {
      if (f is File && RegExp(r'^(play|rec)-').hasMatch(p.basename(f.path))) await f.delete();
    }
    // An update that is installed by now, or was never finished.
    final old = await _updates();
    if (await old.exists()) await old.delete(recursive: true);
  } catch (_) {
    // Tried again at the next start.
  }
  await forgetPicked();
}

/// Removes the copies that choosing a photo or file, or taking one, leaves
/// behind. Not to be called while one is being chosen.
Future<void> forgetPicked() async {
  try {
    await for (final f in (await getTemporaryDirectory()).list()) {
      if (RegExp(r'^(scaled_|file_picker|[0-9a-f]{8}-[0-9a-f]{4}-)').hasMatch(p.basename(f.path))) await f.delete(recursive: true);
    }
  } catch (_) {
    // Tried again at the next start.
  }
}

/// Keeps the recovery phrase out of screenshots and the list of recent apps.
Future<void> secureScreen(bool on) async {
  if (Platform.isAndroid) await _system.invokeMethod('secureScreen', on).catchError((_) {});
}

/// Milliseconds since the phone started, asleep or not. Android only.
Future<int> uptime() async => Platform.isAndroid ? await _system.invokeMethod<int>('uptime') ?? 0 : 0;

/// Asks for the phone's own lock. Null when it has none.
Future<bool?> screenLock() async => Platform.isAndroid ? await _system.invokeMethod<bool>('screenLock').catchError((_) => false) : null;

/// Copies without a preview, and forgets it after a minute. False where only an
/// ordinary copy is possible.
Future<bool> copySecret(String s) async {
  if (!Platform.isAndroid) return false;
  await _system.invokeMethod('copySecret', s);
  return true;
}

String get defaultRelay => const String.fromEnvironment('RELAY');

/// Pasting, dropping and the browser's clock style exist only on the web.
bool? get prefers24 => null;
final dragging = ValueNotifier(false);
const Stream<List<({String name, String mime, int size, Future<Uint8List> Function() read})>> droppedFiles = Stream.empty();

const _system = MethodChannel('tacitly/system');
Future<void> keepAlive({required bool mesh, required bool call}) async {
  if (Platform.isAndroid) await _system.invokeMethod('keepAlive', {'mesh': mesh, 'call': call}).catchError((_) {});
}

Future<bool> phoneLocked() async => Platform.isAndroid && (await _system.invokeMethod<bool>('locked').catchError((_) => false) ?? false);

/// True when the phone is locked, so that only the call may show.
Future<bool> overLockScreen(bool on) async =>
    Platform.isAndroid && (await _system.invokeMethod<bool>('overLockScreen', on).catchError((_) => false) ?? false);

/// Keeps a call that was answered on a locked phone in front. True while locked.
Future<bool> answeredOverLock() async =>
    Platform.isAndroid && (await _system.invokeMethod<bool>('answeredOverLock').catchError((_) => false) ?? false);

Future<void> stayAwake(bool on) async {
  if (Platform.isAndroid) await _system.invokeMethod('stayAwake', on).catchError((_) {});
}

/// Whether leaving the app shrinks it to a small window, and how that looks.
Future<void> setPip({required bool on, required bool leave, required bool muted, required (int, int) shape}) async {
  if (Platform.isAndroid) await _system.invokeMethod('pip', {'on': on, 'leave': leave, 'muted': muted, 'w': shape.$1, 'h': shape.$2}).catchError((_) {});
}

int _turn = 0;

/// Plays a sound of the call where the call itself is heard: at the ear, on the
/// loudspeaker or in headphones. Takes the place of the one before. Once, and
/// [aloud], to try out a ringtone.
Future<void> playTone(Tones? t, {bool aloud = false}) async {
  if (!Platform.isAndroid) return;
  final turn = ++_turn, pcm = await t?.pcm;
  // Another took its place while it was being made.
  if (turn != _turn) return;
  await (t == null ? _system.invokeMethod('quiet') : _system.invokeMethod('tone', {'pcm': pcm, 'rate': Tones.rate, 'loop': t.loop && !aloud, 'aloud': aloud})).catchError((_) {});
}

/// Android allows showing the screen only while a notice says so. False when it
/// did not let us.
Future<bool> screenService(bool on) async =>
    Platform.isAndroid && (await _system.invokeMethod<bool>('screen', on).catchError((_) => false) ?? false);

/// Notices of the browser. Phones have their own.
bool get canNotify => false;
bool get mayNotify => false;
Future<bool> askNotify() async => false;
void notice(String title, String body, {required String tag, required void Function() open, bool stay = false}) {}
void unnotice(String tag) {}
bool get looking => true;

/// Hands an invite on to the installed app. Only from a browser.
bool get onAndroidWeb => false;
void openInApp(String link) {}

typedef Found = ({bool newer, Offer? offer});

/// What the newest release offers. Nothing, if it is not for a phone like this one.
Future<Found> lookForUpdate(Uri server) async {
  final r = await http.get(latest).timeout(const Duration(seconds: 12));
  if (r.statusCode != 200 && r.statusCode != 404) throw const HttpException('no answer');
  final o = r.statusCode == 200 && r.bodyBytes.length < 20000 ? Offer.parse(utf8.decode(r.bodyBytes, allowMalformed: true)) : null;
  final fits = o != null && Platform.isAndroid && (await _system.invokeListMethod<String>('abis').catchError((_) => null) ?? const []).contains(o.abi);
  return (newer: fits && isNewer(o.version, appVersion), offer: fits ? o : null);
}

Future<Directory> _updates() async => Directory(p.join((await getTemporaryDirectory()).path, 'update'));

/// Fetches the new app to where only we can reach it.
class Download {
  Download(this.from, this.size);
  final Uri from;
  final int size;
  final _client = http.Client();
  var _stopped = false;

  /// Returns where it is. It must have exactly the size that was announced.
  Future<String> run(void Function(double) done) async {
    const broken = FormatException('The download did not finish. Check your connection and try again.');
    final dir = await _updates();
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create();
    final f = File(p.join(dir.path, 'tacitly.apk')), out = f.openWrite();
    var n = 0;
    try {
      final r = await _client.send(http.Request('GET', from)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw broken;
      await for (final part in r.stream.timeout(const Duration(seconds: 30))) {
        if ((n += part.length) > size || _stopped) throw broken;
        out.add(part);
        // Written before more is taken in, or a slow phone keeps all of it in memory.
        if (n ~/ 4194304 != (n - part.length) ~/ 4194304) await out.flush();
        done(n / size);
      }
      if (n != size) throw broken;
      await out.close();
      return f.path;
    } catch (_) {
      await out.close().catchError((_) {});
      if (await f.exists()) await f.delete();
      throw broken;
    } finally {
      _client.close();
    }
  }

  void stop() {
    _stopped = true;
    _client.close();
  }
}

/// Opens Android's installer. False when the file is not a newer version of
/// this app from the same maker, in which case it is gone.
Future<bool> installUpdate(String file, Offer o) async => await _system.invokeMethod<bool>('install', {'file': file, 'sha256': o.sha256}) ?? false;

void reloadApp() {}

/// Whether this device can show its screen to others.
bool get canShare => Platform.isAndroid;

/// Gives the loudspeaker, the volume keys and the music back to the phone.
Future<void> callSoundOver() async {
  if (Platform.isAndroid) await _system.invokeMethod('callSoundOver').catchError((_) {});
}

Future<void> closePip() async {
  if (Platform.isAndroid) await _system.invokeMethod('closePip').catchError((_) {});
}

/// What the phone tells us: `pip`, `pipAction`, `unlocked` and `screenEnded`.
void onSystem(void Function(String what, Object? value) f) {
  if (Platform.isAndroid) _system.setMethodCallHandler((c) async => f(c.method, c.arguments));
}

/// Bluetooth LE links, implemented in BleMesh.kt.
class BleTransport extends MeshTransport {
  static const _ch = MethodChannel('tacitly/mesh');
  static const _ev = EventChannel('tacitly/mesh/events');
  final _mtu = <String, int>{};
  StreamSubscription? _sub;

  // What decides how hard we look for others.
  int _level = 100;
  bool _charging = false, _saver = false, _visible = true;
  DateTime _woke = DateTime.now();
  DateTime? _set;
  Timer? _later;
  Object? _last;

  /// Looks harder for a while when somebody opens the app.
  void visible(bool on) {
    if (on && !_visible) _woke = DateTime.now();
    _visible = on;
    _pace();
  }

  /// Android ignores an app that starts looking five times in half a minute.
  void _pace() {
    if (_sub == null) return;
    final now = DateTime.now(), age = now.difference(_woke);
    final p = Pace.of(level: _level, charging: _charging, saver: _saver, visible: _visible, fresh: age.inSeconds < 30, near: _mtu.length);
    meshSaving.value = p.saving;
    _later?.cancel();
    if (age.inSeconds < 30) _later = Timer(const Duration(seconds: 31) - age, _pace);
    if (p == _last) return;
    if (_set != null && now.difference(_set!).inSeconds < 8) {
      _later = Timer(const Duration(seconds: 8), _pace);
      return;
    }
    _last = p;
    _set = now;
    // The numbers are Android's own.
    final scan = switch (p.pace) { Pace.rest => -1, Pace.low => 0, Pace.balanced => 1, Pace.fast => 2 };
    unawaited(_ch.invokeMethod('pace', {'scan': scan, 'links': p.links, 'saving': p.saving}).catchError((_) {}));
  }

  @override
  int mtu(String link) => _mtu[link] ?? 20;

  @override
  Future<void> start() async {
    _sub ??= _ev.receiveBroadcastStream().listen((e) {
      final m = e as Map;
      final link = m['link'] as String?;
      switch (m['t']) {
        case 'up':
          _mtu[link!] = m['mtu'] as int;
          onLink?.call(link, true);
          _pace();
        case 'down':
          _mtu.remove(link);
          onLink?.call(link!, false);
          _pace();
        case 'power':
          _level = m['level'] as int;
          _charging = m['charging'] as bool;
          _saver = m['saver'] as bool;
          _pace();
        case 'data':
          onChunk?.call(link!, m['data'] as Uint8List);
      }
    });
    final problem = await _ch.invokeMethod<String>('start');
    if (problem != null) throw StateError(problem);
    _woke = DateTime.now();
    _last = null;
    _pace();
  }

  @override
  Future<void> send(String link, Uint8List c) => _ch.invokeMethod('send', {'link': link, 'data': c});

  @override
  Future<void> stop() async {
    _later?.cancel();
    meshSaving.value = false;
    await _ch.invokeMethod('stop');
    await _sub?.cancel();
    _sub = null;
    _mtu.clear();
  }
}

/// Looking less for other phones, to spare the battery.
final meshSaving = ValueNotifier(false);
void meshVisible(MeshTransport? t, bool on) {
  if (t is BleTransport) t.visible(on);
}

/// Plays a voice while it still comes in. Returns once it has been heard, or
/// when [stopLive] is called.
const _voice = MethodChannel('tacitly/voice');
Future<void> playLive(Stream<Uint8List> pieces) async {
  await _voice.invokeMethod('start');
  await for (final p in pieces) {
    await _voice.invokeMethod('feed', p);
  }
  await _voice.invokeMethod('end');
}

Future<void> stopLive() async {
  if (Platform.isAndroid) await _voice.invokeMethod('stop').catchError((_) {});
}

/// Destroys the key of the database, which makes it unreadable at once, and then
/// everything else. Android closes the app with it. False where that is not
/// possible and the app has to clean up by itself.
Future<bool> eraseAll() async {
  await _keystore.delete(key: 'db').catchError((_) {});
  return Platform.isAndroid && (await _system.invokeMethod<bool>('erase').catchError((_) => false) ?? false);
}

/// Without its key, what is here cannot be used. The next start begins anew.
Future<void> startOver() async => exit(0);

bool get canLocate => Platform.isAndroid;

/// Where this phone is. Asked for only when someone wants to say so.
Future<({double lat, double lon, int acc})?> whereAmI() async {
  if (!Platform.isAndroid || !await Permission.locationWhenInUse.request().isGranted) return null;
  final r = await _system.invokeListMethod<double>('where').catchError((_) => null);
  return r == null ? null : (lat: r[0], lon: r[1], acc: r[2].round());
}

Future<int?> batteryLeft() async => Platform.isAndroid ? await _system.invokeMethod<int>('battery').catchError((_) => null) : null;

/// A copy of the installed app under a name people recognise.
Future<String?> appFile() async {
  final from = Platform.isAndroid ? await _system.invokeMethod<String>('apk').catchError((_) => null) : null;
  if (from == null) return null;
  final to = File(p.join((await getTemporaryDirectory()).path, 'Tacitly.apk'));
  return (await File(from).copy(to.path)).path;
}

Direct? lanDirect() => Platform.isAndroid ? LanDirect() : null;
Future<void> checkDirect(Direct? d) async {
  if (d is LanDirect) await d.check();
}

MeshTransport? bleTransport() => Platform.isAndroid ? BleTransport() : null;

/// The visible app and the push-triggered background copy may share a process.
/// Only one of them may touch the ratchet state, so they hand over explicitly.
class Handover {
  static const _name = 'tacitly-owner';
  static ReceivePort? _port;

  static Future<Object?> _ask(String q, [int seconds = 6]) async {
    final to = IsolateNameServer.lookupPortByName(_name);
    if (to == null) return null;
    final r = ReceivePort();
    to.send([q, r.sendPort]);
    try {
      return await r.first.timeout(Duration(seconds: seconds));
    } on TimeoutException {
      return null;
    } finally {
      r.close();
    }
  }

  static void _own(bool ui, Future<void> Function() release, void Function() poke) {
    IsolateNameServer.removePortNameMapping(_name);
    final r = _port = ReceivePort();
    IsolateNameServer.registerPortWithName(r.sendPort, _name);
    r.listen((m) async {
      final [String q, SendPort back, ...rest] = m as List;
      if (q == 'act') {
        final [String what, String chat, String text, int tapped, int at] = rest;
        // Whoever asked has given up on us by now, and does it another way.
        if (onAct == null || (DateTime.now().millisecondsSinceEpoch - at).abs() > 4000) return;
        back.send('mine');
        back.send(await onAct!(what, chat, text, DateTime.fromMillisecondsSinceEpoch(tapped)).then((_) => true, onError: (_) => false));
      } else if (q == 'release' && !ui) {
        await release();
        back.send('ok');
      } else if (q == 'decline') {
        onDecline?.call();
        back.send('ok');
      } else {
        poke();
        back.send(ui ? 'ui' : 'bg');
      }
    });
  }

  /// What to do when a call is declined from its notification.
  static void Function()? onDecline;

  /// True when a running copy of the app has taken care of it.
  static Future<bool> decline() async => await _ask('decline') != null;

  /// What to do with an answer written in a notification.
  static Future<void> Function(String what, String chat, String text, DateTime tapped)? onAct;

  /// Leaves something tapped in a notification to the copy that is running.
  /// Null when there is none, and nothing was done. False when it went wrong.
  static Future<bool?> act(String what, String chat, String text, DateTime tapped) async {
    final to = IsolateNameServer.lookupPortByName(_name);
    if (to == null) return null;
    final r = ReceivePort(), said = StreamIterator(r);
    try {
      // Copies of the app with an engine of their own can only pass on plain values.
      to.send(['act', r.sendPort, what, chat, text, tapped.millisecondsSinceEpoch, DateTime.now().millisecondsSinceEpoch]);
      try {
        await said.moveNext().timeout(const Duration(seconds: 5));
      } on TimeoutException {
        return null;
      }
      try {
        await said.moveNext().timeout(const Duration(seconds: 45));
        return said.current as bool;
      } on TimeoutException {
        return false;
      }
    } finally {
      r.close();
    }
  }

  /// The visible app always wins.
  static Future<void> takeForUi(void Function() poke) async {
    await _ask('release', 10); // It may still be starting, and stops at the next step.
    _own(true, () async {}, poke);
  }

  /// False when another copy is alive; it has been told to check for messages.
  static Future<bool> takeForBackground(Future<void> Function() release, void Function() poke) async {
    if (await _ask('poke', 2) != null) return false;
    _own(false, release, poke);
    return true;
  }

  static void release() {
    if (_port == null) return; // Not ours to give away.
    IsolateNameServer.removePortNameMapping(_name);
    _port?.close();
    _port = null;
    onAct = null;
    onDecline = null;
  }
}
