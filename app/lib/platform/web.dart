import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:drift/wasm.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:http/http.dart' as http;
import 'package:vodozemac/vodozemac.dart' as vod;
import 'package:web/web.dart' as web;

import '../core/db.dart';
import '../core/direct.dart';
import '../core/engine.dart';
import '../core/update.dart';
import '../core/mesh.dart';
import '../core/tones.dart';

/// Where this build's files live, such as `/v-abc/`. Empty while developing.
const webBase = String.fromEnvironment('WEB_BASE');

Future<void> initCrypto() => vod.init(wasmPath: '${webBase.isEmpty ? './' : webBase}pkg/');

/// Browser storage is not encrypted by us: any key would sit right next to it.
Future<Db> openDb() async {
  final r = await WasmDatabase.open(
    databaseName: 'tacitly',
    sqlite3Uri: Uri.parse('${webBase}sqlite3.wasm'),
    driftWorkerUri: Uri.parse('${webBase}drift_worker.js'),
  );
  return Db(r.resolvedExecutor);
}

class _DbFiles implements FileStore {
  _DbFiles(this.db);
  final Db db;
  @override
  Future<void> write(String id, Uint8List d) => db.run('INSERT OR REPLACE INTO files VALUES(?,?)', [id, d]);
  @override
  Future<Uint8List?> read(String id) async => (await db.one('SELECT data FROM files WHERE id=?', [id]))?['data'] as Uint8List?;
  @override
  Future<void> delete(String id) => db.run('DELETE FROM files WHERE id=?', [id]);
  @override
  Future<Map<String, int>> sizes() async => {for (final r in await db.all('SELECT id,length(data) AS n FROM files')) r['id'] as String: r['n'] as int};
  @override
  Future<void> wipe() => db.run('DELETE FROM files');
}

Future<FileStore> openFiles(Db db) async => _DbFiles(db);

Future<({Uri uri, Future<void> Function() done})> playable(Uint8List data, String mime) async {
  final url = web.URL.createObjectURL(web.Blob([data.toJS].toJS, web.BlobPropertyBag(type: mime)));
  return (uri: Uri.parse(url), done: () async => web.URL.revokeObjectURL(url));
}

Future<String> recordingPath() async => '';
Future<Uint8List> takeRecording(String path) async {
  final d = (await http.get(Uri.parse(path))).bodyBytes;
  web.URL.revokeObjectURL(path);
  return d;
}

String get defaultRelay {
  const set = String.fromEnvironment('RELAY');
  return set.isEmpty ? web.window.location.origin : set;
}

@JS('Date')
extension type _Date._(JSObject _) implements JSObject {
  external _Date(int y, int m, int d, int h);
  external String toLocaleTimeString();
}

/// Whether this browser's language writes 21:00 rather than 9:00 PM.
bool? get prefers24 => _Date(2020, 0, 1, 21).toLocaleTimeString().contains('21');

/// True while files are being dragged over the page.
final dragging = ValueNotifier(false);

/// Files pasted or dropped onto the page.
final Stream<List<({String name, String mime, int size, Future<Uint8List> Function() read})>> droppedFiles = _watchFiles();

Stream<List<({String name, String mime, int size, Future<Uint8List> Function() read})>> _watchFiles() {
  final out = StreamController<List<({String name, String mime, int size, Future<Uint8List> Function() read})>>.broadcast();
  void take(web.Event e, web.DataTransfer? d) {
    final all = d?.files;
    if (all == null || all.length == 0) return;
    e.preventDefault();
    out.add([
      for (var i = 0; i < all.length; i++)
        if (all.item(i) case final f?) (name: f.name, mime: f.type, size: f.size, read: () async => (await f.arrayBuffer().toDart).toDart.asUint8List()),
    ]);
  }

  Timer? gone;
  final page = web.document;
  page.addEventListener('paste', ((web.ClipboardEvent e) => take(e, e.clipboardData)).toJS);
  page.addEventListener('dragover', ((web.DragEvent e) {
    e.preventDefault(); // Otherwise the browser opens the file instead.
    dragging.value = true;
    // Browsers repeat this event while the pointer is over the page.
    gone?.cancel();
    gone = Timer(const Duration(milliseconds: 250), () => dragging.value = false);
  }).toJS);
  page.addEventListener('drop', ((web.DragEvent e) {
    e.preventDefault();
    gone?.cancel();
    dragging.value = false;
    take(e, e.dataTransfer);
  }).toJS);
  return out.stream;
}

Future<void> tidy() async {
  // Without this a browser short of space may throw the account away.
  await web.window.navigator.storage.persist().toDart.then((_) {}, onError: (_) {});
}

Future<void> forgetPicked() async {}
Future<void> secureScreen(bool on) async {}
Future<int> uptime() async => 0;
Future<bool?> screenLock() async => null;
Future<bool> copySecret(String s) async => false;
Future<void> keepAlive({required bool mesh, required bool call}) async {}
Future<bool> phoneLocked() async => false;
Future<bool> overLockScreen(bool on) async => false;
Future<bool> answeredOverLock() async => false;
Future<void> stayAwake(bool on) async {}
Future<void> setPip({required bool on, required bool leave, required bool muted, required (int, int) shape}) async {}
/// Browsers on phones cannot.
final canShare = (web.window.navigator as JSObject).getProperty<JSObject?>('mediaDevices'.toJS)?.hasProperty('getDisplayMedia'.toJS).toDart ?? false;

