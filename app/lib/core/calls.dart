import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'crypto.dart';
import 'engine.dart';
import 'models.dart';

enum CallPhase { idle, ringing, calling, active }

class _Leg {
  _Leg(this.uid, this.device, this.pc);
  final String uid, device;
  final RTCPeerConnection pc;
  final renderer = RTCVideoRenderer();
  final early = <RTCIceCandidate>[]; // candidates that beat the description
  final outbox = <Map<String, dynamic>>[];
  bool described = false, offered = false, connected = false, eased = false;
  Timer? flush, gone;
}

/// One call at a time, with up to four people connected directly to each other.
class Calls extends ChangeNotifier {
  Calls(this.engine) {
    _sub = engine.calls.listen(receive);
  }

  /// One person's signals are handled strictly in order. Otherwise a network
  /// candidate could overtake the offer it belongs to and be lost.
  Future<void> receive(CallSignal s) {
    final last = _queue[s.uid] ?? Future<void>.value();
    return _queue[s.uid] = last.then((_) => _signal(s)).catchError((Object e) => debugPrint('call: $e'));
  }

  final _queue = <String, Future<void>>{};

  static const maxPeople = 4;

  final Engine engine;
  late final StreamSubscription _sub;

  CallPhase phase = CallPhase.idle;
  String? chat;
  String? caller; // who is ringing us
  bool video = false, micOn = true, cameraOn = false, speaker = false, relayOnly = false;
  String? error; // shown once, also during a call
  DateTime? startedAt;
  final local = RTCVideoRenderer();
  bool _localReady = false;

  String? _id;
  bool _outgoing = false;
  MediaStream? _stream;
  Future<bool>? _media; // done once the camera and microphone are open
  String _callerDevice = '';
  List<String> _people = [];
  final _legs = <String, _Leg>{};
  Timer? _timeout;
  DateTime _since = DateTime.now(); // when it began to ring

  /// People brought in after the call began: what they call themselves, and who
  /// brought them. For someone brought in, this is everybody but the caller.
  final guests = <String, ({String name, String by, bool first})>{}; // first: there before us
  String? _adding; // whom we are bringing in
  final _asked = <String>{}; // who still has to agree
  Completer<bool>? _agreed;
  final _waits = <String, Timer>{};

  /// Whoever is being brought in and has not joined yet.
  String? get expected => phase != CallPhase.active ? null : guests.keys.where((u) => _waits.containsKey(u) && !_legs.containsKey(u)).firstOrNull;
  bool get addingNow => _adding != null;
  bool get canAdd => phase == CallPhase.active && startedAt != null && _adding == null && expected == null && _legs.length + 1 < maxPeople;

  /// Everyone else who is in the call or on the way.
  List<String> get people => List.unmodifiable(_people);

  /// The people we are connected to, with their video.
  List<({String uid, RTCVideoRenderer video, bool connected})> get others => [
    for (final l in _legs.values) (uid: l.uid, video: l.renderer, connected: l.connected),
  ];

  void Function()? onRing, onStopRing;

  Future<void> _tell(String uid, String action, {String dev = '', Map<String, dynamic> more = const {}, bool ring = false}) =>
      engine.signal(uid, {'c': _id, 'a': action, ...more}, dev: dev, ring: ring);

  Future<void> start(String chatId, {required bool withVideo}) async {
    if (phase != CallPhase.idle) return;
    final g = await engine.group(chatId);
    final people = g == null ? [chatId] : [for (final m in g.members) if (m.uid != engine.uid) m.uid];
    if (people.length + 1 > maxPeople) {
      error = 'Calls work for up to $maxPeople people.';
      return notifyListeners();
    }
    _id = newId();
    _since = DateTime.now();
    chat = chatId;
    video = withVideo;
    _outgoing = true;
    _people = people;
    error = null;
    phase = CallPhase.calling;
    notifyListeners();
    if (!await (_media = openMedia())) return;
    for (final u in people) {
      await _tell(u, 'ring', ring: true, more: {
        'v': withVideo ? 1 : 0,
        'people': [engine.uid, ...people],
        if (g != null) 'g': chatId,
      });
    }
    _timeout = Timer(const Duration(seconds: 45), () {
      if (phase == CallPhase.calling) hangUp();
    });
  }

