import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/tones.dart';

import '../test/harness.dart';

/// How long common things take with 30,000 messages in an encrypted database.
/// Not a test that can fail, but numbers to compare before and after a change:
///
///     flutter test tool/speed_test.dart
class Counted extends Db {
  Counted(super.e);
  int reads = 0, writes = 0;
  @override
  Future<List<Map<String, dynamic>>> all(String sql, [List<Object?> a = const []]) {
    reads++;
    return super.all(sql, a);
  }

  @override
  Future<void> run(String sql, [List<Object?> a = const []]) {
    writes++;
    return super.run(sql, a);
  }
}

Counted open(String path) => Counted(NativeDatabase.createInBackground(File(path), setup: prepare));

void prepare(Database d) {
  d.execute("PRAGMA key = \"x'${'ab' * 32}'\"");
  d.execute('PRAGMA journal_mode = WAL');
  d.execute('PRAGMA secure_delete = ON');
}

// ignore: avoid_print
void say(String s) => print(s);

Future<void> time(String what, Future<void> Function() f, {int n = 15, Duration rest = Duration.zero}) async {
  final all = <int>[];
  for (var i = 0; i < n; i++) {
    if (rest > Duration.zero) await Future<void>.delayed(rest);
    final w = Stopwatch()..start();
    await f();
    all.add(w.elapsedMicroseconds);
  }
  all.sort();
  say('${what.padRight(34)} ${(all[n ~/ 2] / 1000).toStringAsFixed(2).padLeft(7)} ms, at worst ${(all.last / 1000).toStringAsFixed(2)}');
}

/// The longest this thread was kept from anything else while [f] ran.
Future<void> held(String what, Future<void> Function() f) async {
  var done = false, worst = 0;
  final clock = Stopwatch()..start(), all = Stopwatch()..start();
  final beat = () async {
    while (!done) {
      clock.reset();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      worst = max(worst, clock.elapsedMilliseconds);
    }
  }();
  await f();
  final took = all.elapsedMilliseconds;
  done = true;
  await beat;
  say('${what.padRight(34)} ${'$took'.padLeft(7)} ms, holds up the page for $worst ms');
}

void main() {
  setUpAll(initCrypto);
  test('speed', () async {
    final s = await TestServer.start(), dir = await Directory('${Directory.current.path}/.cache/speed').create(), path = '${dir.path}/t.db';
    addTearDown(() => dir.delete(recursive: true));
    addTearDown(s.stop);
    final db = open(path), e = Engine(db: db, files: MemFiles(), phrase: phrase);
    await e.open();
    await e.createAccount(displayName: 'Asha', srv: s.uri);
    await until(() => e.online, 'online');
    final b = await join(s, 'Ben');
    await befriend(e, b);
    final r = Random(1), now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction(() async {
      for (var k = 0; k < 60; k++) {
        final id = k == 0 ? b.uid : b64(randomBytes(32)), n = k == 0 ? 12000 : 305;
        if (k > 0) {
          await db.run("INSERT INTO peers(uid,name,state) VALUES(?,?,'contact')", [id, 'Person $k']);
          await db.run("INSERT INTO chats(id,kind,last) VALUES(?,'dm',?)", [id, now - k * 1000]);
        }
        for (var i = 0; i < n; i++) {
          await db.run("INSERT INTO msgs(id,chat,sender,ts,kind,body,status) VALUES(?,?,?,?,'text',?,3)", [newId(), id, i.isEven ? id : e.uid, now - (n - i) * 60000, '{"text":"message $i ${'word ' * (3 + r.nextInt(20))}"}']);
        }
      }
    });
    await time('list of chats', e.chats);
    await time('newest 60 messages', () => e.messages(b.uid));
    var had = await e.messages(b.uid, limit: 1500);
    await time('1500 messages again', () async => had = await e.messages(b.uid, limit: 1500, had: had));
    await time('one more page after 1500', () => e.messages(b.uid, skip: 1500));
    await time('reminders that ring', e.ringing);
    await time('sweep', e.sweep);
    await time('search, a common word', () => e.search('word'));
    await time('search, nothing found', () => e.search('zebra'));
    await time('send, now and then', () => e.sendText(b.uid, 'hello'), rest: const Duration(milliseconds: 200));
    await time('send, one after another', () => e.sendText(b.uid, 'hello'), n: 25);
    await Future<void>.delayed(const Duration(seconds: 2));
    db.reads = db.writes = 0;
    final id = await e.sendText(b.uid, 'count me');
    await eventually(() async => (await status(e, id))! >= 2, 'delivered');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    say('one message sent and delivered: ${db.reads} reads, ${db.writes} writes');

    // As after a night without a connection.
    e.relay!.stop();
    for (var i = 0; i < 200; i++) {
      await b.sendText(e.uid, 'burst $i');
    }
    await eventually(() async => await b.db.one('SELECT 1 AS x FROM jobs') == null, 'sent', seconds: 30);
    db.reads = db.writes = 0;
    final w = Stopwatch()..start();
    e.reconnect();
    await eventually(() async => (await e.messages(b.uid, limit: 1)).first.text == 'burst 199', 'all', seconds: 30);
    say('catching up on 200 messages: ${w.elapsedMilliseconds} ms, ${db.reads} reads, ${db.writes} writes');

    final file = Uint8List(20 << 20);
    late ({Uint8List data, Map<String, String> key}) l;
    await held('lock a file of 20 MB', () async => l = await FileCipher.lock(file));
    await held('unlock it', () => FileCipher.unlock(l.data, l.key));
    await held('make the dial tone', () => Tones.dial.pcm);
    final kp = await Seal.newKey(), msg = randomBytes(600);
    await held('seal 50 messages', () async {
      for (var i = 0; i < 50; i++) {
        await Seal.seal(kp.public, msg);
      }
    });
    await e.close();
    await b.close();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
