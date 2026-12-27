
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/models.dart';

import 'harness.dart';

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async {
    skew = Duration.zero;
    s = await TestServer.start();
  });
  tearDown(() => s.stop());

  test('link a browser: history, sync both ways, revoke', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.sendText(b.uid, 'before linking');
    final w = newUser().e;
    await w.open();
    final code = await w.startLinking(s.uri);
    await eventually(() async => await w.db.get('fallback_at') != null, 'web keys');
    await a.linkDevice(code);
    await until(() => w.phase == Phase.ready && w.online, 'linked');
    expect(w.uid, a.uid);
    expect(w.isPrimary, isFalse);
    expect(await texts(w, b.uid), ['before linking']);

    await a.sendText(b.uid, 'from phone');
    await eventually(() async => (await texts(w, b.uid)).contains('from phone'), 'phone to web');
    final id = await w.sendText(b.uid, 'from web');
    await eventually(() async => (await texts(a, b.uid)).contains('from web') && (await texts(b, a.uid)).contains('from web'), 'web to both');
    await b.sendText(a.uid, 'reply');
    await eventually(() async => (await texts(a, b.uid)).contains('reply') && (await texts(w, b.uid)).contains('reply'), 'reply to both');
    await w.markRead(b.uid);
    await eventually(() async => (await a.chat(b.uid))!.unread == 0, 'read state synced');
    expect(await status(w, id), greaterThanOrEqualTo(1));

    // Marked for later on one device, for how long it is quiet, and seen to on the other.
    await a.markUnread(b.uid);
    await a.setMuted(b.uid, true, time: const Duration(hours: 1));
    await eventually(() async => (await w.chat(b.uid))!.later && (await w.chat(b.uid))!.mutedUntil > 0, 'flags synced');
    expect((await w.chat(b.uid))!.mutedUntil, (await a.chat(b.uid))!.mutedUntil);
    await w.setAbout('🌴 On holiday');
    await eventually(() async => a.about.now == '🌴 On holiday' && (await b.peer(a.uid))!.about == '🌴 On holiday', 'about, from the browser');
    await w.markRead(b.uid);
    await eventually(() async => !(await a.chat(b.uid))!.waiting, 'seen to');
    expect((await a.chat(b.uid))!.muted, true);

    await a.revokeDevice(w.device);
    await until(() => w.phase == Phase.signedOut, 'signed out');
    expect(await w.db.all('SELECT * FROM msgs'), isEmpty);
    await b.sendText(a.uid, 'after revoke');
    await eventually(() async => (await texts(a, b.uid)).contains('after revoke'), 'phone still works');
  });

  test('recover on a new phone from phrase and backup', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.sendText(b.uid, 'keep me');
    final words = a.recoveryPhrase;
    final backup = await a.exportBackup();
    final n = newUser().e;
    await n.open();
    await expectLater(
      n.createAccount(displayName: '', srv: s.uri, entropy: randomBytes(16), backup: backup),
      throwsA(anything),
    );
    await n.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(words), backup: backup);
    await until(() => n.online, 'online');
    expect((await b.peers('contact')).single.uid, n.uid);
    expect(n.name, 'A');
    expect(await texts(n, b.uid), ['keep me']);
    await until(() => a.phase == Phase.signedOut, 'old phone signed out');
    await n.sendText(b.uid, 'new phone');
    await eventually(() async => (await texts(b, n.uid)).contains('new phone'), 'new to b');
    await b.sendText(n.uid, 'welcome back');
    await eventually(() async => (await texts(n, b.uid)).contains('welcome back'), 'b to new');
  });

  test('a lost session heals and missed messages are repeated', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.sendText(b.uid, 'one');
    await b.sendText(a.uid, 'two');
    await eventually(() async => (await texts(a, b.uid)).length == 2 && (await texts(b, a.uid)).length == 2, 'warm session');
    await b.db.run('DELETE FROM sessions');
    await a.sendText(b.uid, 'three');
    await eventually(() async => (await texts(b, a.uid)).contains('three'), 'healed');
    expect((await texts(b, a.uid)).where((t) => t == 'three').length, 1);
  });

  test('deleting an account erases it from the relay', () async {
    final a = await join(s, 'A');
    final u = a.uid;
    await a.deleteAccount();
    expect(a.phase, Phase.fresh);
    final b = await join(s, 'B');
    expect(() => b.relay!.request({'t': 'get_user', 'uid': u}), throwsA(anything));
  });

  test('a busy relay is reported, then retried', () async {
    for (var i = 0; i < 20; i++) {
      await join(s, 'U$i'); // The relay allows 20 new accounts an hour per address.
    }
    final e = newUser().e;
    await e.open();
    await e.createAccount(displayName: 'Late', srv: s.uri);
    await until(() => e.problem == 'rate', 'reported');
    await s.down();
    await s.up(); // Clears the limit.
    await until(() => e.online && e.problem == null, 'registered');
  });
}
