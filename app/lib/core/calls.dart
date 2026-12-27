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
  bool described = false, offered = false, connected = false;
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
  String? error;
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
    for (final u in _people) {
      await _tell(u, 'accept', dev: u == caller ? _callerDevice : '');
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
    for (final u in _people) {
      await _tell(u, 'end');
    }
    await _finish(missed: startedAt == null);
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
        if (e.streams.isNotEmpty) l.renderer.srcObject = e.streams.first;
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
          notifyListeners();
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
      case 'restart':
        final l = _legs[from];
        if (l != null && l.device == s.device) await _offer(l, restart: true);
      case 'decline' || 'busy' || 'end':
        final l = _legs[from];
        if (l != null && action != 'end' && l.device != s.device) return;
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
      if (phase == CallPhase.calling && g == null && chat == s.uid && engine.uid.compareTo(s.uid) > 0) {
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
