import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'crypto.dart';
import 'engine.dart';
import 'models.dart';

enum CallPhase { idle, ringing, calling, active }

class _Leg {
  _Leg(this.uid, this.device, this.pc, this.key);
  final String uid, device;
  final String key; // tells this connection from an earlier one with the same person
  final RTCPeerConnection pc;
  final renderer = RTCVideoRenderer();
  final early = <RTCIceCandidate>[]; // candidates that beat the description
  final outbox = <Map<String, dynamic>>[];
  bool described = false, offered = false, connected = false, eased = false;
  bool met = false; // was connected at least once
  bool cam = true, mic = true; // what they say they are sending
  int round = 0; // counts our offers, so that a late answer to an old one is noticed
  DateTime? tried;
  Timer? flush, gone, nudge;

  /// Was here, and is not just now.
  bool get lost => met && !connected;
}

/// Someone else in the call.
typedef Person = ({String uid, RTCVideoRenderer video, bool connected, bool met, bool cam, bool mic});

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
  bool front = true; // which camera
  bool _away = false; // the app is out of sight, where phones stop the camera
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
  bool get canAdd => phase == CallPhase.active && startedAt != null && _adding == null && expected == null && _legs.values.where((l) => !l.lost).length + 1 < maxPeople;

  /// Everyone else who is in the call or on the way.
  List<String> get people => List.unmodifiable(_people);

  /// The people we are connected to, with their video.
  List<Person> get others => [
    for (final l in _legs.values) (uid: l.uid, video: l.renderer, connected: l.connected, met: l.met, cam: l.cam, mic: l.mic),
  ];

  void Function()? onRing;
  void Function(bool answered)? onStopRing;

  /// Never fails: a call must go on, or end, whether or not this gets through.
  Future<void> _tell(String uid, String action, {String dev = '', Map<String, dynamic> more = const {}, bool ring = false}) =>
      engine.signal(uid, {'c': _id, 'a': action, ...more}, dev: dev, ring: ring).catchError((Object e) => debugPrint('call: $e'));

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
      if (_legs.isEmpty) hangUp();
    });
  }

  Future<void> accept() async {
    if (phase != CallPhase.ringing) return;
    onStopRing?.call(true);
    _timeout?.cancel();
    _since = DateTime.now();
    phase = CallPhase.active;
    notifyListeners();
    unawaited(_tell(engine.uid, 'taken'));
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
    unawaited(_tell(engine.uid, 'taken'));
    unawaited(_tell(caller!, 'decline', dev: _callerDevice));
    await _finish(missed: true);
  }

  Future<void> hangUp() async {
    if (phase == CallPhase.idle) return;
    if (phase == CallPhase.ringing) return decline();
    // Not waited for. Without a connection that would keep us in the call.
    for (final u in [..._people]) {
      unawaited(_tell(u, 'end'));
    }
    await _finish(missed: startedAt == null);
  }

  /// Whether this very device is in the call with us.
  bool isHere(String uid, String device) => _legs[uid]?.device == device && _legs[uid]!.connected;

  /// Whether [uid] has answered.
  bool joined(String uid) => _legs.containsKey(uid);

  /// Whether someone was here and has lost their connection.
  bool isLost(String uid) => _legs[uid]?.lost ?? false;

  /// Forgets group members who never answered. True once nobody but [who] is left ringing.
  bool _settled(String who) {
    if (DateTime.now().difference(_since) > const Duration(seconds: 60)) _people.removeWhere((u) => !joined(u));
    return _people.every((u) => u == who || joined(u));
  }

  /// The group this call belongs to, if everybody in it and [who] are members.
  Future<GroupState?> _groupWith(String who) async {
    final g = chat == null ? null : await engine.group(chat!);
    return g != null && g.has(who) && _legs.values.every((l) => l.uid == who || g.has(l.uid)) ? g : null;
  }

  /// Who can be brought in: members of the group who are missing, or have lost
  /// their connection, and contacts.
  Future<({List<Peer> missing, List<Peer> contacts})> candidates() async {
    bool here(String u) => u == engine.uid || joined(u) && !isLost(u);
    final missing = <String, Peer>{};
    for (final u in {..._people, ..._been, for (final m in (chat == null ? null : await engine.group(chat!))?.members ?? const <Member>[]) m.uid}) {
      final p = here(u) ? null : await engine.peer(u);
      if (p != null && p.state != 'blocked' && (p.isContact || await _groupWith(u) != null)) missing[u] = p;
    }
    return (missing: [...missing.values], contacts: [for (final p in await engine.peers('contact')) if (!here(p.uid) && !missing.containsKey(p.uid)) p]);
  }

  final _been = <String>{}; // everyone who has been in this call

  /// Lets go of a connection that is dead or about to be replaced. The person
  /// is not told, as they may still be trying to come back.
  Future<void> _drop(String who) async {
    final l = _legs.remove(who);
    if (l != null) await _close(l);
  }

  /// Brings someone into the call, or back into it. Everybody in it agrees
  /// first, so that they expect the person, and so that nobody is left out by
  /// an older version.
  Future<void> add(String who) async {
    final call = _id, p = await engine.peer(who), g = await _groupWith(who);
    if (_id != call || !canAdd || p == null || p.state == 'blocked' || !p.isContact && g == null) return;
    if (joined(who) && !isLost(who)) return;
    void stop(String why) {
      error = why;
      notifyListeners();
    }

    if (!_settled(who)) return stop('Wait until everyone has answered.');
    if (_people.where((u) => u != who).length + 1 >= maxPeople) return stop('Calls work for up to $maxPeople people.');
    _adding = who;
    _people.remove(who);
    unawaited(_drop(who));
    guests[who] = (name: p.name, by: engine.uid, first: false);
    // Someone who has lost their connection cannot agree to anything.
    final here = [for (final u in _people) if (!isLost(u)) u], agreed = _agreed = Completer<bool>();
    _asked
      ..clear()
      ..addAll(here);
    if (here.isEmpty) agreed.complete(true);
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
      'people': [engine.uid, if (g != null) ...here],
      // Members of a group know each other from there.
      if (g != null) 'g': g.id else 'with': [for (final u in here) {'u': u, 'n': (await engine.peer(u))?.name ?? guests[u]?.name ?? ''}],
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
    await _alone();
  }

  /// Ends the call when there is nobody left in it.
  Future<void> _alone() async {
    if (phase == CallPhase.active && startedAt != null && _people.isEmpty) await _finish();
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
        notifyListeners();
        return _alone();
      }
      final name = await nameOf(who);
      await stopAdding();
      error = '$name didn’t answer.';
      notifyListeners();
    });
  }

  /// Someone in the call wants to bring a person into it, or back into it.
  Future<void> _expect(String from, String device, String who, String name) async {
    // Asked for first, so that nothing can change between the checks and the answer.
    final blocked = (await engine.peer(who))?.state == 'blocked';
    var ok = !blocked && phase == CallPhase.active && isHere(from, device) && who != engine.uid && who != from;
    // Lost to them but not to us: there is nothing for us to do.
    if (!ok || !(_people.contains(who) && joined(who) && !isLost(who))) {
      ok = ok && _adding == null && (expected == null || expected == who) && _settled(who) && _people.where((u) => u != who).length + 1 < maxPeople;
      if (ok) {
        _people.remove(who);
        unawaited(_drop(who));
        _people.add(who);
        guests[who] = (name: name, by: from, first: false);
        engine.callGuests.add(who);
        _wait(who, 75);
        notifyListeners();
      }
    }
    await _tell(from, 'added', dev: device, more: {'u': who, 'ok': ok ? 1 : 0});
  }

  void toggleMic() {
    micOn = !micOn;
    for (final t in _stream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = micOn;
    }
    _say();
    notifyListeners();
  }

  /// Whether others can see us just now.
  bool get _seen => cameraOn && !_away && !_starved;
  bool _starved = false; // the browser has stopped the camera

  /// Tells the others whether to expect sound and picture, so that they see our
  /// face or name instead of a frozen or black picture.
  void _say([_Leg? to]) {
    for (final l in to == null ? _legs.values : [to]) {
      if (l.connected) unawaited(_tell(l.uid, 'now', dev: l.device, more: {'cam': _seen ? 1 : 0, 'mic': micOn ? 1 : 0}));
    }
  }

  void _shutter() {
    for (final t in _stream?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = cameraOn && !_away;
    }
    _say();
    notifyListeners();
  }

  /// The app went out of sight, or came back. Our camera never runs unseen.
  void hidden(bool away) {
    if (_away == away) return;
    _away = away;
    if (video && _stream != null) _shutter();
  }

  Future<void> toggleCamera() async {
    if (!video) return;
    cameraOn = !cameraOn;
    _shutter();
  }

  Future<void> flipCamera() async {
    final t = _stream?.getVideoTracks();
    if (t == null || t.isEmpty) return;
    front = await Helper.switchCamera(t.first);
    notifyListeners(); // Only our own face is shown as in a mirror.
  }

  Future<void> toggleSpeaker() async {
    speaker = !speaker;
    await Helper.setSpeakerphoneOn(speaker);
    notifyListeners();
  }

  /// Turns on the microphone, and the camera when this is a [video] call.
  Future<bool> openMedia() async {
    final call = _id;
    try {
      if (!_localReady) {
        await local.initialize();
        _localReady = true;
      }
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': video ? {
          'facingMode': 'user', 'frameRate': 30,
          // In a group each person's video is sent several times over.
          if (_people.length > 1) ...{'width': 640, 'height': 360} else ...{'width': 1280, 'height': 720},
        } : false,
      });
      if (_id != call) {
        // Hung up while the camera was opening. It must not stay on.
        await _stop(stream);
        return false;
      }
      _stream = stream;
      local.srcObject = stream;
      _sharp = video && _people.length == 1;
      // Muting may have been quicker than the microphone.
      for (final t in stream.getAudioTracks()) {
        t.enabled = micOn;
      }
      cameraOn = video;
      front = true;
      _starved = false;
      if (!kIsWeb) {
        speaker = video;
        // Headphones that are already connected come before the loudspeaker.
        await (speaker ? Helper.setSpeakerphoneOnButPreferBluetooth() : Helper.setSpeakerphoneOn(false));
      } else if (stream.getVideoTracks().firstOrNull case final t?) {
        // Browsers on phones stop the camera when another app is opened.
        void starve(bool on) {
          if (_id != call || _starved == on) return;
          _starved = on;
          _say();
        }

        t
          ..onMute = (() => starve(true))
          ..onUnMute = (() => starve(false));
      }
      notifyListeners();
      return true;
    } catch (_) {
      if (_id != call) return false;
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

  Future<_Leg?> _leg(String uid, String device, {String? key}) async {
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
    final l = _legs[uid] = _Leg(uid, device, pc, key ?? newId());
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
          _tell(uid, 'ice', dev: device, more: {'ice': batch, 'k': l.key});
        });
      }
      ..onConnectionState = (s) async {
        if (_legs[uid] != l) return;
        if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          l.connected = l.met = true;
          _been.add(uid);
          l.gone?.cancel();
          l.nudge?.cancel();
          l.gone = l.nudge = null;
          startedAt ??= DateTime.now();
          _waits.remove(uid)?.cancel();
          if (_adding == uid) _adding = null;
          if (!micOn || video && !_seen) _say(l);
          notifyListeners();
          unawaited(_ease());
        } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected || s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          l.connected = false;
          _watch(l, 40);
          // Short gaps mend themselves. Changing networks does not.
          _nudge(l, s == RTCPeerConnectionState.RTCPeerConnectionStateFailed ? 0 : 3);
          notifyListeners();
        }
      };
    _watch(l, 45);
    return l;
  }

  /// Looks for a new way to someone we have lost, again and again until
  /// [_watch] lets them go.
  void _nudge(_Leg l, int seconds) {
    engine.poke(now: true); // Our way to the server is probably gone too.
    l.nudge?.cancel();
    l.nudge = Timer(Duration(seconds: seconds), () async {
      if (_legs[l.uid] != l || l.connected) return;
      _nudge(l, engine.online ? 8 : 2);
      if (!engine.online) return;
      try {
        l.offered ? await _again(l) : await _tell(l.uid, 'restart', dev: l.device);
      } catch (e) {
        debugPrint('restart: $e');
      }
    });
  }

  /// A new offer for the same connection, though not several at once.
  Future<void> _again(_Leg l) async {
    if (!l.offered || l.tried != null && DateTime.now().difference(l.tried!) < const Duration(seconds: 3)) return;
    await _offer(l, restart: true);
  }

  /// Gives a silent connection a while to come back, then lets that person go.
  /// Without this a crashed phone would leave our microphone on for good.
  void _watch(_Leg l, int seconds) => l.gone ??= Timer(Duration(seconds: seconds), () async {
    if (_legs[l.uid] != l || l.connected) return;
    unawaited(_tell(l.uid, 'end', dev: l.device));
    final name = await nameOf(l.uid);
    if (_legs[l.uid] != l || l.connected) return;
    error = _people.length > 1 ? '$name lost connection. You can add them again.' : 'The connection to $name was lost.';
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
    // Those we rang ourselves may still answer.
    final early = DateTime.now().difference(_since) < const Duration(seconds: 45);
    if (_legs.isEmpty && !(early && (_outgoing || startedAt == null))) return hangUp();
    notifyListeners();
  }

  Future<void> _offer(_Leg l, {bool restart = false}) async {
    l
      ..offered = true
      ..tried = DateTime.now();
    final round = ++l.round;
    final o = await l.pc.createOffer(restart ? {'iceRestart': true} : {});
    await l.pc.setLocalDescription(o);
    await _tell(l.uid, 'offer', dev: l.device, more: {'sdp': o.sdp, 'k': l.key, 'r': round});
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
        if (phase == CallPhase.ringing) return;
        // Another of their devices, while the first is doing well or on its way.
        final old = _legs[from];
        if (old != null && old.device != s.device && !old.lost) return;
        if (_adding == from && d['x'] != 1) {
          // Their version would connect to us and to nobody else.
          final name = await nameOf(from);
          await stopAdding();
          error = '$name has to update Tacitly to join this call.';
          return notifyListeners();
        }
        // They are starting over, whatever we still have of them.
        await _drop(from);
        phase = CallPhase.active;
        notifyListeners();
        final l = await _leg(from, s.device);
        if (l != null) await _offer(l);
      case 'offer':
        if (phase != CallPhase.active) return;
        final k = d['k'] is String ? d['k'] as String : null;
        var l = _legs[from];
        if (l != null && l.described && (k != null && l.key != k || l.device != s.device)) {
          if (l.device != s.device && !l.lost) return;
          await _drop(from);
          l = null;
        }
        final restart = l != null && l.described;
        if (l != null && !restart && l.offered) {
          // Both sides offered at once: the smaller id wins.
          if (engine.uid.compareTo(from) < 0) return;
          await _close(l);
          l = null;
        }
        l ??= await _leg(from, s.device, key: k);
        if (l == null) return;
        await l.pc.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, 'offer'));
        await _described(l);
        final a = await l.pc.createAnswer();
        await l.pc.setLocalDescription(a);
        await _tell(from, 'answer', dev: s.device, more: {'sdp': a.sdp, 'k': d['k'], 'r': d['r']});
      case 'answer':
        final l = _legs[from];
        if (l == null || l.device != s.device || _old(l, d)) return;
        if (d['r'] != null && d['r'] != l.round) return; // We have offered again since.
        await l.pc.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, 'answer'));
        await _described(l);
      case 'ice':
        final l = _legs[from];
        if (l == null || l.device != s.device || _old(l, d)) return;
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
        if (l != null && l.device == s.device) await _again(l);
      case 'now':
        final l = _legs[from];
        if (l == null || l.device != s.device) return;
        l
          ..cam = d['cam'] != 0
          ..mic = d['mic'] != 0;
        notifyListeners();
      case 'decline' || 'busy' || 'end':
        final l = _legs[from];
        if (l != null && action != 'end' && l.device != s.device) return;
        // Said when they gave up on the connection we are now replacing.
        if (l == null && action == 'end' && _waits.containsKey(from)) return;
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

  /// Belongs to a connection that has been replaced. Older versions do not say.
  static bool _old(_Leg l, Map<String, dynamic> d) => d['k'] != null && d['k'] != l.key;

  /// Rung for the call we are in: we fell out of it without noticing, or are
  /// still trying to get back. Our microphone and camera stay as they are.
  /// Everyone is joined anew, even those who seem well: they may have let go of
  /// us already, which we would only notice much later.
  Future<void> _rejoin(CallSignal s) async {
    final d = s.data, from = s.uid;
    final there = [from, for (final p in d['people'] as List) if (p is String && p != engine.uid && p != from) p, for (final p in d['with'] as List? ?? const []) p['u'] as String];
    for (final p in d['with'] as List? ?? const []) {
      final u = p['u'] as String;
      if (joined(u)) continue;
      guests[u] = (name: p['n'] as String, by: from, first: true);
      engine.callGuests.add(u);
    }
    for (final u in there) {
      if (!_people.contains(u)) {
        if (_people.length + 1 >= maxPeople) continue;
        _people.add(u);
      }
      await _drop(u);
      _wait(u, 50);
      await _tell(u, 'accept', dev: u == from ? s.device : '', more: {'x': 1});
    }
    notifyListeners();
  }

  Future<void> _ring(CallSignal s) async {
    final d = s.data;
    final g = d['g'] as String?;
    final late = DateTime.now().difference(s.sentAt) > const Duration(seconds: 50);
    if (late) return engine.logCall(g ?? s.uid, outgoing: false, missed: true, video: d['v'] == 1);
    if (s.uid == engine.uid) return;
    if (phase != CallPhase.idle) {
      if (d['c'] == _id) return phase == CallPhase.active && _been.contains(s.uid) ? _rejoin(s) : null;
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
    l.nudge?.cancel();
    try {
      await l.pc.close();
      l.renderer.srcObject = null;
      await l.renderer.dispose();
    } catch (e) {
      debugPrint('close: $e'); // It may not have been ready yet.
    }
  }

  static Future<void> _stop(MediaStream? stream) async {
    for (final t in stream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await stream?.dispose();
  }

  /// Everything is taken away at once, so that a call that begins while this
  /// one is still closing keeps its own.
  Future<void> _closeMedia() async {
    final legs = [..._legs.values], stream = _stream;
    _legs.clear();
    _stream = null;
    _media = null;
    if (_localReady) local.srcObject = null;
    await _stop(stream).catchError((Object e) => debugPrint('stop: $e'));
    for (final l in legs) {
      await _close(l);
    }
  }

  void _reset() {
    _timeout?.cancel();
    phase = CallPhase.idle;
    _id = null;
    chat = caller = null;
    startedAt = null;
    _people = [];
    guests.clear();
    _been.clear();
    engine.callGuests.clear();
    for (final t in _waits.values) {
      t.cancel();
    }
    _waits.clear();
    _adding = null;
    _asked.clear();
    if (_agreed?.isCompleted == false) _agreed!.complete(false);
    _agreed = null;
    _sharp = cameraOn = false;
    micOn = true;
  }

  Future<void> _finish({bool missed = false, bool log = true}) async {
    if (phase == CallPhase.idle) return;
    onStopRing?.call(false);
    final c = chat!;
    final secs = startedAt == null ? 0 : DateTime.now().difference(startedAt!).inSeconds;
    final out = _outgoing, v = video;
    _reset();
    final closing = _closeMedia();
    notifyListeners();
    await closing;
    if (log) await engine.logCall(c, outgoing: out, missed: missed, seconds: secs, video: v);
  }

  @override
  void dispose() {
    _sub.cancel();
    _closeMedia();
    super.dispose();
  }
}
