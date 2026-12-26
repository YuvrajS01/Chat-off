import 'dart:js_interop';
import 'dart:typed_data';

import 'package:drift/wasm.dart';
import 'package:http/http.dart' as http;
import 'package:vodozemac/vodozemac.dart' as vod;
import 'package:web/web.dart' as web;

import '../core/db.dart';
import '../core/engine.dart';
import '../core/mesh.dart';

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

Future<void> keepAlive({required bool mesh, required bool call}) async {}
Future<void> overLockScreen(bool on) async {}
MeshTransport? bleTransport() => null;

/// Tabs share one database, and only one may use it at a time.
class Handover {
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

  static Future<bool> takeForBackground(Future<void> Function() release) async => false;
  static void release() {}
}
