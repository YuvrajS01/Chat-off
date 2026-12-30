import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/mesh.dart';
import 'package:tacitly/core/models.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

Future<void> initCrypto() async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  HttpOverrides.global = null; // flutter_test blocks real sockets by default
  FileCipher.load = _load;
  await _load();
}

Future<void> _load() => vod.init(libraryPath: '${Directory.current.path}/.cache/');

final phrase = Phrase(File('assets/words.txt').readAsStringSync().trim().split('\n'));

class MemFiles implements FileStore {
  final m = <String, Uint8List>{};
  @override
  Future<void> write(String id, Uint8List d) async => m[id] = d;
  @override
  Future<Uint8List?> read(String id) async => m[id];
  @override
  Future<void> delete(String id) async => m.remove(id);
  @override
  Future<Map<String, int>> sizes() async => {for (final e in m.entries) e.key: e.value.length};
  @override
  Future<void> wipe() async => m.clear();
}

/// The real Go relay, built once per test run and started on a free port.
class TestServer {
  TestServer._(this._p, this.uri, this.dir, this._port);
  Process _p;
  final Uri uri;
  final Directory dir;
  final int _port;

  static Future<Process> _spawn(int port, String dir, [Map<String, String> env = const {}]) async {
    final p = await Process.start('${Directory.current.path}/.cache/relay', [], environment: {'TACITLY_ADDR': '127.0.0.1:$port', 'TACITLY_DATA': dir, ...env});
    unawaited(p.stdout.drain<void>());
    unawaited(p.stderr.drain<void>());
    for (var i = 0; i < 100; i++) {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        return p;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }
    throw StateError('relay did not start');
  }

  static Future<TestServer> start([Map<String, String> env = const {}]) async {
    final s = await ServerSocket.bind('127.0.0.1', 0);
    final port = s.port;
    await s.close();
    final dir = await Directory.systemTemp.createTemp('tacitly-test');
    return TestServer._(await _spawn(port, dir.path, env), Uri.parse('http://127.0.0.1:$port'), dir, port);
  }

  Future<void> down() async {
    _p.kill();
    await _p.exitCode;
  }

  /// Keeps connections open without answering, like a phone that lost its signal.
  void freeze(bool on) => _p.kill(on ? ProcessSignal.sigstop : ProcessSignal.sigcont);

  Future<void> up() async => _p = await _spawn(_port, dir.path);

  Future<void> stop() async {
    await down();
    await dir.delete(recursive: true);
  }

  /// Everything the relay has on disk, to check what it could possibly know.
  Future<String> dump() async {
    final out = StringBuffer();
    await for (final f in dir.list(recursive: true)) {
      if (f is File) out.write(latin1.decode(await f.readAsBytes()));
    }
    return out.toString();
  }
}

class User {
  User(this.e, this.files);
  final Engine e;
  final MemFiles files;
}

Duration skew = Duration.zero;

/// Engines a test has closed by itself. One that worked on the clock of a widget
/// test can only be closed while that clock runs, so not again afterwards.
final closed = <Engine>{};

User newUser() {
  final f = MemFiles();
  final e = Engine(db: Db(NativeDatabase.memory()), files: f, phrase: phrase, clock: () => DateTime.now().add(skew));
  addTearDown(() async => closed.contains(e) ? null : await e.close());
  return User(e, f);
}

Future<Engine> join(TestServer s, String name) async {
  final u = newUser();
  await u.e.open();
  await u.e.createAccount(displayName: name, srv: s.uri);
  await until(() => u.e.online && u.e.problem == null, '$name online');
  // Keys are published right after connecting; adding someone needs them.
  await eventually(() async => await u.e.db.get('fallback_at') != null, '$name keys');
  return u.e;
}

Future<void> befriend(Engine a, Engine b) async {
  await a.addContact(await b.invite());
  await eventually(() async => (await a.peer(b.uid))?.state == 'contact' && (await b.peer(a.uid))?.state == 'contact', 'contacts');
}

Future<void> until(bool Function() f, String what) => eventually(() async => f(), what);

Future<void> eventually(Future<bool> Function() f, String what, {int seconds = 10}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!await f()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for: $what');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<List<String>> texts(Engine e, String chat) async =>
    [for (final m in (await e.messages(chat)).reversed) if (m.kind == 'text') m.text];
Future<int?> status(Engine e, String id) async => (await e.message(id))?.status;
Future<List<Msg>> infos(Engine e, String chat) async => [for (final m in await e.messages(chat)) if (m.kind == 'info') m];

/// A radio with nobody in reach.
class NoRadio extends MeshTransport {
  @override
  int mtu(String link) => 100;
  @override
  Future<void> send(String link, Uint8List chunk) async {}
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

/// There is no phone here to ring or to notify, so every such request is
/// answered with nothing, or with no.
void quietPhone(WidgetTester tester) {
  tester.binding.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) => handler?.call(message) ?? Future.value(channel.startsWith('flutter/') ? null : const StandardMethodCodec().encodeSuccessEnvelope(channel == 'tacitly/ring' ? false : null));
  AndroidFlutterLocalNotificationsPlugin.registerWith();
}