  Future<void> accept() async {
    if (phase != CallPhase.ringing) return;
    onStopRing?.call();
    _timeout?.cancel();
    phase = CallPhase.active;
    notifyListeners();
    unawaited(engine.signal(engine.uid, {'c': _id, 'a': 'taken'}));
    if (!await (_media = openMedia())) return;
    // The caller may have vanished before we picked up.
    _timeout = Timer(const Duration(seconds: 45), () {
      if (_legs.isEmpty) hangUp();
    });
    // Everyone already in the call answers this with an offer.
    for (final u in [..._people]) {
      // The mark says that we know how to join a call that is under way.
      await _tell(u, 'accept', dev: u == caller ? _callerDevice : '', more: {'x': 1});
    }
  }

  Future<void> decline() async {
    if (phase != CallPhase.ringing) return;
    unawaited(engine.signal(engine.uid, {'c': _id, 'a': 'taken'}));
    await _tell(caller!, 'decline', dev: _callerDevice);
    await _finish(missed: true);
  }

  Future<void> hangUp() async {
    if (phase == CallPhase.idle) return;
    if (phase == CallPhase.ringing) return decline();
    for (final u in [..._people]) {
      await _tell(u, 'end');
    }
    await _finish(missed: startedAt == null);
  }

  /// Whether this very device is in the call with us.
  bool isHere(String uid, String device) => _legs[uid]?.device == device && _legs[uid]!.connected;

  /// Whether [uid] has answered.
  bool joined(String uid) => _legs.containsKey(uid);

  /// Forgets group members who never answered. True once nobody is left ringing.
  bool _settled() {
    if (DateTime.now().difference(_since) > const Duration(seconds: 60)) _people.removeWhere((u) => !joined(u));
    return _people.every(joined);
  }

  /// Brings a contact into the call. Everybody in it agrees first, so that they
  /// expect the new person, and so that nobody is left out by an older version.
  Future<void> add(String who) async {
    final call = _id, p = await engine.peer(who);
    if (_id != call || !canAdd || p == null || p.state != 'contact' || _people.contains(who)) return;
    void stop(String why) {
      error = why;
      notifyListeners();
    }

    if (!_settled()) return stop('Wait until everyone has answered.');
    if (_people.length + 1 >= maxPeople) return stop('Calls work for up to $maxPeople people.');
    _adding = who;
    guests[who] = (name: p.name, by: engine.uid, first: false);
    final here = [..._people], agreed = _agreed = Completer<bool>();
    _asked
      ..clear()
      ..addAll(here);
    notifyListeners();
    for (final u in here) {
      await _tell(u, 'add', dev: _legs[u]?.device ?? '', more: {'u': who, 'n': p.name});
    }
    final ok = await agreed.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
    // Ended, or taken back, while we asked.
    if (_id != call || _adding != who) return;
    if (!ok) {
      final silent = _asked.firstOrNull, name = silent == null ? '' : await nameOf(silent);
      await _takeBack(who);
      return stop(silent == null ? '${p.label} can’t join this call right now.' : 'Nobody was added. $name may need to update Tacitly first.');
    }
    _people.add(who);
    engine.callGuests.add(who);
    _wait(who, 50);
    notifyListeners();
    await _tell(who, 'ring', ring: true, more: {
      'v': video ? 1 : 0,
      'people': [engine.uid],
      'with': [for (final u in here) {'u': u, 'n': (await engine.peer(u))?.name ?? guests[u]?.name ?? ''}],
    });
  }

  /// Stops ringing whoever we are bringing in.
  Future<void> stopAdding() async {
    final who = _adding;
    if (who == null) return;
    await _tell(who, 'end');
    await _takeBack(who);
  }