Future<void> callSoundOver() async {}
Future<void> closePip() async {}
Future<bool> screenService(bool on) async => true;

final _sounds = <Tones, web.HTMLAudioElement>{};
web.HTMLAudioElement? _playing;
int _turn = 0;

/// Browsers stay silent until someone has clicked on the page once.
Future<void> playTone(Tones? t, {bool aloud = false}) async {
  _playing?.pause();
  final turn = ++_turn;
  if (t == null) return;
  final wav = _sounds.containsKey(t) ? null : await t.wav;
  // Another took its place while it was being made.
  if (turn != _turn) return;
  final a = _playing = _sounds[t] ??= web.HTMLAudioElement()
    ..src = web.URL.createObjectURL(web.Blob([wav!.toJS].toJS, web.BlobPropertyBag(type: 'audio/wav')))
    ..loop = t.loop;
  a.currentTime = 0;
  await a.play().toDart.then((_) {}, onError: (_) {});
}

bool get canNotify => web.window.hasProperty('Notification'.toJS).toDart;
bool get mayNotify => canNotify && web.Notification.permission == 'granted';
Future<bool> askNotify() async => canNotify && (await web.Notification.requestPermission().toDart).toDart == 'granted';

final _notices = <String, web.Notification>{};

/// Shown by the computer itself. Nothing about it leaves this device.
void notice(String title, String body, {required String tag, required void Function() open, bool stay = false}) {
  if (!mayNotify) return;
  unnotice(tag);
  try {
    final n = _notices[tag] = web.Notification(title, web.NotificationOptions(body: body, tag: tag, icon: '${webBase}icons/Icon-192.png', requireInteraction: stay));
    n.onclick = ((web.Event _) {
      web.window.focus();
      n.close();
      open();
    }).toJS;
  } catch (_) {
    // Browsers on phones have them only for installed apps.
  }
}

void unnotice(String tag) => _notices.remove(tag)?.close();

/// Whether the page is in front of someone.
bool get looking => web.document.hasFocus();

bool get onAndroidWeb => web.window.navigator.userAgent.contains('Android');

/// Through the app's own kind of address, which no other app gets to see on the
/// way: it is named, and nothing happens where it is missing.
void openInApp(String link) =>
    web.window.location.href = 'intent://i#${link.split('#').last}#Intent;scheme=tacitly;package=io.github.yuvrajs01.tacitly;end';

void onSystem(void Function(String what, Object? value) f) {}
bool get canLocate => web.window.isSecureContext;
Future<({double lat, double lon, int acc})?> whereAmI() {
  final out = Completer<({double lat, double lon, int acc})?>();
  web.window.navigator.geolocation.getCurrentPosition(
    ((web.GeolocationPosition p) => out.complete((lat: p.coords.latitude, lon: p.coords.longitude, acc: p.coords.accuracy.round()))).toJS,
    ((web.GeolocationPositionError _) => out.complete(null)).toJS,
    web.PositionOptions(enableHighAccuracy: true, timeout: 20000, maximumAge: 60000),
  );
  return out.future;
}

final meshSaving = ValueNotifier(false);
void meshVisible(MeshTransport? t, bool on) {}
Future<void> playLive(Stream<Uint8List> pieces) => pieces.drain();
Future<void> stopLive() async {}
Future<bool> eraseAll() async => false;
Future<void> startOver() async => web.window.location.reload();

Future<int?> batteryLeft() async => null;
Future<String?> appFile() async => null;

Direct? lanDirect() => null;
Future<void> checkDirect(Direct? d) async {}
MeshTransport? bleTransport() => null;

/// Tabs share one database, and only one may use it at a time.
typedef Found = ({bool newer, Offer? offer});

/// Whether the server has another build than the one that is open.
Future<Found> lookForUpdate(Uri server) async {
  final r = await web.window.fetch('/'.toJS, web.RequestInit(cache: 'no-store')).toDart.timeout(const Duration(seconds: 12));
  if (!r.ok) throw StateError('no answer');
  final page = (await r.text().toDart).toDart;
  return (newer: webBase.isNotEmpty && page.contains('/v-') && !page.contains(webBase), offer: null);
}

class Download {
  Download(Uri from, int size);
  Future<String> run(void Function(double) done) => throw UnsupportedError('web');
  void stop() {}
}

Future<bool> installUpdate(String file, Offer o) async => false;
void reloadApp() => web.window.location.reload();

class Handover {
  static void Function()? onDecline;
  static Future<bool> decline() async => false;
  static Future<void> takeForUi(void Function() poke) async {
    final ch = web.BroadcastChannel('tacitly');
    ch.postMessage('taken'.toJS);
    ch.onmessage = ((web.MessageEvent _) {
      ch.close();
      // Leaving the page is the only certain way to stop this copy.
      web.window.location.replace('other-tab.html');
    }).toJS;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  static Future<bool> takeForBackground(Future<void> Function() release, void Function() poke) async => false;
  static Future<void> Function(String what, String chat, String text, DateTime tapped)? onAct;
  static Future<bool?> act(String what, String chat, String text, DateTime tapped) async => null;
  static void release() {}
}
