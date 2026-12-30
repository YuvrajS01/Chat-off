import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/crypto.dart';
import 'package:tacitly/core/db.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/models.dart';

import 'harness.dart';

/// The start of a JPEG of [w] by [h], with [fill] bytes after it.
Uint8List jpeg(int w, int h, {int fill = 40, int seed = 0}) => Uint8List.fromList([
  0xff, 0xd8, 0xff, 0xc0, 0, 17, 8, h >> 8, h & 255, w >> 8, w & 255, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1, //
  ...List.filled(fill, seed),
]);

void main() {
  late TestServer s;
  setUpAll(initCrypto);
  setUp(() async {
    skew = Duration.zero;
    s = await TestServer.start();
  });
  tearDown(() => s.stop());

  test('profile photos reach contacts, now and later', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    final one = jpeg(320, 320, fill: maxPhoto - 21, seed: 1);
    await a.setPhoto(a.uid, one);
    await eventually(() async => b.photo(a.uid) != null, 'largest photo fits an envelope');
    expect(b.photo(a.uid), one);
    // Someone added afterwards gets it too.
    await befriend(c, a);
    await eventually(() async => c.photo(a.uid) != null, 'photo for a new contact');
    await a.setPhoto(a.uid, null);
    await eventually(() async => b.photo(a.uid) == null && c.photo(a.uid) == null, 'taken away');
  });

  test('photos are kept across a restart and in backups', () async {
    final db = Db(NativeDatabase.memory());
    final a = Engine(db: db, files: MemFiles(), phrase: phrase);
    addTearDown(a.close);
    await a.open();
    await a.createAccount(displayName: 'A', srv: s.uri);
    await until(() => a.online && a.problem == null, 'online');
    await a.setPhoto(a.uid, jpeg(300, 300));
    final file = await a.exportBackup();
    final again = newUser().e;
    await again.open();
    await again.createAccount(displayName: '', srv: s.uri, entropy: phrase.decode(a.recoveryPhrase), backup: file);
    expect(again.photo(again.uid), jpeg(300, 300));
  });

  test('an about line reaches contacts, now and later, and ends by itself', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await a.setAbout('📚 Studying');
    await eventually(() async => (await b.peer(a.uid))!.about == '📚 Studying', 'told');
    expect((await b.chat(a.uid))!.peer!.about, '📚 Studying');
    // Someone added afterwards gets it too.
    await befriend(c, a);
    await eventually(() async => (await c.peer(a.uid))!.about == '📚 Studying', 'told later');
    await a.setAbout('🎬 At the movies', time: const Duration(milliseconds: 900));
    await eventually(() async => (await b.peer(a.uid))!.about == '🎬 At the movies', 'changed');
    await eventually(() async => (await b.peer(a.uid))!.about.isEmpty && a.about.now.isEmpty, 'over');
    await a.setAbout('x' * 300);
    expect(a.about.now.length, maxAbout);
    await a.setAbout('');
    await eventually(() async => (await b.peer(a.uid))!.about.isEmpty, 'cleared');
  });

  test('strangers cannot say things about themselves, and old news is ignored', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), m = await join(s, 'M');
    await befriend(a, b);
    final g = await a.createGroup('G', [b.uid]);
    await eventually(() async => await b.group(g) != null, 'group');
    await a.setAbout('new');
    await eventually(() async => (await b.peer(a.uid))!.about == 'new', 'told');
    await b.db.run('UPDATE peers SET about_at=? WHERE uid=?', [DateTime.now().millisecondsSinceEpoch + 60000, a.uid]);
    await a.setAbout('older');
    await a.sendText(b.uid, 'after');
    await eventually(() async => (await texts(b, a.uid)).contains('after'), 'after');
    expect((await b.peer(a.uid))!.about, 'new');
    // Asked to chat, but not accepted.
    await m.addContact(Invite(b.uid, 'B', '${s.uri}', ''));
    await m.db.run("UPDATE peers SET state='contact' WHERE uid=?", [b.uid]);
    await m.setAbout('buy now');
    await m.sendText(b.uid, 'hi');
    await eventually(() async => (await texts(b, m.uid)).contains('hi'), 'request');
    expect((await b.db.one('SELECT about FROM peers WHERE uid=?', [m.uid]))!['about'], '');
  });

  test('calls are listed, counted once missed, and can be forgotten', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.logCall(b.uid, outgoing: true, missed: true);
    await a.logCall(b.uid, outgoing: false, missed: false, seconds: 65, video: true);
    expect(await a.missedCalls(), 0);
    await a.logCall(b.uid, outgoing: false, missed: true);
    expect(await a.missedCalls(), 1);
    expect([for (final m in await a.callLog()) m.body['secs']], [0, 65, 0]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await a.sawCalls();
    expect(await a.missedCalls(), 0);
    await a.sendText(b.uid, 'sorry');
    await a.forgetCalls(b.uid);
    expect(await a.callLog(), isEmpty);
    expect(await texts(a, b.uid), ['sorry']);
  });

  test('space is counted by chat and freed, but not for starred files', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    Future<String> send(String n) => a.sendFile(b.uid, Uint8List(5000), fileName: n, mime: 'text/plain');
    final one = await send('one.txt'), two = await send('two.txt');
    await eventually(() async => (await status(a, one) ?? 0) >= 1 && (await status(a, two) ?? 0) >= 1, 'sent');
    await a.setStarred([two], true);
    final use = (await a.storage()).single;
    expect((use.chat, use.files), (b.uid, 2));
    expect(use.bytes, greaterThanOrEqualTo(10000));
    await a.freeUp(b.uid);
    expect((await a.storage()).single.files, 1);
    // Still at the relay, so it can be fetched again.
    expect((await a.fetchFile((await a.message(one))!)).length, 5000);
    expect((await a.storage()).single.files, 2);
  });

  test('a chat as text has names and words, without what should disappear', () async {
    final a = await join(s, 'Asha'), b = await join(s, 'Ben');
    await befriend(a, b);
    await a.sendText(b.uid, 'tent?');
    await b.sendText(a.uid, 'packed');
    await eventually(() async => (await texts(a, b.uid)).length == 2, 'both');
    await a.setTimer(b.uid, 3600);
    await a.sendText(b.uid, 'gone soon');
    final t = await a.transcript((await a.chat(b.uid))!);
    expect(t, allOf(startsWith('Ben\n'), contains('Asha: tent?'), contains('Ben: packed'), isNot(contains('gone soon'))));
    final g = await a.createGroup('Trip', [b.uid]);
    expect((await a.groupsWith(b.uid)).single.id, g);
  });

  test('only a small JPEG passes for a photo', () {
    expect(cleanPhoto(b64(jpeg(320, 320))), isNotNull);
    expect(cleanPhoto(''), isEmpty);
    expect(cleanPhoto(null), isNull);
    expect(cleanPhoto(7), isNull);
    expect(cleanPhoto(b64(utf8.encode('<svg onload=alert(1)>${' ' * 40}'))), isNull);
    expect(cleanPhoto(b64(jpeg(20000, 20000))), isNull, reason: 'unpacks into gigabytes');
    expect(cleanPhoto(b64(jpeg(320, 320, fill: maxPhoto))), isNull);
  });

  test('group photos: admins only, and people added later get it', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('Trip', [b.uid]);
    await eventually(() async => await b.group(g) != null, 'group arrives');
    await a.setPhoto(g, jpeg(200, 200, seed: 3));
    await eventually(() async => b.photo(g) != null, 'group photo');
    await expectLater(b.setPhoto(g, jpeg(200, 200)), throwsFormatException);
    expect((await infos(b, g)).first.text, 'A changed the group photo');
    await a.updateGroup(g, add: [c.uid]);
    await eventually(() async => c.photo(g) != null, 'photo for a new member');
    expect((await infos(c, g)).where((m) => m.text.contains('photo')), isEmpty);
  });

  test('typing is shown, then stops when the message arrives, and leaves no trace', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.imTyping(b.uid);
    await until(() => b.typingIn(a.uid).contains(a.uid), 'typing');
    await a.sendText(b.uid, 'done');
    await until(() => b.typingIn(a.uid).isEmpty, 'stopped');
    // Turned off, it works in neither direction.
    await b.db.set('no_typing', '1');
    skew = const Duration(seconds: 10);
    await a.imTyping(b.uid);
    await b.imTyping(a.uid);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.typingIn(a.uid), isEmpty);
    expect(a.typingIn(b.uid), isEmpty);
  });

  test('a touch is felt until it is let go, whatever the typing switch says', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await b.db.set('no_typing', '1');
    await a.touch(b.uid, true);
    await until(() => b.touchedIn(a.uid), 'felt');
    expect(b.typingIn(a.uid), isEmpty);
    await a.touch(b.uid, false);
    await until(() => !b.touchedIn(a.uid), 'let go');
    // Quicker than it can be sent, they still arrive in turn.
    a.touch(b.uid, true).ignore();
    await a.touch(b.uid, false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.touchedIn(a.uid), isFalse);
    expect(await b.messages(a.uid), isEmpty);
    await b.block(a.uid);
    await a.touch(b.uid, true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.touchedIn(a.uid), isFalse);
  });

  test('strangers and blocked people cannot show as typing', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await b.block(a.uid);
    await a.imTyping(b.uid);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(b.typingIn(a.uid), isEmpty);
  });

  test('pinned first, archived until something new arrives', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    await a.sendText(b.uid, '1');
    await a.sendText(c.uid, '2');
    expect((await a.chats()).first.id, c.uid);
    await a.setPinned(b.uid, true);
    expect((await a.chats()).first.id, b.uid);
    await a.setArchived(c.uid, true);
    expect((await a.chat(c.uid))!.archived, true);
    await c.sendText(a.uid, 'hey');
    await eventually(() async => !(await a.chat(c.uid))!.archived, 'back from the archive');
    // A muted chat stays put away.
    await a.setMuted(c.uid, true);
    await a.setArchived(c.uid, true);
    await c.sendText(a.uid, 'hey again');
    await eventually(() async => (await texts(a, c.uid)).contains('hey again'), 'arrives');
    expect((await a.chat(c.uid))!.archived, true);
    // Until the quiet is over.
    await a.setMuted(c.uid, true, time: const Duration(milliseconds: 400));
    expect((await a.chat(c.uid))!.muted, true);
    await c.sendText(a.uid, 'still quiet');
    await eventually(() async => (await texts(a, c.uid)).contains('still quiet'), 'arrives quietly');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(((await a.chat(c.uid))!.muted, (await a.chat(c.uid))!.mutedUntil), (false, 0));
    await c.sendText(a.uid, 'morning');
    await eventually(() async => !(await a.chat(c.uid))!.archived, 'back after the quiet');
  });

  test('a chat marked as unread waits, and nobody is told', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final id = await b.sendText(a.uid, 'dinner?');
    await eventually(() async => (await a.chat(b.uid))!.unread == 1, 'arrives');
    await a.markRead(b.uid);
    await eventually(() async => await status(b, id) == 3, 'read');
    await a.markUnread(b.uid);
    final c = (await a.chat(b.uid))!;
    expect((c.waiting, c.later, c.unread), (true, true, 0));
    expect(await status(b, id), 3);
    await a.markRead(b.uid);
    expect((await a.chat(b.uid))!.waiting, false);
  });

  test('finding a day, and what came next', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final ids = [for (final t in ['one', 'two', 'three']) await a.sendText(b.uid, t)];
    const day = 86400000;
    final start = DateTime(2026, 3, 1).millisecondsSinceEpoch;
    for (final (i, d) in [0, 5, 9].indexed) {
      await a.db.run('UPDATE msgs SET ts=? WHERE id=?', [start + d * day + 1000, ids[i]]);
    }
    Future<String?> from(int d) async => (await a.firstFrom(b.uid, start + d * day))?.id;
    expect([await from(-3), await from(0), await from(1), await from(9)], [ids[0], ids[0], ids[1], ids[2]]);
    // Nothing since then, so the last thing said.
    expect(await from(20), ids[2]);
    expect(await a.firstFrom('nobody', 0), isNull);
    final first = (await a.firstFrom(b.uid, 0))!;
    expect((await a.after(first))!.id, ids[1]);
  });

  test('notes to self stay on our own devices', () async {
    final a = await join(s, 'A');
    final chat = await a.notes();
    final id = await a.sendText(chat, 'milk');
    expect(await status(a, id), 3);
    expect((await a.chats()).single.title, 'Notes to self');
    expect((await a.chats()).single.unread, 0);
    // Our other device gets them as well.
    final b = newUser().e;
    await b.open();
    final code = await b.startLinking(s.uri);
    await until(() => b.online, 'waiting');
    await eventually(() async => await b.db.get('fallback_at') != null, 'keys');
    await a.linkDevice(code);
    await until(() => b.phase == Phase.ready && b.online, 'linked');
    expect(await texts(b, a.uid), ['milk']);
    await b.sendText(b.uid, 'eggs');
    await eventually(() async => (await texts(a, a.uid)).length == 2, 'synced');
    await b.setPinned(b.uid, true);
    await eventually(() async => (await a.chats()).single.pinned, 'flags synced');
    await a.setPhoto(a.uid, jpeg(100, 100));
    await eventually(() async => b.photo(a.uid) != null, 'photo synced');
    await a.edit(id, 'oat milk');
    await eventually(() async => (await texts(b, a.uid)).contains('oat milk'), 'edit synced');
    await a.deleteForEveryone(id);
    await eventually(() async => (await b.message(id))?.kind == 'deleted', 'delete synced');
    // A device that lost its session still gets what it could not read.
    await b.db.run('DELETE FROM sessions');
    await a.sendText(a.uid, 'bread');
    await eventually(() async => (await texts(b, a.uid)).contains('bread'), 'sent again after a lost session');
    await eventually(() async => (await a.db.all('SELECT * FROM jobs')).isEmpty, 'nothing left over');
    expect(await a.db.all('SELECT * FROM jobs'), isEmpty);
  });

  test('forwarding copies text and files under a new key', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(b, c);
    await a.sendText(b.uid, 'pass it on');
    final data = Uint8List.fromList(List.generate(5000, (i) => i & 255));
    await a.sendFile(b.uid, data, fileName: 'x.bin', mime: 'application/octet-stream');
    await eventually(() async => (await b.media(a.uid)).length == 1 && (await texts(b, a.uid)).length == 1, 'arrive');
    for (final m in (await b.messages(a.uid)).reversed.where((m) => m.kind != 'info')) {
      await b.forward(m, c.uid);
    }
    await eventually(() async => (await c.media(b.uid)).length == 1 && (await texts(c, b.uid)).length == 1, 'forwarded');
    final f = (await c.media(b.uid)).single;
    expect(f.forwarded, true);
    expect(await c.fetchFile(f), data);
    expect(f.body['blob'], isNot((await b.media(a.uid)).single.body['blob']));
    expect((f.body['key'] as Map)['k'], isNot(((await b.media(a.uid)).single.body['key'] as Map)['k']));
  });

  test('a contact with a new device is pointed out', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final moved = newUser().e;
    await moved.open();
    await moved.createAccount(displayName: 'B', srv: s.uri, entropy: phrase.decode(b.recoveryPhrase));
    await until(() => moved.online && moved.problem == null, 'restored');
    await a.sendText(b.uid, 'still you?');
    await eventually(() async => (await infos(a, b.uid)).any((m) => m.text == 'B started using a new device'), 'notice');
    expect((await infos(a, b.uid)).where((m) => m.text.contains('new device')).length, 1);
  });

  test('nobody can pass for our own notes', () async {
    final a = await join(s, 'A'), b = await join(s, 'Notes  to-self');
    await befriend(a, b);
    expect((await a.chat(b.uid))!.title, 'Notes  to-self (someone else)');
    final g = await b.createGroup('notes to self', [a.uid]);
    await eventually(() async => await a.group(g) != null, 'group');
    expect((await a.chat(g))!.title, 'notes to self (someone else)');
    expect((await a.chat(await a.notes()))!.title, notesTitle);
  });

  test('someone unblocked learns that our photo is gone', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    await a.setPhoto(a.uid, jpeg(100, 100));
    await eventually(() async => b.photo(a.uid) != null, 'photo');
    await a.block(b.uid);
    await a.setPhoto(a.uid, null);
    await a.rename('Asha');
    await a.block(b.uid, on: false);
    await eventually(() async => b.photo(a.uid) == null && (await b.peer(a.uid))!.name == 'Asha', 'caught up');
  });

  test('deleting a chat takes its draft and photo along', () async {
    final a = await join(s, 'A');
    final g = await a.createGroup('Trip', []);
    await a.setPhoto(g, jpeg(100, 100));
    a.setDraft(g, 'half a thought');
    await a.leaveGroup(g);
    await a.deleteChat(g);
    expect(a.photo(g), isNull);
    expect(a.draft(g), isEmpty);
    expect(await a.db.all('SELECT * FROM photos WHERE id=?', [g]), isEmpty);
  });

  test('what was sent does not come back as a draft', () async {
    final a = await join(s, 'Asha');
    await eventually(() async => await a.db.get('fallback_at') != null, 'settled');
    a.setDraft(a.uid, 'hello');
    // A slow disk: the emptied box is written down while the text is on its way.
    final gate = Completer<void>();
    final busy = a.db.transaction(() => gate.future);
    a.setDraft(a.uid, '');
    final sent = a.sendText(a.uid, 'hello');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await busy;
    await sent;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await a.db.get('drafts'), isNull);
  });

  test('drafts survive a restart', () async {
    final db = Db(NativeDatabase.memory());
    final a = Engine(db: db, files: MemFiles(), phrase: phrase);
    addTearDown(a.close);
    await a.open();
    await a.createAccount(displayName: 'A', srv: s.uri);
    a.setDraft(a.uid, 'unfinished');
    await eventually(() async => (await a.db.getJson('drafts'))[a.uid] == 'unfinished', 'written down');
    a.setDraft(a.uid, '');
    await eventually(() async => await a.db.get('drafts') == null, 'gone');
  });

  test('text sent just before the app closes is not lost', () async {
    final db = Db(NativeDatabase.memory());
    final a = Engine(db: db, files: MemFiles(), phrase: phrase);
    addTearDown(a.close);
    await a.open();
    await a.createAccount(displayName: 'A', srv: s.uri);
    final chat = await a.notes();
    // Something else keeps the engine busy, as sending to a large group does.
    final gate = Completer<void>();
    final busy = a.db.transaction(() => gate.future);
    a.setDraft(chat, 'half a thought');
    final sent = [a.sendText(chat, 'one'), a.sendText(chat, 'two')];
    gate.complete();
    await busy;
    await eventually(() async => '${(await a.db.getJson('drafts'))[chat]}'.contains('two') || (await texts(a, chat)).contains('two'), 'on disk either way');
    await Future.wait(sent);
    expect(await texts(a, chat), ['one', 'two']);
    await eventually(() async => (await a.db.getJson('drafts'))[chat] == 'half a thought', 'only the real draft is left');
  });

  test('message progress and search in one chat', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final g = await a.createGroup('G', [b.uid, c.uid]);
    await eventually(() async => await b.group(g) != null && await c.group(g) != null, 'group');
    final id = await a.sendText(g, 'dinner at eight');
    await a.sendText(b.uid, 'dinner?');
    await eventually(() async => (await texts(b, g)).isNotEmpty, 'arrives');
    await b.markRead(g);
    await eventually(() async => (await a.progress(id))[b.uid] == 3 && (await a.progress(id))[c.uid] == 2, 'progress');
    expect((await a.search('dinner')).length, 2);
    expect((await a.search('dinner', chat: g)).single.id, id);
  });
}
