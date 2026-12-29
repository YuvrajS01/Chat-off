import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/calls.dart';
import 'package:tacitly/core/crypto.dart' show newId;
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/models.dart';
import 'package:tacitly/core/tones.dart';

import 'harness.dart';

/// Calls without a microphone or camera, which tests do not have.
class _Quiet extends Calls {
  _Quiet(super.engine) {
    connect = (_) async => throw StateError('no connections here');
  }
  int opened = 0;
  @override
  Future<bool> openMedia() async {
    opened++;
    return true;
  }
}

Future<void> nap() => Future<void>.delayed(const Duration(milliseconds: 400));

void main() {
  late TestServer s;
  setUpAll(() async {
    await initCrypto();
    s = await TestServer.start();
  });
  tearDownAll(() => s.stop());

  Future<List<({bool missed, bool out})>> log(Engine e) async => [for (final m in await e.callLog()) (missed: m.body['missed'] == 1, out: m.sender == e.uid)];

  test('what a call said while we were away is cut down to what still matters', () {
    CallSignal say(String a, {String who = 'u', String dev = 'd', String c = 'c', int? r}) => CallSignal(who, dev, {'c': c, 'a': a, 'r': ?r}, DateTime(2026));
    List<String> left(List<CallSignal> l) => [for (final s in stillTrue(l)) '${s.uid}${s.data['a']}${s.data['r'] ?? ''}'];
    // Only the newest offer, with everything that is not one kept in order.
    expect(left([say('offer', r: 1), say('ice'), say('offer', r: 2), say('ice'), say('now')]), ['uice', 'uoffer2', 'uice', 'unow']);
    expect(left([say('ring'), say('offer', r: 1), say('ice'), say('end')]), ['uring', 'uend']);
    // Nobody speaks for another person, device or call.
    expect(left([say('offer', r: 1), say('end', who: 'v'), say('offer', dev: 'e', r: 2), say('end', c: 'x')]), ['uoffer1', 'vend', 'uoffer2', 'uend']);
    // What follows an end is new.
    expect(left([say('end'), say('ring'), say('offer', r: 1)]), ['uend', 'uring', 'uoffer1']);
  });

  test('hanging up while changing calls never leaves the microphone on', () async {
    // Its own server, as each lets only twenty people sign up in an hour.
    final s = await TestServer.start();
    addTearDown(s.stop);
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final ca = _Quiet(a), cb = _Quiet(b), cc = _Quiet(c);
    for (final x in [ca, cb, cc]) {
      addTearDown(x.dispose);
    }
    await cb.start(a.uid, withVideo: false);
    await until(() => ca.phase == CallPhase.ringing, 'rings');
    await ca.accept();
    await cc.start(a.uid, withVideo: true);
    await until(() => ca.waiting != null, 'waits');
    expect(ca.opened, 1);
    // Before the first call has quite closed.
    final change = ca.answerWaiting();
    await ca.hangUp();
    await change;
    await nap();
    expect([ca.opened, ca.phase, ca.id], [1, CallPhase.idle, null]);
  });

  test('someone who calls during a call waits, and can be declined', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final ca = _Quiet(a), cb = _Quiet(b), cc = _Quiet(c);
    for (final x in [ca, cb, cc]) {
      addTearDown(x.dispose);
    }
    final said = <bool>[];
    ca.onWaiting = said.add;
    await cb.start(a.uid, withVideo: false);
    await until(() => ca.phase == CallPhase.ringing && cb.rung, 'rings');
    await ca.accept();
    final first = ca.id;

    await cc.start(a.uid, withVideo: true);
    await until(() => ca.waiting != null && cc.onAnother, 'waits');
    expect([ca.waiting!.uid, ca.waiting!.video, ca.phase, ca.id, cc.phase], [c.uid, true, CallPhase.active, first, CallPhase.calling]);
    ca.declineWaiting();
    await until(() => cc.phase == CallPhase.idle, 'told no');
    expect([ca.waiting, ca.id, ca.phase, cc.refused], [null, first, CallPhase.active, true]);
    await eventually(() async => (await log(a)).length == 1, 'noted');
    expect((await log(a)).single, (missed: true, out: false));

    // They give up by themselves.
    await cc.start(a.uid, withVideo: false);
    await until(() => ca.waiting != null, 'waits again');
    await cc.hangUp();
    await until(() => ca.waiting == null, 'gives up');
    expect([ca.id, said], [first, [true, false, true, false]]);
  });

  test('answering who waits ends the call before it, and the page never sees a gap', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final ca = _Quiet(a), cb = _Quiet(b), cc = _Quiet(c);
    for (final x in [ca, cb, cc]) {
      addTearDown(x.dispose);
    }
    await cb.start(a.uid, withVideo: false);
    await until(() => ca.phase == CallPhase.ringing, 'rings');
    await ca.accept();
    await cc.start(a.uid, withVideo: true);
    await until(() => ca.waiting != null, 'waits');
    final seen = <CallPhase>{};
    ca.addListener(() => seen.add(ca.phase));
    await ca.answerWaiting();
    expect([ca.id, ca.chat, ca.video, ca.waiting, seen, ca.opened], [cc.id, c.uid, true, null, {CallPhase.active}, 2]);
    await until(() => cb.phase == CallPhase.idle, 'the first is over');
  });

  test('a call that ends lets the next one ring', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C');
    await befriend(a, b);
    await befriend(a, c);
    final ca = _Quiet(a), cb = _Quiet(b), cc = _Quiet(c);
    for (final x in [ca, cb, cc]) {
      addTearDown(x.dispose);
    }
    await cb.start(a.uid, withVideo: false);
    await until(() => ca.phase == CallPhase.ringing, 'rings');
    await ca.accept();
    await cc.start(a.uid, withVideo: false);
    await until(() => ca.waiting != null, 'waits');
    var rang = 0;
    ca.onRing = () => rang++;
    await ca.hangUp();
    expect([ca.phase, ca.caller, ca.waiting, rang], [CallPhase.ringing, c.uid, null, 1]);
    await ca.decline();
    await until(() => cc.phase == CallPhase.idle, 'declined');
  });

  test('a stranger cannot wait, and nobody else can take a waiting call away', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), c = await join(s, 'C'), x = await join(s, 'X');
    await befriend(a, b);
    await befriend(a, c);
    final ca = _Quiet(a), cb = _Quiet(b), cc = _Quiet(c);
    for (final k in [ca, cb, cc]) {
      addTearDown(k.dispose);
    }
    await cb.start(a.uid, withVideo: false);
    await until(() => ca.phase == CallPhase.ringing, 'rings');
    await ca.accept();
    await x.signal(a.uid, {'c': newId(), 'a': 'ring', 'v': 0, 'people': [x.uid]}, ring: true);
    await nap();
    expect(ca.waiting, null);
    await cc.start(a.uid, withVideo: false);
    await until(() => ca.waiting != null, 'waits');
    await b.signal(a.uid, {'c': cc.id, 'a': 'end'});
    await b.signal(a.uid, {'c': cc.id, 'a': 'taken'});
    await nap();
    expect(ca.waiting?.uid, c.uid);
  });

  test('someone who could not be reached finds one missed call, with its real time', () async {
    final a = await join(s, 'A'), b = await join(s, 'B'), x = await join(s, 'X');
    await befriend(a, b);
    // Nothing at B answers that it rings, as when their phone is off.
    final ca = _Quiet(a), got = <CallSignal>[], told = <bool>[];
    addTearDown(ca.dispose);
    b.calls.listen(got.add);
    b.unanswered.listen((m) => told.add(m.video));
    await ca.start(b.uid, withVideo: true);
    await until(() => got.isNotEmpty, 'rings');
    expect(ca.rung, false);
    await ca.hangUp();
    await until(() => got.any((g) => g.data['a'] == 'missed'), 'word is left');
    final m = got.firstWhere((g) => g.data['a'] == 'missed'), then = DateTime.now().subtract(const Duration(hours: 3));
    for (var i = 0; i < 2; i++) {
      await b.missedCall(CallSignal(m.uid, m.device, m.data, then));
    }
    final l = await b.callLog();
    expect([l.length, l.single.body['missed'], l.single.ts, l.single.chat], [1, 1, then.millisecondsSinceEpoch, a.uid]);
    await nap();
    expect(told, [true]);
    // Not from strangers, and not into a group they are not in.
    await b.missedCall(CallSignal(x.uid, 'd', {'c': newId(), 'v': 0}, then));
    await b.missedCall(CallSignal(a.uid, 'd', {'c': newId(), 'v': 0, 'g': 'g:${newId()}'}, then));
    expect(await b.callLog(), hasLength(1));
  });

  test('a rung phone notes a missed call once', () async {
    final a = await join(s, 'A'), b = await join(s, 'B');
    await befriend(a, b);
    final ca = _Quiet(a), cb = _Quiet(b);
    addTearDown(ca.dispose);
    addTearDown(cb.dispose);
    await ca.start(b.uid, withVideo: false);
    await until(() => cb.phase == CallPhase.ringing && ca.rung, 'rings');
    final id = ca.id;
    await ca.hangUp();
    await until(() => cb.phase == CallPhase.idle, 'stops');
    await a.signal(b.uid, {'c': id, 'a': 'missed', 'v': 0}, keep: true);
    await eventually(() async => (await log(b)).isNotEmpty, 'noted');
    await nap();
    expect(await log(b), hasLength(1));
  });

  test('the ringtone of phones is the one worked out here', () async {
    // After a change to it: dart run tool/ringtone.dart
    expect(File('packages/ring/android/src/main/res/raw/tacitly_ring.wav').readAsBytesSync(), await Tones.ring.wav);
  });

  test('tones are whole, not too loud, and end in silence', () async {
    for (final t in Tones.values) {
      final pcm = await t.pcm, wav = await t.wav, d = pcm.buffer.asInt16List();
      final top = d.map((v) => v.abs()).reduce((a, b) => a > b ? a : b);
      expect(d.length, (t.seconds * Tones.rate).round(), reason: t.name);
      expect(top, inInclusiveRange(3000, 32000), reason: '${t.name} peaks at $top');
      expect(d.last.abs(), lessThan(200), reason: t.name);
      expect(wav.length, pcm.length + 44);
      expect(String.fromCharCodes(Uint8List.sublistView(wav, 0, 4)), 'RIFF');
    }
  });
}