  /// What to call someone in this call: as we know them, or as whoever brought
  /// them in does.
  Future<String> nameOf(String u) async {
    final p = await engine.peer(u);
    final n = p != null && p.isContact ? p.label : guests[u]?.name ?? p?.label ?? '';
    return n.isEmpty ? 'Someone' : n;
  }

  /// The person we wanted to bring in is not coming, and the others hear of it.
  Future<void> _takeBack(String who) async {
    if (_adding == who) _adding = null;
    _forget(who);
    notifyListeners();
    for (final u in [..._people]) {
      await _tell(u, 'unadd', dev: _legs[u]?.device ?? '', more: {'u': who});
    }
  }

  void _forget(String who) {
    _waits.remove(who)?.cancel();
    if (_legs.containsKey(who)) return;
    guests.remove(who);
    engine.callGuests.remove(who);
    _people.remove(who);
  }

  void _wait(String who, int seconds) {
    _waits.remove(who)?.cancel();
    _waits[who] = Timer(Duration(seconds: seconds), () async {
      _waits.remove(who);
      if (_legs.containsKey(who)) return;
      if (_adding != who) {
        _forget(who);
        return notifyListeners();
      }
      final name = await nameOf(who);
      await stopAdding();
      error = '$name didn’t answer.';
      notifyListeners();
    });
  }

  /// Someone in the call wants to bring in one of their contacts.
  Future<void> _expect(String from, String device, String who, String name) async {
    // Asked for first, so that nothing can change between the checks and the answer.
    final blocked = (await engine.peer(who))?.state == 'blocked';
    final ok = !blocked && phase == CallPhase.active && isHere(from, device) && _adding == null && expected == null && _settled() && !_people.contains(who) &&
        who != engine.uid && _people.length + 1 < maxPeople;
    if (ok) {
      _people.add(who);
      guests[who] = (name: name, by: from, first: false);
      engine.callGuests.add(who);
      _wait(who, 75);
      notifyListeners();
    }
    await _tell(from, 'added', dev: device, more: {'u': who, 'ok': ok ? 1 : 0});
  }

  void toggleMic() {
    micOn = !micOn;
    for (final t in _stream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = micOn;
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (!video) return;
    cameraOn = !cameraOn;
    for (final t in _stream?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = cameraOn;
    }
    notifyListeners();
  }

  Future<void> flipCamera() async {
    final t = _stream?.getVideoTracks();
    if (t != null && t.isNotEmpty) await Helper.switchCamera(t.first);
  }

  Future<void> toggleSpeaker() async {
    speaker = !speaker;
    await Helper.setSpeakerphoneOn(speaker);
    notifyListeners();
  }

  /// Turns on the microphone, and the camera when this is a [video] call.
  Future<bool> openMedia() async {
    try {
      if (!_localReady) {
        await local.initialize();
        _localReady = true;
      }
      _stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': video ? {
          'facingMode': 'user', 'frameRate': 30,
          // In a group each person's video is sent several times over.
          if (_people.length > 1) ...{'width': 640, 'height': 360} else ...{'width': 1280, 'height': 720},
        } : false,
      });
      local.srcObject = _stream;
      _sharp = video && _people.length == 1;
      micOn = true;
      cameraOn = video;
      if (!kIsWeb) {
        speaker = video;
        await Helper.setSpeakerphoneOn(speaker);
      }
      notifyListeners();
      return true;
    } catch (_) {
      error = video ? 'Allow the camera and microphone to make video calls.' : 'Allow the microphone to make calls.';
      await hangUp();
      return false;
    }
  }

  bool _sharp = false; // the camera was opened for one other person

  /// A picture made for one person is too much to send to several.
  Future<void> _ease() async {
    if (!_sharp || _legs.length < 2) return;
    for (final l in _legs.values.toList()) {
      if (l.eased || !l.connected) continue;
      l.eased = true;
      try {
        for (final s in await l.pc.getSenders()) {
          if (s.track?.kind != 'video') continue;
          final p = s.parameters;
          for (final e in p.encodings ?? const <RTCRtpEncoding>[]) {
            e
              ..scaleResolutionDownBy = 2
              ..maxBitrate = 800000;
          }
          await s.setParameters(p);
        }
      } catch (e) {
        debugPrint('ease: $e'); // Only costs bandwidth.
      }
    }
  }

  Future<_Leg?> _leg(String uid, String device) async {
    // Connecting first would leave the other side without our sound and picture.
    final call = _id;
    if (!(await _media ?? false)) return null;
    final servers = await engine.iceServers().catchError((_) => <Map<String, dynamic>>[]);
    // A direct connection shows our internet address. Fellow group members we
    // never added get the relay's instead, when there is one.
    final canRelay = servers.any((s) => '${s['urls']}'.contains('turn'));
    final stranger = !((await engine.peer(uid))?.isContact ?? false);
    final pc = await createPeerConnection({
      'iceServers': servers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      if (relayOnly || (stranger && canRelay)) 'iceTransportPolicy': 'relay',
    });
    if (_id != call) {
      await pc.close(); // The call ended meanwhile.
      return null;
    }
    final l = _legs[uid] = _Leg(uid, device, pc);
    await l.renderer.initialize();
    for (final t in _stream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await pc.addTrack(t, _stream!);
    }
    pc
      ..onTrack = (e) {
        if (e.streams.isNotEmpty) {
          if (kIsWeb) {
            l.renderer.srcObject = e.streams.first;
          } else if (e.track.kind == 'video') {
            // By track, not by stream: Android tells us about the track a moment
            // before it knows the stream, and asking for the stream in between
            // leaves the picture black for the whole call.
            l.renderer
                .setSrcObject(stream: e.streams.first, trackId: e.track.id)
                .catchError((Object _) {}); // the call ended meanwhile
          }
        }
        notifyListeners();
      }
      ..onIceCandidate = (c) {
        if (c.candidate == null) return;
        l.outbox.add(c.toMap() as Map<String, dynamic>);
        // Grouped, because each batch is a separately encrypted message.
        l.flush ??= Timer(const Duration(milliseconds: 150), () {
          l.flush = null;
          final batch = [...l.outbox];
          l.outbox.clear();
          _tell(uid, 'ice', dev: device, more: {'ice': batch});
        });
      }
      ..onConnectionState = (s) async {
        if (_legs[uid] != l) return;
        if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          l.connected = true;
          l.gone?.cancel();
          l.gone = null;
          startedAt ??= DateTime.now();
          _waits.remove(uid)?.cancel();
          if (_adding == uid) _adding = null;
          notifyListeners();
          unawaited(_ease());
        } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          l.connected = false;
          _watch(l, 20);
          notifyListeners();
        } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          l.connected = false;
          _watch(l, 20);
          if (l.offered) {
            await _offer(l, restart: true);
          } else {
            await _tell(uid, 'restart', dev: device);
          }
        }
      };
    _watch(l, 45);
    return l;
  }

  /// Gives a silent connection a while to come back, then lets that person go.
  /// Without this a crashed phone would leave our microphone on for good.
  void _watch(_Leg l, int seconds) => l.gone ??= Timer(Duration(seconds: seconds), () async {
    if (_legs[l.uid] != l || l.connected) return;
    unawaited(_tell(l.uid, 'end', dev: l.device));
    await _left(l.uid);
  });

  /// Someone is no longer in the call. It ends with the last of them.
  Future<void> _left(String uid) async {
    final l = _legs[uid];
    if (l != null) await _close(l);
    _people.remove(uid);
    if (_adding == uid) _adding = null;
    _forget(uid);
    // Whoever they were bringing in is not coming either.
    for (final g in [...guests.entries]) {
      if (g.value.by == uid && _waits.containsKey(g.key)) _forget(g.key);
    }
    // Nor do we need the agreement of someone who has gone.
    if (_asked.remove(uid) && _asked.isEmpty && _agreed?.isCompleted == false) _agreed!.complete(true);
    if (_people.isEmpty) return _finish(missed: startedAt == null);
    if (_legs.isEmpty && startedAt != null) return hangUp();
    notifyListeners();
  }

  Future<void> _offer(_Leg l, {bool restart = false}) async {
    l.offered = true;
    final o = await l.pc.createOffer(restart ? {'iceRestart': true} : {});
    await l.pc.setLocalDescription(o);
    await _tell(l.uid, 'offer', dev: l.device, more: {'sdp': o.sdp});
  }

  Future<void> _described(_Leg l) async {
    l.described = true;
    for (final c in l.early) {
      await _candidate(l, c);
    }
    l.early.clear();
  }

  /// A bad candidate, such as one for a connection we already replaced, must
  /// not stop the ones after it.
  Future<void> _candidate(_Leg l, RTCIceCandidate c) => l.pc.addCandidate(c).catchError((Object e) => debugPrint('candidate: $e'));

  Future<void> _signal(CallSignal s) async {
    final d = s.data, action = d['a'], from = s.uid;
    if (action == 'ring') return _ring(s);
    if (d['c'] != _id || phase == CallPhase.idle) return;
    if (from == engine.uid) {
      // Another of our own devices picked up or declined.
      if (action == 'taken' && phase == CallPhase.ringing) await _finish(log: false);
      return;
    }
    if (!_people.contains(from)) return;

    switch (action) {
      case 'accept':
        if (phase == CallPhase.ringing || _legs.containsKey(from)) return;
        if (_adding == from && d['x'] != 1) {
          // Their version would connect to us and to nobody else.
          final name = await nameOf(from);
          await stopAdding();
          error = '$name has to update Tacitly to join this call.';
          return notifyListeners();
        }
        _timeout?.cancel();
        phase = CallPhase.active;
        notifyListeners();
        final l = await _leg(from, s.device);
        if (l != null) await _offer(l);
      case 'offer':
        if (phase != CallPhase.active) return;
        var l = _legs[from];
        final restart = l != null && l.described;
        if (l != null && !restart && l.offered) {
          // Both sides offered at once: the smaller id wins.
          if (engine.uid.compareTo(from) < 0) return;
          await _close(l);
          l = null;
        }
        l ??= await _leg(from, s.device);
        if (l == null) return;
        await l.pc.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, 'offer'));
        await _described(l);
        final a = await l.pc.createAnswer();
        await l.pc.setLocalDescription(a);
        await _tell(from, 'answer', dev: s.device, more: {'sdp': a.sdp});
      case 'answer':
        final l = _legs[from];
        if (l == null || l.device != s.device) return;
        await l.pc.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, 'answer'));
        await _described(l);
      case 'ice':
        final l = _legs[from];
        if (l == null || l.device != s.device) return;
        for (final c in (d['ice'] as List).take(50)) {
          final k = RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, c['sdpMLineIndex'] as int?);
          if (l.described) {
            await _candidate(l, k);
          } else if (l.early.length < 200) {
            l.early.add(k);
          }
        }
      case 'add':
        // Only from the device that is in the call with us.
        if (isHere(from, s.device)) await _expect(from, s.device, d['u'] as String, d['n'] as String);
      case 'added':
        if (_adding != d['u'] || !isHere(from, s.device) || _agreed?.isCompleted != false) return;
        if (d['ok'] == 1) {
          if (_asked.remove(from) && _asked.isEmpty) _agreed!.complete(true);
        } else {
          _asked.clear();
          _agreed!.complete(false);
        }
      case 'unadd':
        final who = d['u'] as String;
        if (!isHere(from, s.device) || guests[who]?.by != from || !_waits.containsKey(who)) return;
        _forget(who);
        notifyListeners();
      case 'restart':
        final l = _legs[from];
        if (l != null && l.device == s.device) await _offer(l, restart: true);
      case 'decline' || 'busy' || 'end':
        final l = _legs[from];
        if (l != null && action != 'end' && l.device != s.device) return;
        if (l == null && _adding == from) {
          final name = await nameOf(from);
          await _takeBack(from);
          error = action == 'busy' ? '$name is on another call.' : '$name can’t join now.';
          return notifyListeners();
        }
        if (action == 'busy' && _people.length == 1) error = 'They are on another call.';
        if (phase == CallPhase.ringing && from == caller) return _finish(missed: true);
        await _left(from);
    }
  }

  Future<void> _ring(CallSignal s) async {
    final d = s.data;
    final g = d['g'] as String?;
    final late = DateTime.now().difference(s.sentAt) > const Duration(seconds: 50);
    if (late) return engine.logCall(g ?? s.uid, outgoing: false, missed: true, video: d['v'] == 1);
    if (s.uid == engine.uid) return;
    if (phase != CallPhase.idle) {
      // Calling each other at the same moment counts as picking up.
      // So does being brought into the call that keeps them from answering ours.
      if (phase == CallPhase.calling && g == null && chat == s.uid && (d['with'] != null || engine.uid.compareTo(s.uid) > 0)) {
        final mine = video;
        await _closeMedia();
        _reset();
        _begin(s, g);
        // Nobody else can turn a voice call of ours into one with our camera.
        video = video && mine;
        return accept();
      }
      if (phase == CallPhase.calling && g == null && chat == s.uid) return;
      await engine.signal(s.uid, {'c': d['c'], 'a': 'busy'}, dev: s.device);
      return engine.logCall(g ?? s.uid, outgoing: false, missed: true, video: d['v'] == 1);
    }
    _begin(s, g);
    onRing?.call();
    _timeout = Timer(const Duration(seconds: 45), () => _finish(missed: true));
    notifyListeners();
  }

  void _begin(CallSignal s, String? g) {
    final d = s.data;
    _id = d['c'] as String;
    _outgoing = false;
    caller = s.uid;
    _callerDevice = s.device;
    chat = g ?? s.uid;
    video = d['v'] == 1;
    error = null;
    _people = [
      for (final p in (d['people'] as List).take(maxPeople))
        if (p != engine.uid) p as String,
    ];
    if (!_people.contains(s.uid)) _people.add(s.uid);
    _since = DateTime.now();
    for (final p in (d['with'] as List? ?? const []).take(maxPeople - 2)) {
      final u = p['u'] as String;
      if (_people.contains(u) || u == engine.uid) continue;
      _people.add(u);
      guests[u] = (name: p['n'] as String, by: s.uid, first: true);
      engine.callGuests.add(u);
    }
    phase = CallPhase.ringing;
  }

  Future<void> _close(_Leg l) async {
    if (_legs[l.uid] == l) _legs.remove(l.uid);
    l.flush?.cancel();
    l.gone?.cancel();
    await l.pc.close();
    l.renderer.srcObject = null;
    await l.renderer.dispose();
  }

  Future<void> _closeMedia() async {
    for (final l in _legs.values.toList()) {
      await _close(l);
    }
    for (final t in _stream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _stream?.dispose();
    _stream = null;
    _media = null;
    if (_localReady) local.srcObject = null;
  }

  void _reset() {
    _timeout?.cancel();
    phase = CallPhase.idle;
    _id = null;
    chat = caller = null;
    startedAt = null;
    _people = [];
    guests.clear();
    engine.callGuests.clear();
    for (final t in _waits.values) {
      t.cancel();
    }
    _waits.clear();
    _adding = null;
    _asked.clear();
    if (_agreed?.isCompleted == false) _agreed!.complete(false);
    _agreed = null;
    _sharp = false;
  }

  Future<void> _finish({bool missed = false, bool log = true}) async {
    if (phase == CallPhase.idle) return;
    onStopRing?.call();
    final c = chat!;
    final secs = startedAt == null ? 0 : DateTime.now().difference(startedAt!).inSeconds;
    final out = _outgoing, v = video;
    _reset();
    notifyListeners();
    await _closeMedia();
    if (log) await engine.logCall(c, outgoing: out, missed: missed, seconds: secs, video: v);
  }

  @override
  void dispose() {
    _sub.cancel();
    _closeMedia();
    super.dispose();
  }
}
