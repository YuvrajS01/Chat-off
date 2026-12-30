import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, max, min;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:vodozemac/vodozemac.dart' as vod;

import 'checks.dart';
import 'costs.dart';
import 'crypto.dart';
import 'db.dart';
import 'direct.dart';
import 'games.dart';
import 'guess.dart';
import 'marks.dart';
import 'mesh.dart';
import 'models.dart';
import 'relay.dart';
import 'room.dart';

abstract class FileStore {
  Future<void> write(String id, Uint8List data);
  Future<Uint8List?> read(String id);
  Future<void> delete(String id);

  /// How many bytes each file takes here.
  Future<Map<String, int>> sizes();
  Future<void> wipe();
}

/// Runs async sections one at a time. Ratchet state must never fork.
class Lock {
  Future<void> _tail = Future.value();
  int _in = 0;
  bool get busy => _in > 0;
  Future<T> run<T>(Future<T> Function() f) {
    final done = Completer<void>();
    final prev = _tail;
    _tail = done.future;
    _in++;
    return prev.then((_) => f()).whenComplete(() {
      _in--;
      done.complete();
    });
  }
}

typedef Json = Map<String, dynamic>;

/// A message that cannot be processed yet, but may be once we are online.
class _Later implements Exception {}

/// What became of an envelope. Broken means our own storage failed, so the relay
/// has to keep its copy.
enum _Got { done, later, broken }

const maxGroup = 50;
const maxText = 16000;
const maxAnswer = 1000;
const _day = 86400000;

/// Sealed messages on their way to the server, and the work they came from.
typedef _Sent = ({
  String wake, List<Json> to, List<Json> done, Map<String, String> owner, //
  Map<int, List<String>> sentTo, Map<int, Set<String>> missed, List<({Json j, String i, String dev, String body})> offers,
});

class Engine {
  Engine({required this.db, required this.files, required this.phrase, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Db db;
  final FileStore files;
  final Phrase phrase;
  final DateTime Function() _clock;
  int get now => _clock().millisecondsSinceEpoch;

  final _lock = Lock();
  final _changes = StreamController<String>.broadcast();
  final _calls = StreamController<CallSignal>.broadcast();
  final _incoming = StreamController<Msg>.broadcast();

  /// Emits a chat id, or '' for anything else, whenever local data changes.
  Stream<String> get changes => _changes.stream;
  Stream<CallSignal> get calls => _calls.stream;

  /// Calls nobody here answered, as they are noted down.
  Stream<({String chat, bool video})> get unanswered => _missed.stream;
  final _missed = StreamController<({String chat, bool video})>.broadcast();

  /// People somebody brought into the call we are in. Until it ends they may
  /// send us what a call needs, and nothing else, without being contacts.
  final callGuests = <String>{};

  /// New messages from other people, for notifications.
  Stream<Msg> get incoming => _incoming.stream;

  Phase phase = Phase.loading;
  bool online = false;

  /// Set when the relay refuses to register us, for example 'join_code'.
  String? problem;
  String uid = '', name = '', vapid = '';
  String device = '', _curve = '', _sealPub = '';
  Uri server = Uri.parse('http://localhost:8480');
  bool get isPrimary => _entropy != null;

  late vod.Account _account;
  late Uint8List _pickleKey, _sealKey;
  Uint8List? _entropy;
  Relay? relay;
  Timer? _tick;
  bool _pumping = false, _pumpAgain = false;

  /// Phones nearby. Null while nearby mode is off.
  MeshRouter? get mesh => _mesh;
  MeshRouter? _mesh;
  set mesh(MeshRouter? m) {
    _mesh?.onPassed = _mesh?.onErrand = null;
    _mesh?.onHere = _mesh?.onRoom = null;
    _mesh?.onCarry = null;
    _carryTimer?.cancel();
    _carryTimer = null;
    _mesh = m;
    _sightings.clear();
    if (m == null) return leaveRoom();
    m.onPassed = _handed;
    m.onErrand = () => _errandsIn(const Duration(seconds: 1));
    m.onHere = _spotted;
    m.onCarry = _carrySoon;
    _carrySoon();
    m.onRoom = (b) => unawaited(room?.take(b));
    _errandsIn(const Duration(seconds: 1));
    unawaited(_reoffer(all: true));
    unawaited(_missing().catchError((_) {}));
    unawaited(pump());
  }

  /// Gives a mesh that is about to start what this phone carried before.
  Future<void> resume(MeshRouter m) async => m.restore([
    for (final r in await db.all('SELECT * FROM carried')) (packet: r['packet'] as Uint8List, from: r['nb'] as String, up: r['up'] == 1), //
  ]);

  Timer? _carryTimer;
  void _carrySoon() => _carryTimer ??= Timer(const Duration(seconds: 3), () {
    _carryTimer = null;
    unawaited(_saveCarried().catchError((_) {}));
  });

  Future<void> _saveCarried() async {
    final m = _mesh;
    if (m == null || phase != Phase.ready) return;
    final now = m.changes();
    if (now.isEmpty) return;
    await db.transaction(() async {
      for (final e in now.entries) {
        final c = e.value;
        await (c == null
            ? db.run('DELETE FROM carried WHERE id=?', [e.key])
            : db.run('INSERT OR REPLACE INTO carried VALUES(?,?,?,?)', [e.key, c.packet, c.from, c.up ? 1 : 0]));
      }
    });
  }

  Timer? _telling;

  /// Goes up when something changed that pages read from here and not from the
  /// database, like photos or the connection. They all draw again then.
  int get drawn => _drawn;
  int _drawn = 0;

  void _changed() {
    _drawn++;
    _wrote();
  }

  /// Only the database changed. Pages ask again, and draw what is different. At
  /// most one event a frame, however many messages arrive at once.
  void _wrote() {
    if (_telling != null || _changes.isClosed) return;
    _telling = Timer(const Duration(milliseconds: 16), () {
      _telling = null;
      if (!_changes.isClosed) _changes.add('');
    });
  }

  /// Tells the interface that a setting changed.
  void refresh() => _changed();

  void _setPhase(Phase p) {
    phase = p;
    _drawn++;
    if (!_changes.isClosed) _changes.add('');
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> open({bool connect = true}) async {
    final id = await db.getJson('device');
    if (id.isEmpty) return _setPhase(Phase.fresh);
    await _loadDevice(id);
    final has = await db.under(const ['uid', 'name', 'server', 'entropy', 'share_net', 'drafts']);
    uid = has['uid'] ?? '';
    name = has['name'] ?? '';
    server = Uri.parse(has['server'] ?? '$server');
    final e = has['entropy'];
    _entropy = e == null ? null : unb64(e);
    if (uid.isEmpty) {
      // Linking was interrupted: start clean.
      await db.wipe();
      return _setPhase(Phase.fresh);
    }
    await _loadPhotos();
    sharing = has['share_net'] == null;
    _drafts.addAll((jsonDecode(has['drafts'] ?? '{}') as Json).cast());
    _setPhase(Phase.ready);
    if (connect) _connect();
  }

  Future<void> close() async {
    _tick?.cancel();
    _telling?.cancel();
    _again?.cancel();
    _errandTimer?.cancel();
    _carryTimer?.cancel();
    await _saveCarried().catchError((_) {});
    for (final t in [..._draftTimers.values, ..._liveTimers.values]) {
      t.cancel();
    }
    await relay?.stop();
    await _lock.run(() async {});
    await Future<void>.delayed(Duration.zero); // What was just stored is no longer a draft.
    if (_drafts.isNotEmpty || _unsent.isNotEmpty) await _saveDrafts().catchError((_) {});
    await _changes.close();
    await _calls.close();
    await _missed.close();
    await _incoming.close();
    for (final t in _touched.values) {
      t.cancel();
    }
    _touched.clear();
    await _typing.close();
    await _arrived.close();
    _hosting?.cancel();
    await db.close();
  }

  Future<void> _reloadAccount() async =>
      _account = vod.Account.fromPickleEncrypted(pickle: await db.get('account') ?? '', pickleKey: _pickleKey);

  Future<void> _loadDevice(Json id) async {
    _pickleKey = unb64(id['pk'] as String);
    _sealKey = unb64(id['sk'] as String);
    _sealPub = id['s'] as String;
    await _reloadAccount();
    device = b64(_account.ed25519Key.toBytes());
    _curve = b64(_account.curve25519Key.toBytes());
  }

  Future<void> _newDevice(Uri srv) async {
    _account = vod.Account();
    _pickleKey = randomBytes(32);
    final s = await Seal.newKey();
    _sealKey = s.secret;
    _sealPub = s.public;
    device = b64(_account.ed25519Key.toBytes());
    _curve = b64(_account.curve25519Key.toBytes());
    server = srv;
    await _saveAccount();
    await db.set('device', jsonEncode({'pk': b64(_pickleKey), 'sk': b64(_sealKey), 's': _sealPub}));
    await db.set('server', '$srv');
    await db.set('invite', newId());
  }

  Future<void> _saveAccount() => db.set('account', _account.toPickleEncrypted(_pickleKey));

  Json get _deviceEntry => {'id': device, 'c': _curve, 's': _sealPub};

  /// Asks a server whether it would let a new account in with this [code].
  /// Null means yes; otherwise 'code', 'rate' or 'offline'.
  Future<String?> checkJoin(Uri srv, String code) async {
    try {
      final r = await http.post(srv.replace(path: '/join'), body: code).timeout(const Duration(seconds: 12));
      return switch (r.statusCode) { 403 => 'code', 429 => 'rate', >= 500 => 'offline', _ => null };
    } catch (_) {
      return 'offline';
    }
  }

  /// Creates an account, or restores one when [entropy] is given.
  Future<void> createAccount({required String displayName, required Uri srv, Uint8List? entropy, String joinCode = '', Uint8List? backup}) async {
    // Decrypted first, so a wrong phrase or file changes nothing.
    final snapshot = backup == null ? null : jsonDecode(utf8.decode(await BackupCipher.decrypt(entropy!, backup))) as Json;
    await _lock.run(() async {
      await db.wipe();
      final e = entropy ?? randomBytes(16);
      await _newDevice(srv);
      final key = await UserKey.fromEntropy(e);
      _entropy = e;
      uid = key.uid;
      name = displayName;
      await db.set('entropy', b64(e));
      await db.set('uid', uid);
      await db.set('code', joinCode);
      if (entropy != null) {
        await db.set('recovering', '1');
        await db.set('phrase_saved', '1'); // They just typed it in.
      }
      if (snapshot != null) {
        await _import(snapshot);
        if (name.isEmpty) name = snapshot['name'] as String? ?? '';
      }
      await db.set('name', name);
      await _signList(entropy == null ? 1 : 0, [_deviceEntry]);
    });
    _setPhase(Phase.ready);
    _connect();
  }

  String get recoveryPhrase => phrase.encode(_entropy!);

  Future<void> _signList(int ver, List devices) async {
    final list = jsonEncode({'v': 1, 'uid': uid, 'ver': ver, 'devices': devices});
    final sig = (await UserKey.fromEntropy(_entropy!)).sign('tacitly-list-v1|$list');
    await _storeList(uid, list, sig, ver, state: 'self');
  }

  Future<void> _storeList(String u, String list, String sig, int ver, {String state = 'known'}) => db.run(
    'INSERT INTO peers(uid,state,list,ver) VALUES(?,?,?,?) ON CONFLICT(uid) DO UPDATE SET list=excluded.list,ver=excluded.ver',
    [u, state, jsonEncode({'l': list, 's': sig}), ver],
  );

  Relay _makeRelay() {
    final r = Relay(server: server, device: device, sign: (m) => b64(_account.sign(m).toBytes()));
    r
      ..onState = (v) {
        online = v;
        _changed();
      }
      ..onReady = ((u, v) async {
        vapid = v;
        try {
          await _lock.run(() => _onReady(r, u));
        } on _Later {
          Timer(const Duration(seconds: 10), () {
            if (identical(r, relay) && r.online) _connect();
          });
          return;
        } on RelayError catch (e) {
          // Online but not registered, so nothing can be sent or received yet.
          // A lost connection comes back through here by itself; others need a retry.
          if (e.code != 'offline') problem = e.code;
          if (e.transient && e.code != 'offline') {
            Timer(const Duration(seconds: 30), () {
              if (identical(r, relay) && r.online) _connect();
            });
          }
          _changed();
          return;
        }
        if (phase == Phase.ready) {
          await _retryStash();
          unawaited(_resumeUploads());
          pump();
        }
      })
      ..onMessages = _onMessages
      ..onEvent = (f) {
        if (f['t'] == 'low_keys') _lock.run(() => _publishKeys(r)).catchError((_) {});
        // Never kept anywhere, so there is nothing to acknowledge.
        if (f['t'] == 'live' && f['b'] is String) _take(f['b'] as String, stash: false);
      };
    return r;
  }

  DateTime _seen = DateTime.now();

  void _connect() {
    _seen = DateTime.now();
    relay?.stop();
    relay = _makeRelay()..start();
    _tick ??= Timer.periodic(const Duration(seconds: 5), (_) {
      // A phone may have stood still for a while, and its connection with it.
      final seen = _seen;
      _seen = DateTime.now();
      if (_seen.difference(seen).inSeconds > 20) poke();
      sweep();
      beat();
    });
  }

  void poke({bool now = false}) => relay?.poke(now: now);

  /// Starts over with a new connection, for example after a new join code.
  void reconnect() {
    problem = null;
    _connect();
  }

  Future<void> _onReady(Relay r, String relayUid) async {
    if (phase == Phase.linking) {
      await r.request({'t': 'wait'});
      await _publishKeys(r);
      return;
    }
    if (relayUid != uid) {
      if (!isPrimary) {
        final l = await _fetchList(uid);
        if (l != null && !_devices(l).any((d) => d['id'] == device)) return _signOut();
        return;
      }
      if (await db.get('recovering') != null) {
        final old = await _fetchRaw(uid);
        // Contacts refuse a lower version than they have seen, and the relay may
        // have forgotten ours. The time is always higher than counting got us.
        await _signList(max(old == null ? 1 : parseList(old.list)!.ver + 1, max(await _ownVer() + 1, now ~/ 1000)), [_deviceEntry]);
      }
      final mine = await _ownList();
      try {
        await r.request({'t': 'put_list', 'list': mine.list, 'sig': mine.sig, 'code': await db.get('code') ?? ''});
      } on RelayError catch (e) {
        // Someone restored this account elsewhere, which retires this device. That
        // erases everything here, so the relay's word is not enough: it has to
        // show the newer list, signed with our own key.
        if (e.code != 'stale') rethrow;
        final theirs = await _fetchRaw(uid);
        final l = theirs == null ? null : parseList(theirs.list);
        if (l != null && l.ver > await _ownVer() && !l.devices.any((d) => d['id'] == device)) return _signOut();
        rethrow;
      }
      if (await db.get('recovering') != null) {
        await db.set('recovering', null);
        // Contacts must learn our new device; those we still know get a hello.
        for (final p in await db.all("SELECT uid FROM peers WHERE state='contact'")) {
          await _job(p['uid'] as String, {'t': 'hello', 'n': name});
        }
      }
      await db.set('list_unsent', null);
    } else if (isPrimary && await db.get('list_unsent') != null) {
      await _putList(r); // A device was removed or added while the relay was out of reach.
    }
    problem = null;
    await _publishKeys(r);
    final push = await db.get('push');
    if (push != null) await r.request({'t': 'set_push', 'push': push});
  }

  Future<({String list, String sig})> _ownList() async {
    final j = jsonDecode((await db.one('SELECT list FROM peers WHERE uid=?', [uid]))!['list'] as String) as Json;
    return (list: j['l'] as String, sig: j['s'] as String);
  }

  Future<void> _putList(Relay r) async {
    final mine = await _ownList();
    await r.request({'t': 'put_list', 'list': mine.list, 'sig': mine.sig});
    await db.set('list_unsent', null);
  }

  Future<void> _publishKeys(Relay r) async {
    final have = (await r.request({'t': 'put_keys'}))['count'] as int? ?? 0;
    final rotated = int.parse(await db.get('fallback_at') ?? '0');
    final rotate = now - rotated > 7 * _day;
    if (have >= 50 && !rotate) return;
    if (have < 50 && _account.oneTimeKeys.isEmpty) _account.generateOneTimeKeys(50);
    if (rotate) _account.generateFallbackKey();
    // Saved before publishing: we must hold the private half of anything handed out.
    await _saveAccount();
    Json signed(vod.Curve25519PublicKey k) {
      final s = k.toBase64();
      return {'k': s, 's': b64(_account.sign('tacitly-otk-v1|$s').toBytes())};
    }

    final fb = _account.fallbackKey.values;
    await r.request({
      't': 'put_keys',
      'otks': [for (final k in _account.oneTimeKeys.values) signed(k)],
      if (rotate && fb.isNotEmpty) 'fallback': signed(fb.first),
    });
    _account.markKeysAsPublished();
    await _saveAccount();
    if (rotate) await db.set('fallback_at', '$now');
  }

  Future<void> _signOut() async {
    unawaited(relay?.stop());
    await db.wipe();
    await files.wipe();
    _entropy = null;
    _photos.clear();
    _drafts.clear();
    _unsent.clear();
    uid = name = '';
    _setPhase(Phase.signedOut);
  }

  /// Erases everything here at once, without a word to anyone. It does not wait
  /// for a connection, nor for what may be going on.
  Future<void> erase() async {
    _carryTimer?.cancel();
    await _signOut();
    // What was going on may have written something since.
    await _lock.run(_signOut).timeout(const Duration(seconds: 5), onTimeout: () {});
    _setPhase(Phase.fresh);
  }

  /// Deletes everything here and, for the main device, everything on the relay.
  Future<void> deleteAccount() => _lock.run(() async {
    // Without a join code the server never made an account to delete.
    if (isPrimary && problem != 'join_code') {
      final k = await UserKey.fromEntropy(_entropy!);
      await relay!.request({'t': 'delete_account', 'sig': k.sign('tacitly-delete-v1|$uid')});
    }
    await _signOut();
    _setPhase(Phase.fresh); // Their own choice, so nothing to explain.
  });

  // ------------------------------------------------------------- device lists

  List<Json> _devices(String list) => parseList(list)?.devices ?? const [];

  Future<({String list, String sig})?> _fetchRaw(String u) async {
    try {
      final f = await relay!.request({'t': 'get_user', 'uid': u});
      final l = f['list'] as String, s = f['sig'] as String;
      if (!verifySig(u, 'tacitly-list-v1|$l', s) || parseList(l)?.uid != u) return null;
      return (list: l, sig: s);
    } on RelayError catch (e) {
      if (e.code == 'not_found') return null;
      throw _Later();
    }
  }

  /// Fetches and verifies a person's device list. Never accepts an older one.
  Future<String?> _fetchList(String u) async {
    final f = await _fetchRaw(u);
    final row = await db.one('SELECT list,ver FROM peers WHERE uid=?', [u]);
    final known = row == null || row['list'] == '' ? null : jsonDecode(row['list'] as String)['l'] as String;
    if (f == null) return known;
    final ver = parseList(f.list)!.ver;
    if (row != null && ver < (row['ver'] as int)) return known;
    await _storeList(u, f.list, f.sig, ver);
    if (known != null && u != uid) await _noteDevices(u, known, f.list);
    return f.list;
  }

  /// A new device can be a new phone, or somebody else with a stolen recovery
  /// phrase. Only the people in the chat can tell, so they get to see it.
  Future<void> _noteDevices(String u, String before, String after) async {
    final had = {for (final d in _devices(before)) d['id']};
    if (_devices(after).every((d) => had.contains(d['id']))) return;
    if ((await peer(u))?.state != 'contact' || await db.one('SELECT 1 AS x FROM chats WHERE id=?', [u]) == null) return;
    await _info(u, '${await _nameOf(u)} started using a new device');
  }

  Future<List<Json>> _devicesOf(String u, {bool refresh = false}) async {
    if (!refresh) {
      final r = await db.one('SELECT list FROM peers WHERE uid=?', [u]);
      if (r != null && r['list'] != '') return _devices(jsonDecode(r['list'] as String)['l'] as String);
    }
    if (!online) throw _Later();
    final l = await _fetchList(u);
    return l == null ? [] : _devices(l);
  }

  // ----------------------------------------------------------------- sessions

  /// [known] when it only moved on, and cannot be one too many.
  Future<void> _saveSession(String dev, vod.Session s, {bool known = false}) async {
    await db.run(
      'INSERT INTO sessions VALUES(?,?,?,?) ON CONFLICT(device,sid) DO UPDATE SET pickle=excluded.pickle,used=excluded.used',
      [dev, s.sessionId, s.toPickleEncrypted(_pickleKey), now],
    );
    if (known) return;
    await db.run(
      'DELETE FROM sessions WHERE device=?1 AND sid NOT IN (SELECT sid FROM sessions WHERE device=?1 ORDER BY used DESC LIMIT 5)',
      [dev],
    );
  }

  Future<List<vod.Session>> _sessions(String dev, {int limit = 5}) async => [
    for (final r in await db.all('SELECT pickle FROM sessions WHERE device=? ORDER BY used DESC LIMIT ?', [dev, limit]))
      vod.Session.fromPickleEncrypted(pickle: r['pickle'] as String, pickleKey: _pickleKey),
  ];

  Future<vod.Session> _newSession(Json dev) async {
    if (!online) throw _Later();
    final f = await relay!.request({'t': 'claim', 'device': dev['id']});
    final k = f['key'] as Json;
    if (!verifySig(dev['id'] as String, 'tacitly-otk-v1|${k['k']}', k['s'] as String)) {
      throw const FormatException('forged one-time key');
    }
    final s = _account.createOutboundSession(
      identityKey: vod.Curve25519PublicKey.fromBytes(unb64(dev['c'] as String)),
      oneTimeKey: vod.Curve25519PublicKey.fromBase64(k['k'] as String),
    );
    await _saveSession(dev['id'] as String, s);
    return s;
  }

  Future<String> _encrypt(String to, Json dev, Json m) async {
    final id = dev['id'] as String;
    final have = await _sessions(id, limit: 1);
    final s = have.isNotEmpty ? have.first : await _newSession(dev);
    // Trailing spaces hide the exact length.
    var plain = jsonEncode({'u': uid, 'r': to, 'to': id, 'lv': await _ownVer(), 'm': m});
    final n = utf8.encode(plain).length;
    plain += ' ' * ((256 - n % 256) % 256);
    final e = s.encrypt(plain);
    await _saveSession(id, s, known: true);
    final outer = jsonEncode({'u': uid, 'd': device, 'c': _curve, 'y': e.messageType, 'b': e.ciphertext});
    return b64(await Seal.seal(dev['s'] as String, utf8.encode(outer)));
  }

  Future<int> _ownVer() async => (await db.one('SELECT ver FROM peers WHERE uid=?', [uid]))?['ver'] as int? ?? 0;

  // ------------------------------------------------------------------- outbox

  Future<void> _job(String to, Json m, {String? msg, String dev = '', String wake = '', int? expires}) => db.run(
    'INSERT INTO jobs(uid,device,m,msg,wake,expires) VALUES(?,?,?,?,?,?)',
    [to, dev, jsonEncode({'i': newId(), ...m}), msg, wake, expires],
  );

  /// Sends queued work. Safe to call at any time and as often as needed.
  Future<void> pump() async {
    if (_pumping) {
      _pumpAgain = true;
      return;
    }
    _pumping = true;
    try {
      do {
        _pumpAgain = false;
        while (phase == Phase.ready && await (online ? _pumpRelay() : _lock.run(_pumpMesh))) {}
        if (online) await _lock.run(_offerSoon);
      } while (_pumpAgain);
    } catch (e) {
      // Jobs stay queued. A dropped connection pumps again when it returns.
      if (online) _pumpIn(const Duration(seconds: 5));
    } finally {
      _pumping = false;
    }
  }

  Timer? _again;
  void _pumpIn(Duration d) {
    _again?.cancel();
    _again = Timer(d, pump);
  }

  /// People and devices that cannot be reached just now, with when to try again.
  /// Everyone else's messages go on without them.
  final _held = <String, ({int until, int tries})>{};
  bool _isHeld(String who) => (_held[who]?.until ?? 0) > now;
  void _hold(String who) {
    final n = _held[who]?.tries ?? 0;
    _held[who] = (until: now + min(3600, 20 << min(n, 8)) * 1000, tries: n + 1);
  }

  static const _maxEnvelope = 96 << 10;

  /// Others may go on while we wait for the server, which can take a while. All
  /// keys used are safely stored before anything leaves.
  Future<bool> _pumpRelay() async {
    final s = await _lock.run(() => db.swiftly(_sealJobs));
    if (s == null) return false;
    final r = s.to.isEmpty ? const <String, dynamic>{} : await relay!.request({'t': 'send', 'to': s.to, if (s.wake != '') 'wake': s.wake});
    await _lock.run(() => _settle(s, r));
    _wrote();
    return true;
  }

  Future<_Sent?> _sealJobs() async {
    await db.run('DELETE FROM jobs WHERE expires<?', [now]);
    final held = [for (final h in _held.entries) if (h.value.until > now) h.key];
    final jobs = await db.all('SELECT * FROM jobs WHERE uid NOT IN (${_marks(held.length)}) AND device NOT IN (${_marks(held.length)}) ORDER BY id LIMIT 100', [...held, ...held]);
    if (jobs.isEmpty) {
      if (held.isNotEmpty && await db.one('SELECT 1 AS x FROM jobs LIMIT 1') != null) {
        _pumpIn(Duration(milliseconds: max(1000, _held.values.map((h) => h.until).where((t) => t > now).fold(now + 3600000, min) - now)));
      }
      return null;
    }
    final wake = jobs.first['wake'] as String;
    final to = <Json>[];
    final done = <Json>[];
    final owner = <String, String>{};
    final sentTo = <int, List<String>>{}, missed = <int, Set<String>>{}; // devices, by job
    final offers = <({Json j, String i, String dev, String body})>[];
    var size = 0;
    for (final j in jobs) {
      if (j['wake'] != wake || size > 500000 || to.length > 300) break;
      final u = j['uid'] as String, only = j['device'] as String, id = j['id'] as int;
      if (_isHeld(u)) continue; // Since this round began.
      final List<Json> devs;
      try {
        devs = await _devicesOf(u);
      } on _Later {
        throw RelayError('offline');
      }
      final m = jsonDecode(j['m'] as String) as Json;
      for (final d in devs) {
        final dev = d['id'] as String;
        if (dev == device || (only.isNotEmpty && dev != only)) continue;
        if (_isHeld(dev)) {
          (missed[id] ??= {}).add(dev);
          continue;
        }
        try {
          // The same one that phones nearby may already carry, so that it counts once.
          final body = await _sealed(m['i'], dev) ?? await _encrypt(u, d, m);
          if (_airy(j, u, body)) offers.add((j: j, i: m['i'] as String, dev: dev, body: body));
          if (body.length > _maxEnvelope) continue; // The relay would never take it.
          size += body.length;
          to.add({'d': dev, 'b': body});
          owner[dev] = u;
          (sentTo[id] ??= []).add(dev);
        } on _Later {
          throw RelayError('offline');
        } on RelayError catch (e) {
          if (e.code == 'offline' || e.code == 'timeout') rethrow;
          _hold(dev); // No keys to offer, or we asked for too many.
          (missed[id] ??= {}).add(dev);
        } catch (_) {
          _hold(dev);
          (missed[id] ??= {}).add(dev);
        }
      }
      done.add(j);
    }
    return (wake: wake, to: to, done: done, owner: owner, sentTo: sentTo, missed: missed, offers: offers);
  }

  Future<void> _settle(_Sent s, Json r) async {
    if (phase != Phase.ready) return;
    final (wake: _, to: _, :done, :owner, :sentTo, :missed, :offers) = s;
    final unknown = r['unknown'] as List? ?? const [], full = r['full'] as List? ?? const [];
    // What was called off while it was on its way must not come back.
    final left = {for (final j in await _in('SELECT id FROM jobs WHERE id IN', [for (final j in done) j['id'] as int])) j['id']};
    done.removeWhere((j) => !left.contains(j['id']));
    offers.removeWhere((o) => !left.contains(o.j['id']));
    for (final d in full) {
      _hold(d as String);
      for (final e in sentTo.entries) {
        if (e.value.contains(d)) (missed[e.key] ??= {}).add(d);
      }
    }
    final stale = {for (final d in unknown) ?owner[d]};
    for (final u in stale) {
      // Their devices changed. Refresh, then send again to the current ones.
      final before = await _devicesOf(u);
      final after = await _devicesOf(u, refresh: true);
      final fresh = after.any((d) => !before.any((b) => b['id'] == d['id']));
      if (fresh) {
        done.removeWhere((j) => j['uid'] == u);
      }
    }
    final gone = {...unknown, ...full};
    await db.transaction(() async {
      for (final o in offers) {
        await _keepSealed(o.j, o.i, o.dev, o.body);
      }
      for (final j in done) {
        final id = j['id'] as int, u = j['uid'] as String;
        final arrived = (sentTo[id] ?? const []).where((d) => !gone.contains(d)).toList();
        for (final d in arrived) {
          _held.remove(d);
        }
        final late = missed[id] ?? const <String>{};
        final until = j['expires'] ?? now + 14 * _day;
        // Whoever could not be reached gets a job of their own, for later.
        for (final d in late) {
          await db.run('INSERT INTO jobs(uid,device,m,msg,wake,expires) VALUES(?,?,?,?,?,?)', [u, d, j['m'], arrived.isEmpty ? j['msg'] : null, j['wake'], until]);
        }
        if (arrived.isEmpty && late.isEmpty && j['msg'] != null && j['device'] == '' && u != uid) {
          // Nobody there at all. It has not been sent, so do not say so.
          _hold(u);
          await db.run('UPDATE jobs SET expires=? WHERE id=?', [until, id]);
          continue;
        }
        await db.run('DELETE FROM jobs WHERE id=?', [id]);
        if (j['msg'] != null && (arrived.isNotEmpty || u == uid)) {
          await db.run(
            "UPDATE msgs SET status=1 WHERE id=?1 AND status=0 AND sender=?2 AND (chat LIKE 'g:%' OR NOT EXISTS(SELECT 1 FROM jobs WHERE msg=?1))",
            [j['msg'], uid],
          );
        }
      }
    });
  }

  // ------------------------------------------------------------------- nearby

  /// How long the internet gets before phones nearby are asked as well.
  static Duration patience = const Duration(seconds: 10);

  /// When we last heard from people through phones nearby.
  final _heardNear = <String, int>{};
  bool _isNear(String u) => now - (_heardNear[u] ?? 0) < 30 * 60000;

  /// Whether this should also go by radio when the internet took it. Calls are
  /// over by then, and small things matter only to those who are near.
  bool _airy(Json j, String u, String body) =>
      _mesh != null && j['wake'] != 'call' && MeshRouter.fits(body.length * 3 ~/ 4) && (_isNear(u) || j['msg'] != null && u != uid);

  Future<String?> _sealed(Object? i, String dev) async =>
      (await db.one('SELECT body FROM air WHERE i=? AND device=?', [i is String ? i : '', dev]))?['body'] as String?;

  Future<void> _keepSealed(Json j, String i, String dev, String body) => db.run(
    'INSERT OR IGNORE INTO air(i,device,uid,msg,body,ts) VALUES(?,?,?,?,?,?)', [i, dev, j['uid'], j['msg'], body, now],
  );

  /// Offline: offer queued work to nearby phones, sealed once. The jobs stay
  /// queued, so the relay still delivers anything the mesh could not.
  Future<bool> _pumpMesh() async {
    if (_mesh == null) return false;
    await db.run('DELETE FROM jobs WHERE expires<?', [now]);
    final jobs = await db.all("SELECT * FROM jobs WHERE meshed=0 AND wake<>'call' ORDER BY wake='sos' DESC, id LIMIT 20");
    for (final j in jobs) {
      await db.run('UPDATE jobs SET meshed=? WHERE id=?', [now, j['id']]);
      final m = jsonDecode(j['m'] as String) as Json;
      final List<Json> devs;
      try {
        devs = await _devicesOf(j['uid'] as String);
      } catch (_) {
        continue; // Somebody we know nothing about yet.
      }
      for (final d in devs) {
        final dev = d['id'] as String;
        if (dev == device || (j['device'] != '' && dev != j['device'])) continue;
        if (await _sealed(m['i'], dev) != null) continue;
        try {
          final body = await _encrypt(j['uid'] as String, d, m);
          if (!MeshRouter.fits(body.length * 3 ~/ 4)) continue;
          await _keepSealed(j, m['i'] as String, dev, body);
          await _fly(m['i'] as String, dev, body, first: j['wake'] == 'sos');
        } catch (_) {
          continue; // Never talked to this device, so there is no session.
        }
      }
    }
    return jobs.length == 20;
  }

  Future<void> _fly(String i, String dev, String body, {bool first = false}) async {
    final mesh = _mesh;
    if (mesh == null) return;
    // Known by its id before it leaves, or the first phone to take it goes uncounted.
    final pid = MeshRouter.idOf(mesh.hintNow(dev), unb64(body));
    await db.run('UPDATE air SET pid=?, at=? WHERE i=? AND device=?', [pid, now, i, dev]);
    await mesh.send(dev, body, first: first);
  }

  /// What the internet took without word of it arriving goes to phones nearby
  /// too. The other person may be next to us without a connection.
  Future<void> _offerSoon() async {
    if ((_mesh?.neighbours ?? 0) == 0) return;
    for (final r in await db.all('SELECT * FROM air WHERE at=0 ORDER BY ts LIMIT 50')) {
      if (now - (r['ts'] as int) < patience.inMilliseconds && !_isNear(r['uid'] as String)) continue;
      await _fly(r['i'] as String, r['device'] as String, r['body'] as String);
    }
  }

  /// Phones forget what they carry after some hours, and so do we on a restart.
  Future<void> _reoffer({bool all = false}) => _lock.run(() async {
    if (_mesh == null || phase != Phase.ready) return;
    await db.run('DELETE FROM air WHERE ts<?', [now - 2 * _day]);
    for (final r in await db.all('SELECT * FROM air WHERE at>0 AND at<? ORDER BY ts DESC LIMIT 100', [all ? now + 1 : now - 4 * 3600000])) {
      await _fly(r['i'] as String, r['device'] as String, r['body'] as String);
    }
  }).catchError((_) {});

  /// A phone nearby took one of ours.
  void _handed(String pid) => unawaited(_lock.run(() async {
    final r = await db.one('SELECT msg,hands FROM air WHERE pid=?', [pid]);
    if (r == null) return;
    final n = (r['hands'] as int) + 1;
    await db.run('UPDATE air SET hands=? WHERE pid=?', [n, pid]);
    if (r['msg'] == null) return;
    await db.run('UPDATE msgs SET passed=max(passed,?) WHERE id=? AND sender=?', [n, r['msg'], uid]);
    _wrote();
  }).catchError((_) {}));

  // ------------------------------------------------------------- who is near

  /// Each of us has a key that contacts get if they may see when we are near.
  /// Every ten minutes it makes another token, which says nothing to anyone else.
  static Uint8List _nearToken(String key, int slot) => sha256(utf8.encode('tacitly-near-v1|$key|$slot')).sublist(0, 16);

  final _sightings = <String, int>{};
  Map<String, String> _tokens = const {};
  int _tokenSlot = -1;

  /// Contacts whose phone is close to ours right now.
  Set<String> get closeBy => {for (final e in _sightings.entries) if (now - e.value < 5 * 60000) e.key};

  Future<bool> get showsNear async => await db.get('near_key') != null;

  /// Lets contacts see when we are near, or no longer. Turning it off makes the
  /// key they have worthless.
  Future<void> setShowsNear(bool on) async {
    await _act(() async {
      final k = on ? newId() : null;
      await db.set('near_key', k);
      if (k != null) await _spreadNearKey(k);
    });
    await _sayHere();
  }

  Future<void> _spreadNearKey(String k, {String except = ''}) async {
    for (final p in await db.all("SELECT uid FROM peers WHERE state='contact' AND uid<>?", [except])) {
      await _job(p['uid'] as String, {'t': 'near_key', 'k': k});
    }
  }

  Future<void> _giveNearKey(String to) async {
    if (await db.get('near_key') case final k?) await _job(to, {'t': 'near_key', 'k': k});
  }

  Future<void> _keepNearKey(String from, Object? k) async {
    final all = await db.getJson('near_keys');
    isId(k) ? all[from] = k : all.remove(from);
    await db.set('near_keys', jsonEncode(all));
    _tokenSlot = -1;
  }

  Future<void> _sayHere() async {
    final k = await db.get('near_key'), mesh = _mesh;
    if (k != null && mesh != null && mesh.neighbours > 0) mesh.here(_nearToken(k, now ~/ 600000));
  }

  void _spotted(Uint8List body) => unawaited(() async {
    if (body.length != 48) return;
    final slot = now ~/ 600000;
    if (slot != _tokenSlot) {
      final keys = await db.getJson('near_keys');
      final ok = {for (final p in await db.all("SELECT uid FROM peers WHERE state='contact'")) p['uid']};
      _tokens = {for (final e in keys.entries) if (ok.contains(e.key)) for (final s in [slot - 1, slot, slot + 1]) b64(_nearToken('${e.value}', s)): e.key};
      _tokenSlot = slot;
    }
    final who = _tokens[b64(Uint8List.sublistView(body, 0, 16))];
    if (who == null) return;
    final fresh = !closeBy.contains(who);
    _sightings[who] = now;
    if (fresh) _changed();
  }().catchError((_) {}));

  /// A new phone has come into reach.
  void met() => unawaited(Future.wait([_sayHere(), if (room case final r?) r.hello()]).catchError((_) => const <void>[]));

  // ------------------------------------------------------------ rooms nearby

  /// The room we are in. It ends with us leaving, or with nearby mode.
  Room? room;

  /// Rooms that contacts asked us into, until the app is closed.
  final roomInvites = <String, RoomKey>{};

  Future<Room> enterRoom(RoomKey k) async {
    if (_mesh == null) throw const FormatException('Turn on Nearby mode first.');
    leaveRoom();
    final r = room = Room(k, name, await Room.newMe(), (b, {required first}) => _mesh?.inRoom(b, first: first), () => now, _changed);
    await r.hello();
    _changed();
    return r;
  }

  void leaveRoom() {
    final r = room;
    if (r == null) return;
    room = null;
    unawaited(r.bye().catchError((_) {}));
    r.close();
    _changed();
  }

  /// Asks contacts into our room, wherever they are.
  Future<void> inviteToRoom(List<String> uids) => _act(() async {
    final r = room;
    if (r == null) return;
    for (final u in uids) {
      await _job(u, {'t': 'room', 'c': r.invite.code, 'at': now}, expires: now + 5 * 60000);
    }
  });

  // ------------------------------------------------------ files between phones

  /// Carries files straight to a phone nearby. Null where that is not possible.
  Direct? direct;

  /// Ids of messages whose file has just come from a phone nearby.
  Stream<String> get arrived => _arrived.stream;
  final _arrived = StreamController<String>.broadcast();

  /// Files we would like from phones nearby: how often we asked, when to again.
  final _wanted = <String, ({int tries, int next})>{};
  final _parts = <String, Map<int, Uint8List>>{};
  final _served = <String, int>{};
  bool _collecting = false;

  /// So much fits into one packet, and so many packets are no burden to others.
  static const _partSize = 5500, _maxParts = 30;

  /// Asked for or answered within the last few minutes. Phones carry messages
  /// for hours, and nobody is still waiting then.
  bool _recent(Json m) => m['at'] is int && (now - (m['at'] as int)).abs() < 5 * 60000;

  /// Files written without internet are told about at once. They follow by
  /// themselves, over Wi-Fi to those who are near and over the server to others.
  Future<void> _airFiles() async {
    if (_mesh == null || direct == null || online || phase != Phase.ready) return;
    await _act(() async {
      for (final r in await db.all("SELECT id FROM msgs WHERE kind='file' AND json_extract(body,'\$.up')=1 AND sender=? AND json_extract(body,'\$.aired') IS NULL AND json_extract(body,'\$.once') IS NULL LIMIT 20", [uid])) {
        await db.run("UPDATE msgs SET body=json_set(body,'\$.aired',1) WHERE id=?", [r['id']]);
        await _dispatch(r['id'] as String);
      }
    });
  }

  /// A file we already know about has reached the server. True when it was that.
  Future<bool> _uploaded(String from, String chat, Json m, List<void Function()> after) async {
    if (m['kind'] != 'file' || !isId(m['id'])) return false;
    final was = await message(await _stored(from, m['id']));
    if (was == null || was.sender != from || was.chat != chat || was.kind != 'file' || was.body['blob'] != null || was.body['near'] != 1) return false;
    final b = cleanBody('file', m['body'], maxText);
    if (b?['blob'] != null && '${b!['key']}' == '${was.body['key']}') {
      await db.run("UPDATE msgs SET body=json_remove(json_set(body,'\$.blob',?),'\$.near') WHERE id=?", [b['blob'], was.id]);
      if (await files.read(was.id) == null && intIn(b['size'], 0, 100 << 20) <= 10 << 20) {
        final msg = (await message(was.id))!;
        after.add(() => _fetchSoon(msg));
      }
      after.add(_changed);
    }
    // The first receipt may have been lost. As ever, strangers get none.
    if (from != uid && (chat != from || ((await peer(from))?.isContact ?? false))) await _job(from, {'t': 'rcpt', 's': 2, 'ids': [m['id']]});
    return true;
  }

  /// Sent by radio alone. Nobody needs it later, and the server never does.
  Future<void> _whisper(String to, Json m, {String dev = ''}) => _lock.run(() async {
    final mesh = _mesh;
    if (mesh == null) return;
    for (final d in await _devicesOf(to)) {
      final id = d['id'] as String;
      if (id == device || dev != '' && id != dev || (await _sessions(id, limit: 1)).isEmpty) continue;
      await mesh.send(id, await _encrypt(to, d, {'i': newId(), 'at': now, ...m}));
    }
  });

  void _want(String id, {bool again = false}) {
    if (direct == null || !again && _wanted.containsKey(id) || _wanted.length > 200) return;
    _wanted[id] = (tries: _wanted[id]?.tries ?? 0, next: max(now, (_wanted[id]?.next ?? 0) - 30000));
    unawaited(_wantNext());
  }

  /// What did not come before the app was closed.
  Future<void> _missing() async {
    for (final r in await db.all("SELECT id FROM msgs WHERE kind='file' AND json_extract(body,'\$.near')=1 AND sender<>? AND ts>? ORDER BY ts DESC LIMIT 50", [uid, now - 14 * _day])) {
      if (await files.read(r['id'] as String) == null) _want(r['id'] as String);
    }
  }

  Future<void> _wantNext() async {
    if (_wanted.isEmpty || _collecting || (_mesh?.neighbours ?? 0) == 0) return;
    for (final e in _wanted.entries.toList()) {
      if (e.value.next > now) continue;
      final m = await message(e.key);
      if (m == null || m.kind != 'file' || await files.read(m.id) != null) {
        _wanted.remove(e.key);
        continue;
      }
      if (!_isNear(m.sender)) continue;
      final n = e.value.tries;
      // Patient after a few tries: they may have closed the app.
      _wanted[e.key] = (tries: n + 1, next: now + min(30000 << min(n ~/ 2, 5), 900000));
      return _whisper(m.sender, {'t': 'want', 'id': m.id, 'n': n, 'ip': await direct!.addresses(), if (direct!.canHost) 'w': 1}).catchError((_) {});
    }
  }

  /// Someone in the chat asks for a file of ours. Each try goes another way.
  Future<void> _serve(String from, String dev, Json m) async {
    final id = m['id'] as String, d = direct, last = _served['$dev$id'] ?? 0;
    if (d == null || now - last < 15000) return;
    final msg = await message(id);
    if (msg == null || msg.sender != uid || msg.kind != 'file' || msg.once || !(await _audience(msg.chat)).contains(from)) return;
    if (msg.chat == from && !((await peer(from))?.isContact ?? false)) return;
    final data = await files.read(id);
    if (data == null) return;
    if (_served.length > 500) _served.clear();
    _served['$dev$id'] = now;

    final ours = await d.addresses(), theirs = [for (final a in m['ip'] as List? ?? const []) if (isLocal(a)) a as String];
    final shared = [for (final a in ours) if (theirs.any((b) => sameNet(a, b))) a];
    final ways = [
      if (shared.isNotEmpty) 'lan',
      if (data.length <= _partSize * 4) 'parts', // Sooner there than any network is up.
      if (d.canHost && m['w'] == 1) 'wifi',
      if (data.length > _partSize * 4 && data.length <= _partSize * _maxParts) 'parts',
    ];
    if (ways.isEmpty) return;
    switch (ways[intIn(m['n'], 0, 1000) % ways.length]) {
      case 'lan':
        final o = await d.offer(id, data);
        await _whisper(from, {'t': 'here', 'id': id, 'ip': shared, 'p': o.port, 'k': o.key}, dev: dev);
      case 'wifi':
        final w = await d.host();
        if (w == null) return;
        final o = await d.offer(id, data);
        await _whisper(from, {'t': 'here', 'id': id, 'ip': [w.host], 'p': o.port, 'k': o.key, 'net': [w.name, w.pass]}, dev: dev);
        _hosting?.cancel();
        _hosting = Timer(const Duration(minutes: 2), d.leave);
      default:
        final of = (data.length + _partSize - 1) ~/ _partSize;
        for (var i = 0; i < of; i++) {
          await _whisper(from, {'t': 'part', 'id': id, 'n': i, 'of': of, 'd': b64(Uint8List.sublistView(data, i * _partSize, min(data.length, (i + 1) * _partSize)))}, dev: dev);
        }
    }
  }

  Timer? _hosting;

  /// The message a file was wanted for, if [from] is who we asked.
  Future<Msg?> _expected(String from, Json m) async {
    final msg = await message(m['id'] as String);
    return msg == null || msg.sender != from || msg.kind != 'file' ? null : msg;
  }

  Future<void> _collect(String from, Json m) async {
    final msg = await _expected(from, m), d = direct, net = m['net'];
    if (msg == null || d == null || _collecting) return;
    _collecting = true;
    final most = intIn(msg.body['size'], 0, 100 << 20), port = intIn(m['p'], 0, 65535), key = '${m['k']}';
    try {
      if (net is List) {
        if (net.length != 2 || net.any((s) => s is! String || s.length < 8 || s.length > 63) || !await d.join(net[0] as String, net[1] as String)) return;
      }
      for (final ip in (m['ip'] as List).take(4)) {
        if (!isLocal(ip) || port == 0 || !isId(key)) continue;
        final data = await d.take(ip as String, port, key, max: most);
        if (data != null && await _landed(msg, data)) break;
      }
    } finally {
      _collecting = false;
      if (net is List) unawaited(d.leave());
    }
  }

  Future<void> _part(String from, Json m) async {
    final msg = await _expected(from, m), of = intIn(m['of'], 0, 1 << 20), n = intIn(m['n'], 0, 1 << 20);
    if (msg == null || of < 1 || of > _maxParts || n >= of || _parts.length > 20 && !_parts.containsKey(msg.id)) return;
    final d = unb64(m['d'] as String);
    if (d.length > _partSize) return;
    final all = _parts[msg.id] ??= {};
    all[n] = d;
    // More are on their way, so there is no need to ask again yet.
    _wanted[msg.id] = (tries: _wanted[msg.id]?.tries ?? 1, next: now + 30000);
    if (all.length < of || [for (var i = 0; i < of; i++) all[i]].contains(null)) return;
    _parts.remove(msg.id);
    await _landed(msg, Uint8List.fromList([for (var i = 0; i < of; i++) ...all[i]!]));
  }

  /// Keeps a file if it is the one that was promised.
  Future<bool> _landed(Msg m, Uint8List data) async {
    if (b64(sha256(data)) != (m.body['key'] as Map)['h'] || await message(m.id) == null) return false;
    await files.write(m.id, data);
    _wanted.remove(m.id);
    if (!_arrived.isClosed) _arrived.add(m.id);
    _changed();
    unawaited(_wantNext());
    return true;
  }

  // ------------------------------------------------- meeting without internet

  static const _meeting = 8;

  /// What the two sides sign, so that neither card is any good elsewhere.
  static String _meetText(String to, String toDev, String token, String key) => 'tacitly-meet-v1|$to|$toDev|$token|$key';

  /// Introduces us to the phone whose code we scanned. Normally the server hands
  /// out device lists and one-time keys. Here each brings its own.
  Future<void> _meet(Invite i) async {
    await db.set('meet:${i.uid}', jsonEncode({'d': i.device, 'k': i.token}));
    await _introduce(i.uid, i.device, i.seal, i.token);
  }

  Future<void> _introduce(String to, String dev, String seal, String token, {Json? key}) async {
    final row = (await db.one('SELECT list FROM peers WHERE uid=?', [uid]))!;
    final list = jsonDecode(row['list'] as String) as Json;
    final card = jsonEncode({
      'l': list['l'], 's': list['s'], 'k': token, 'o': ?key, //
      'g': b64(_account.sign(_meetText(to, dev, token, key?['k'] as String? ?? '')).toBytes()),
    });
    final body = b64(await Seal.seal(seal, utf8.encode(jsonEncode({'u': uid, 'd': device, 'c': _curve, 'y': _meeting, 'b': card}))));
    final i = newId();
    await db.run('INSERT INTO air(i,device,uid,body,ts) VALUES(?,?,?,?,?)', [i, dev, to, body, now]);
    await _fly(i, dev, body, first: true);
  }

  Future<void> _openMeeting(String from, String dev, String curve, String card) async {
    if (from == uid) return;
    final m = jsonDecode(card) as Json;
    final list = m['l'] as String, token = m['k'] as String, key = m['o'] as Json?;
    final p = parseList(list);
    if (p?.uid != from || !verifySig(from, 'tacitly-list-v1|$list', m['s'] as String)) return;
    final d = _devices(list).where((d) => d['id'] == dev && d['c'] == curve).firstOrNull;
    if (d == null || !verifySig(dev, _meetText(uid, device, token, key?['k'] as String? ?? ''), m['g'] as String)) return;
    final known = await db.one('SELECT ver,state FROM peers WHERE uid=?', [from]);
    if (known?['state'] == 'blocked' || p!.ver < (known?['ver'] as int? ?? 0)) return;

    if (key == null) {
      // They scanned our code. Only that tells anyone the token in it.
      if (token.isEmpty || token != await db.get('invite') || !_mayAsk()) return;
      final before = {..._account.oneTimeKeys.values.map((k) => k.toBase64())};
      _account.generateOneTimeKeys(1);
      final k = _account.oneTimeKeys.values.map((k) => k.toBase64()).firstWhere((k) => !before.contains(k));
      // Given to nobody else, so the server must not hand it out as well.
      _account.markKeysAsPublished();
      await _saveAccount();
      await _setPeer(from);
      await _storeList(from, list, m['s'] as String, p.ver);
      _heardNear[from] = now;
      await _introduce(from, dev, d['s'] as String, token, key: {'k': k, 's': b64(_account.sign('tacitly-otk-v1|$k').toBytes())});
      return;
    }
    final asked = await db.getJson('meet:$from');
    if (asked['d'] != dev || asked['k'] != token || !verifySig(dev, 'tacitly-otk-v1|${key['k']}', key['s'] as String)) return;
    await db.transaction(() async {
      await db.set('meet:$from', null);
      await _storeList(from, list, m['s'] as String, p.ver);
      await _saveSession(dev, _account.createOutboundSession(
        identityKey: vod.Curve25519PublicKey.fromBytes(unb64(curve)),
        oneTimeKey: vod.Curve25519PublicKey.fromBase64(key['k'] as String),
      ));
      // What waited for a way to lock it can go now. Said again, in case the
      // server already has the first one and they do not.
      await _job(from, {'t': 'hello', 'n': name, 'k': token});
      await db.run('UPDATE jobs SET meshed=0 WHERE uid=?', [from]);
    });
    _heardNear[from] = now;
    _changed();
    unawaited(pump());
  }

  int _asking = 0, _beats = 0;

  /// Every few seconds.
  void beat() {
    final mesh = _mesh;
    if (mesh == null || phase != Phase.ready) return;
    pump();
    unawaited(_airFiles());
    unawaited(_wantNext());
    if (++_beats % 120 == 0) unawaited(_reoffer());
    if (mesh.neighbours == 0) return;
    // Every two minutes.
    if (_beats % 24 == 0) unawaited(_sayHere().catchError((_) {}));
    if (_beats % 24 == 12) unawaited(room?.hello().catchError((_) {}));
    if (online) {
      // Tickets stay good for a while, and new messages keep coming.
      if (_beats % 3 == 0) _errandsIn(Duration.zero);
    } else if (sharing && now - _asking > 5 * 60000) {
      _asking = now;
      mesh.askForMail((m) => b64(_account.sign(m).toBytes()));
    }
  }

  /// Whether phones nearby may use our connection, and we theirs.
  bool sharing = true;
  Future<void> setSharing(bool on) async {
    sharing = on;
    await db.set('share_net', on ? null : '0');
    _changed();
  }

  Timer? _errandTimer;
  void _errandsIn(Duration d) => _errandTimer ??= Timer(d, () {
    _errandTimer = null;
    unawaited(_errands());
  });

  /// Bytes that others may use of our connection in an hour. A phone nearby could
  /// otherwise spend all our data with nonsense.
  static int allowance = 10 << 20;
  int _spentIn = 0, _spent = 0;
  bool _afford(int bytes) {
    final h = now ~/ 3600000;
    if (h != _spentIn) _spent = 0;
    _spentIn = h;
    return (_spent += bytes) <= allowance;
  }

  bool _onErrand = false;
  Relay? _cannot; // An older server, which does not know these requests.

  /// Passes on what phones nearby could not send themselves, and collects what
  /// waits for them. All of it is sealed, and none of it says who it is from.
  Future<void> _errands() async {
    final r = relay, mesh = _mesh;
    if (_onErrand || r == null || mesh == null || !online || !sharing || phase != Phase.ready || identical(_cannot, r)) return;
    _onErrand = true;
    try {
      while (true) {
        final up = mesh.errands(50);
        if (up.isEmpty || !_afford(up.fold(0, (n, e) => n + e.body.length))) break;
        await r.request({'t': 'carry', 'to': [for (final e in up) {'d': e.to, 'b': e.body}]});
        mesh.done([for (final e in up) e.id]);
      }
      final tickets = mesh.tickets;
      if (tickets.isNotEmpty && mesh.neighbours > 0 && _afford(1000)) {
        final got = await r.request({'t': 'fetch', 'tickets': tickets});
        for (final m in got['to'] as List? ?? const []) {
          if (_afford((m['b'] as String).length)) mesh.pass(m['d'] as String, m['b'] as String);
        }
      }
    } on RelayError catch (e) {
      if (e.code == 'unknown_request') _cannot = r;
    } catch (_) {
      // Tried again soon.
    } finally {
      _onErrand = false;
    }
  }

  // ------------------------------------------------------------------ receive

  List<CallSignal>? _heldCalls;

  /// Passes on what calls say. While we catch up it is held back, because most
  /// of it is out of date by then, and answering it all would take far longer
  /// than reading it. Someone ringing or hanging up is never kept waiting.
  void _heard(CallSignal s) {
    final held = _heldCalls;
    if (held == null) return _calls.add(s);
    held.add(s);
    if (const {'ring', 'end'}.contains(s.data['a'])) _releaseCalls();
  }

  void _releaseCalls() {
    final held = _heldCalls;
    if (held == null || held.isEmpty) return;
    _heldCalls = [];
    stillTrue(held).forEach(_calls.add);
  }

  /// One batch after another, even when a new connection brings the next while
  /// we are still busy. Order matters: a message, then the word to delete it.
  Future<void> _onMessages(List<({int seq, String body, int? age})> msgs) => _batches.run(() => _batch(msgs));
  final _batches = Lock();

  Future<void> _batch(List<({int seq, String body, int? age})> msgs) async {
    if (msgs.length > 1) _heldCalls = [];
    try {
      await _takeAll(msgs);
    } finally {
      _releaseCalls();
      _heldCalls = null;
    }
  }

  Future<void> _takeAll(List<({int seq, String body, int? age})> msgs) async {
    final from = relay;
    final done = <int>[];
    // Several in one go. Taking turns with what we send ourselves, one by one,
    // made catching up during a call take half a minute.
    for (var i = 0; i < msgs.length; i += 20) {
      final part = msgs.skip(i).take(20);
      Future<bool> take() async {
        for (final m in part) {
          if (await _takeOne(m.body, age: m.age) == _Got.broken) return false;
        }
        return true;
      }

      bool got;
      try {
        got = await _lock.run(() => part.length > 1 ? db.swiftly(take) : take());
      } catch (_) {
        got = false;
      }
      // Only what is safely stored, as the server forgets it then.
      if (got) done.addAll([for (final m in part) m.seq]);
      if (!got) {
        // Our storage is full or damaged. Not acknowledged, so the relay keeps
        // the rest until we come back for it.
        problem = 'storage';
        from?.ack(done);
        await from?.stop();
        _changed();
        Timer(const Duration(seconds: 30), () {
          if (identical(from, relay) && phase == Phase.ready) reconnect();
        });
        return;
      }
    }
    from?.ack(done);
    pump();
  }

  /// Processes one sealed envelope, from the relay or from the mesh.
  Future<void> receive(String body, {bool mesh = false}) => _take(body, mesh: mesh);

  Future<_Got> _take(String body, {bool mesh = false, bool stash = true}) => _lock.run(() => _takeOne(body, mesh: mesh, stash: stash));

  /// The same for whoever holds the lock.
  Future<_Got> _takeOne(String body, {bool mesh = false, int? age, bool stash = true}) async {
    for (var tries = 0; ; tries++) {
      try {
        await _open(body, mesh, age);
        return _Got.done;
      } on _Later {
        // Strangers nearby can send any amount, so little of it is kept.
        if (stash && (await db.one('SELECT count(*) AS n FROM stash'))!['n'] as int < (mesh ? 100 : 2000)) {
          await db.run('INSERT INTO stash(body,ts) VALUES(?,?)', [body, now]);
        }
        return _Got.later;
      } catch (e) {
        // Not for us, corrupted, or forged: nothing useful can be done with it.
        if (!'$e'.contains('SqliteException')) return _Got.done;
        // The transaction was undone, so forget what it changed in memory.
        try {
          await _reloadAccount();
          await db.set('probe', '$now');
        } catch (_) {
          return _Got.broken;
        }
        // Storage works, so it is this message. It must not hold up the others.
        if (tries > 0) return _Got.done;
      }
    }
  }

  Future<void> _retryStash() async {
    for (final r in await db.all('SELECT * FROM stash ORDER BY id')) {
      if (now - (r['ts'] as int) < 14 * _day && await _take(r['body'] as String, stash: false) != _Got.done) return;
      await db.run('DELETE FROM stash WHERE id=?', [r['id']]);
    }
  }

  int _asked = 0, _askedAt = 0;

  /// Anyone near can name people we do not know. Looking them all up would use
  /// up what the server allows us.
  bool _mayAsk() {
    final m = now ~/ 60000;
    if (m != _askedAt) _asked = 0;
    _askedAt = m;
    return ++_asked <= 5;
  }

  Future<void> _open(String body, bool mesh, int? age) async {
    final o = jsonDecode(utf8.decode(await Seal.open(_sealKey, unb64(body)))) as Json;
    final from = o['u'] as String, dev = o['d'] as String, curve = o['c'] as String;
    if (!isKey(from) || !isKey(dev)) return;
    if (phase == Phase.linking) return _openLink(o);
    if (phase != Phase.ready) return;
    if (o['y'] == _live) return _openLive(from, dev, curve, o);
    if (o['y'] == _meeting) return _openMeeting(from, dev, curve, o['b'] as String);

    final p = await db.one('SELECT state,list FROM peers WHERE uid=?', [from]), list = p?['list'] as String? ?? '';
    if (p?['state'] == 'blocked') return;
    // The account key vouches for the device, and the device list for its curve key.
    bool listed(List<Json> l) => l.any((d) => d['id'] == dev && d['c'] == curve);
    if (list == '' || !listed(_devices(jsonDecode(list)['l'] as String))) {
      if (mesh && online && !_mayAsk()) return;
      if (!listed(await _devicesOf(from, refresh: true))) return;
    }

    final type = o['y'] as int, ct = o['b'] as String;
    var after = <void Function()>[];
    Json? inner;
    final mark = 'x:${b64(sha256(utf8.encode(ct)).sublist(0, 12))}';
    // Often comes twice: over the internet, and through phones nearby.
    if (await db.one('SELECT 1 AS x FROM seen WHERE id=?', [mark]) != null) return;
    await db.transaction(() async {
      final plain = await _decrypt(dev, curve, type, ct);
      if (plain == null) return;
      await _firstTime(mark);
      inner = jsonDecode(plain) as Json;
      // Older versions do not name the person, only the device.
      if (inner!['u'] != from || inner!['to'] != device || (inner!['r'] ?? uid) != uid) return;
      if (mesh) _heardNear[from] = now;
      final m = inner!['m'] as Json;
      after = await _apply(from, dev, m, mesh, age);
      if (mesh && after.isNotEmpty && m['t'] == 'msg' && isId(m['id'])) {
        await db.run('UPDATE msgs SET via=1 WHERE id=? AND sender=?', [m['id'], from]);
      }
    });
    if (inner == null) {
      await _resync(from, dev);
      return;
    }
    final lv = inner!['lv'] as int? ?? 0;
    final known = (await db.one('SELECT ver FROM peers WHERE uid=?', [from]))?['ver'] as int? ?? 0;
    if (lv > known && online) {
      try {
        await _fetchList(from);
      } on _Later {
        // The next message will prompt another attempt.
      }
    }
    for (final f in after) {
      f();
    }
  }

  Future<String?> _decrypt(String dev, String curve, int type, String ct) async {
    for (final s in await _sessions(dev)) {
      try {
        final p = s.decrypt(messageType: type, ciphertext: ct);
        await _saveSession(dev, s, known: true);
        return p;
      } catch (_) {
        continue;
      }
    }
    if (type != 0) return null;
    try {
      final r = _account.createInboundSession(
        theirIdentityKey: vod.Curve25519PublicKey.fromBytes(unb64(curve)),
        preKeyMessageBase64: ct,
      );
      await _saveSession(dev, r.session);
      await _saveAccount();
      return r.plaintext;
    } catch (_) {
      return null;
    }
  }

  /// Something arrived that no session can read. Start a new session and ask
  /// for whatever we missed, at most once an hour per device.
  Future<void> _resync(String from, String dev) async {
    final last = int.parse(await db.get('rs:$dev') ?? '0');
    if (now - last < 3600000 || !online) return;
    // The envelope does not prove who sent it, and answering tells them that we
    // are here, so only people we already talk to get an answer.
    if (from != uid && !((await peer(from))?.isContact ?? false) && !await _sharesGroup(from)) return;
    for (final d in await _devicesOf(from)) {
      if (d['id'] == dev) await _newSession(d);
    }
    await _job(from, {'t': 'resync'}, dev: dev);
    await db.set('rs:$dev', '$now');
  }

  Future<bool> _sharesGroup(String u) async =>
      await db.one("SELECT 1 AS x FROM chats, json_each(chats.state,'\$.members') j WHERE chats.kind='group' AND json_extract(j.value,'\$.u')=?", [u]) != null;

  Future<bool> _firstTime(String id) async {
    if (await db.one('SELECT 1 AS x FROM seen WHERE id=?', [id]) != null) return false;
    await db.run('INSERT INTO seen VALUES(?,?)', [id, now]);
    return true;
  }

  /// Applies one authenticated message. Returns work to do after the commit.
  Future<List<void Function()>> _apply(String from, String dev, Json m, bool mesh, int? age) async {
    final after = <void Function()>[];
    if (!isId(m['i'])) return after;
    final self = from == uid;
    final fresh = await _firstTime('$dev:${m['i']}');
    if (!fresh) {
      // A repeat over the mesh means our receipt was lost.
      if (mesh && m['t'] == 'msg' && !self && isId(m['id'])) {
        await _job(from, {'t': 'rcpt', 's': 2, 'ids': [m['id']]});
      }
      return after;
    }
    final row = await db.one('SELECT * FROM peers WHERE uid=?', [from]);
    final state = row?['state'] as String? ?? 'known';

    if (self && m['t'] == 'sync') {
      await _applySync(m);
      return [_wrote];
    }
    if (self && !const {'group', 'resync', 'call'}.contains(m['t'])) return after;

    switch (m['t']) {
      case 'hello':
        final trusted = state == 'contact' || state == 'out' || (m['k'] != null && m['k'] == await db.get('invite'));
        await _setPeer(from, state: trusted ? 'contact' : 'in');
        await _callsThemselves(from, m['n']);
        if (trusted) {
          await _ensureChat(from);
          await _job(from, {'t': 'hello_ok', 'n': name});
          await _givePhoto(from, uid);
          await _giveAbout(from);
        await _giveNearKey(from);
          await _syncPeer(from);
        }
      case 'hello_ok':
        if (state != 'out' && state != 'contact') return after;
        await _setPeer(from, state: 'contact');
        await _callsThemselves(from, m['n']);
        await _givePhoto(from, uid);
        await _giveAbout(from);
        await _giveNearKey(from);
        await _syncPeer(from);
      case 'profile':
        await _callsThemselves(from, m['n']);
      case 'about':
        if (state == 'contact' || state == 'out') await _storeAbout(from, m);
      case 'photo':
        final g = m['g'] == null ? null : await group('${m['g']}');
        if (m['g'] == null) {
          if (state == 'contact' || state == 'out') await _storePhoto(from, m);
        } else if (g != null && g.isAdmin(from) && g.has(uid) && await _storePhoto(g.id, m) && m['new'] == 1) {
          await _info(g.id, '${await _nameOf(from)} changed the group photo');
        }
      case 'msg':
        final chat = await _chatFor(from, m);
        if (chat == null) return after;
        if (chat == from && state == 'known') await _setPeer(from, state: 'in');
        if (await _uploaded(from, chat, m, after)) return after;
        final id = await _insert(m['id'], chat, from, m, status: 0);
        if (id == null) return after;
        final msg = await message(id);
        // Receipts would tell a stranger that this account is active.
        if (state == 'contact' || state == 'out' || chat != from) {
          await _job(from, {'t': 'rcpt', 's': 2, 'ids': [id]});
        }
        if (msg != null && msg.sender == from) {
          after.add(() => _stopTyping(chat, from));
          after.add(() => _incoming.add(msg));
          // Someone we have not accepted cannot make us download anything.
          final known = state == 'contact' || state == 'out' || chat != from;
          if (known && msg.kind == 'file' && !msg.once && (msg.body['size'] as int? ?? 0) <= 10 << 20) {
            after.add(() => msg.body['blob'] == null ? _want(msg.id) : _fetchSoon(msg));
          }
        }
      case 'near_key':
        if (state == 'contact') await _keepNearKey(from, m['k']);
      case 'room':
        final r = RoomKey.parse(m['c']);
        if (state == 'contact' && r != null && _recent(m)) {
          roomInvites[from] = r;
          after.add(_changed);
        }
      case 'want':
        if (mesh && _recent(m) && isId(m['id'])) after.add(() => unawaited(_serve(from, dev, m).catchError((_) {})));
      case 'here':
        if (mesh && _recent(m) && _wanted.containsKey(m['id'])) after.add(() => unawaited(_collect(from, m).catchError((_) {})));
      case 'part':
        if (mesh && _wanted.containsKey(m['id'])) after.add(() => unawaited(_part(from, m).catchError((_) {})));
      case 'rcpt':
        for (final id in (m['ids'] as List).take(1000)) {
          await _receipt(from, id as String, m['s'] == 3 ? 3 : 2, mesh: mesh);
        }
      case 'edit':
        final id = await _stored(from, m['id']);
        // Someone taken out of a group has nothing more to say there.
        if (!await _canSee(from, id)) return after;
        await db.run("UPDATE msgs SET body=json_set(body,'\$.text',?), edited=1 WHERE id=? AND sender=? AND kind IN ('text','file')", [_cap(m['text']), id, from]);
      case 'del':
        await _tombstone(await _stored(from, m['id']), from);
      case 'once':
        final id = m['id'];
        if (!isId(id) || await db.one("SELECT 1 AS x FROM msgs WHERE id=? AND sender=? AND kind='file' AND json_extract(body,'\$.once')=1", [id, uid]) == null) return after;
        await _receipt(from, id as String, 4, mesh: mesh);
        // Nobody left who could open it, so its key is of no use either.
        if ((await db.one('SELECT count(*) AS n FROM receipts WHERE msg=? AND state<4', [id]))!['n'] == 0) await _spend(id);
      case 'react':
        if (!await _canSee(from, m['id'] as String)) return after;
        final face = cleanReaction(m['e']);
        if (face == null) return after;
        await _react(m['id'] as String, from, face);
      case 'vote':
        if (!await _canSee(from, m['id'] as String)) return after;
        final was = await message(m['id'] as String);
        await _vote(m['id'] as String, from, m['p']);
        final game = was?.board == null ? null : await message(was!.id);
        // Our turn, or it is over. Worth coming back for.
        if (game != null && !self && state != 'blocked' && game.board!.moves > was!.board!.moves && (game.turn == uid || game.board!.over && (game.sender == uid || game.rival == uid))) {
          await db.run('UPDATE chats SET later=1 WHERE id=?', [game.chat]);
          after.add(() => _incoming.add(game));
        }
      case 'items':
        final all = m['all'];
        if (all is! List || !await _canSee(from, '${m['id']}')) return after;
        await _items(m['id'] as String, from, all);
      case 'ans':
        if (isKey(m['h']) && await _canSee(from, '${m['id']}')) await _promised(m['id'] as String, from, m['h'] as String);
      case 'open':
        final id = '${m['id']}';
        if (!await _canSee(from, id) || !await _opened(id, from, m['s'], m['text'])) return after;
        final q = await message(id);
        // The first one is news. More of them in a group are not.
        if (q != null && !self && q.given.entries.where((g) => g.key != uid && g.value != null).length == 1) {
          await db.run('UPDATE chats SET later=1 WHERE id=?', [q.chat]);
          after.add(() => _incoming.add(q));
        }
      // Strangers start with a request, not by changing a chat we never had.
      case 'pin' || 'timer' when m['g'] == null && !const {'contact', 'out', 'in'}.contains(state):
        return after;
      case 'pin':
        final chat = await _chatFor(from, m);
        if (chat == null || state == 'blocked' || !await _keepOnTop(chat, m['id'])) return after;
        if (m['id'] != '') await _info(chat, '${await _nameOf(from)} pinned a message');
      case 'timer':
        final chat = await _chatFor(from, m);
        if (chat == null) return after;
        final s = intIn(m['s'], 0, 31536000);
        await db.run('UPDATE chats SET timer=? WHERE id=?', [s, chat]);
        await _info(chat, '${await _nameOf(from)} ${_timerText(s)}');
      case 'group':
        final g = cleanGroup(m['g'], maxGroup);
        if (g != null) await _applyGroup(from, g, self);
      case 'leave':
        await _applyLeave(from, m['g'] as String);
      case 'call':
        if (!isId(m['c'])) return after;
        final call = {...m};
        if (m['a'] == 'ring') {
          // Group members may ring each other without being contacts. Who else is
          // in the call comes from the group as we know it, not from the caller.
          final g = m['g'] == null ? null : await group('${m['g']}');
          if (m['g'] != null && !(g != null && g.has(from) && g.has(uid))) return after;
          if (!self && g == null && state != 'contact') return after;
          final asked = m['people'];
          call['people'] = [from, if (g != null && asked is List) for (final p in asked) if (p != from && p is String && g.has(p)) p];
          // Brought into a call that is under way: a contact says who else is there.
          final there = <String, String>{};
          if (!self && g == null && m['with'] is List) {
            for (final p in (m['with'] as List).take(8)) {
              if (p is Map && isKey(p['u']) && p['u'] != uid && p['u'] != from) there[p['u'] as String] = _clean(p['n']);
            }
          }
          call.remove('with');
          if (there.isNotEmpty) call['with'] = [for (final e in there.entries) {'u': e.key, 'n': e.value}];
        } else if (!self && state != 'contact' && !callGuests.contains(from) && !await _sharesGroup(from)) {
          return after;
        }
        if (const {'add', 'added', 'unadd'}.contains(m['a'])) {
          if (self || !isKey(m['u'])) return after;
          call['n'] = _clean(m['n']);
        }
        // How long the relay held it is certain. Two phones' clocks may disagree.
        final sent = age != null ? now - age * 1000 : intIn(m['ts'], 0, now, now);
        after.add(() => _heard(CallSignal(from, dev, call, DateTime.fromMillisecondsSinceEpoch(sent))));
      case 'resync':
        // Asked for at most once an hour, so more often is meant to wear us out.
        if (now - int.parse(await db.get('rsin:$dev') ?? '0') < 600000) return after;
        await db.set('rsin:$dev', '$now');
        await _resend(from, dev);
        if (state == 'contact') await _givePhoto(from, uid);
    }
    return after..add(_wrote);
  }

  String _cap(Object? s) => cut(s, maxText);
  String _clean(Object? s) => cleanName(s);

  Future<String?> _chatFor(String from, Json m) async {
    final g = m['g'] as String?;
    if (g != null) {
      final s = await group(g);
      return s != null && s.has(from) ? g : null;
    }
    await _ensureChat(from);
    return from;
  }

  Future<bool> _canSee(String who, String msg) async {
    final r = await db.one('SELECT chat FROM msgs WHERE id=?', [msg]);
    if (r == null) return false;
    final c = r['chat'] as String;
    return c == who || who == uid || ((await group(c))?.has(who) ?? false);
  }

  /// Stores a message and returns the id it got here, or null if it is not valid.
  Future<String?> _insert(Object? given, String chat, String sender, Json m, {required int status}) async {
    final kind = m['kind'], body = cleanBody(kind, m['body'], maxText);
    if (!isId(given) || body == null) return null;
    var id = given as String;
    final taken = await db.one('SELECT chat,sender FROM msgs WHERE id=?', [id]);
    if (taken != null && (taken['chat'] != chat || taken['sender'] != sender)) id = _alias(sender, id);
    // The sender's clock may be wrong; never let it place a message in the future.
    final ts = intIn(m['ts'], 0, now + 1000, now);
    await db.run(
      'INSERT OR IGNORE INTO msgs(id,chat,sender,ts,kind,body,reply,status,ttl) VALUES(?,?,?,?,?,?,?,?,?)',
      [id, chat, sender, ts, kind, jsonEncode(body), isId(m['reply']) ? m['reply'] : null, status, intIn(m['ttl'], 0, 31536000)],
    );
    await db.run('UPDATE chats SET last=max(last,?)$_wakeUp WHERE id=?', [ts, chat]);
    return id;
  }

  /// Senders choose their ids, so somebody could use one twice to push out
  /// another person's message. The second one goes by this name instead.
  static String _alias(String sender, String id) => b64(sha256(utf8.encode('$sender|$id')).sublist(0, 16));

  Future<String> _stored(String sender, Object? id) async =>
      !isId(id) || await db.one('SELECT 1 AS x FROM msgs WHERE id=? AND sender=?', [id, sender]) != null ? '$id' : _alias(sender, id as String);

  Future<void> _info(String chat, String text) async {
    await db.run('INSERT INTO msgs(id,chat,sender,ts,kind,body,status) VALUES(?,?,?,?,?,?,3)', [
      newId(), chat, '', now, 'info', jsonEncode({'text': text}), //
    ]);
    await db.run('UPDATE chats SET last=? WHERE id=?', [now, chat]);
  }

  Future<void> _tombstone(String id, String sender) async {
    await db.run("UPDATE msgs SET kind='deleted', body='{}', reply=NULL, star=0 WHERE id=? AND sender=?", [id, sender]);
    if (await db.one("SELECT 1 AS x FROM msgs WHERE id=? AND kind='deleted'", [id]) != null) {
      await db.run('DELETE FROM reacts WHERE msg=?', [id]);
      await db.run('DELETE FROM votes WHERE msg=?', [id]);
      await db.run('DELETE FROM answers WHERE msg=?', [id]);
      await db.run('DELETE FROM items WHERE msg=?', [id]);
      await files.delete(id);
    }
  }

  Future<void> _react(String id, String who, String e) => e.isEmpty
      ? db.run('DELETE FROM reacts WHERE msg=? AND uid=?', [id, who])
      : db.run('INSERT INTO reacts VALUES(?,?,?) ON CONFLICT(msg,uid) DO UPDATE SET emoji=excluded.emoji', [
          id, who, e, //
        ]);

  /// Everything people can say, as opposed to notes the app makes itself.
  static const _said = "('text','file','poll','ask','game','luck','list','plan','face','costs','word','card','safe')";

  /// A vote in a poll, or all of someone's moves in a game so far.
  Future<void> _vote(String id, String who, Object? picks) async {
    final r = await db.one("SELECT * FROM msgs WHERE id=? AND kind IN ('poll','plan','game','word')", [id]);
    if (r == null) return;
    final m = Msg(r);
    if (m.board != null || m.secret.isNotEmpty) {
      if (m.board != null ? who != m.sender && who != m.rival || m.sender == m.rival : who == m.sender) return;
      final p = m.board != null ? cleanMoves(picks, m.board!.game) : cleanGuesses(picks, m.secret), was = await db.one('SELECT picks FROM votes WHERE msg=? AND uid=?', [id, who]);
      final had = was == null ? const <int>[] : _picks(was);
      // Moves are only ever added. Nobody can take one back.
      if (p.length <= had.length || had.indexed.any((h) => p[h.$1] != h.$2)) return;
      return db.run('INSERT OR REPLACE INTO votes VALUES(?,?,?)', [id, who, p.join(',')]);
    }
    final p = cleanVote(picks, m.choices.length, multi: m.manyChoices);
    p.isEmpty
        ? await db.run('DELETE FROM votes WHERE msg=? AND uid=?', [id, who])
        : await db.run('INSERT OR REPLACE INTO votes VALUES(?,?,?)', [id, who, p.join(',')]);
  }

  /// Changes to a shared list. Each thing on it keeps the change with the highest
  /// number, so everyone ends up with the same list in whatever order they arrive.
  Future<void> _items(String id, String who, List all) async {
    final m = await message(id);
    if (m == null || !_listed.contains(m.kind)) return;
    final first = (m.body['items'] as List? ?? const []).length, had = {for (final c in m.changes) c['item'] as String: c};
    var more = m.changes.where((c) => c['text'] != '').length;
    for (final v in all.take(maxItems)) {
      final c = cleanItem(v, first, now, people: m.sharing.length), was = had[c?.item];
      if (c == null) continue;
      final rev = was?['rev'] as int? ?? 0;
      // A number far ahead would put a thing out of everyone else's reach.
      if (c.rev > rev + 1000 || c.rev < rev || c.rev == rev && who.compareTo(was!['uid'] as String) <= 0) continue;
      if (was == null && c.text != '' && first + ++more > maxItems) continue;
      final row = {'msg': id, 'item': c.item, 'uid': who, 'rev': c.rev, 'state': c.state, 'at': was?['at'] ?? c.at, 'text': was?['text'] ?? c.text};
      had[c.item] = row;
      await db.run('INSERT OR REPLACE INTO items(msg,item,uid,rev,state,at,text) VALUES(?,?,?,?,?,?,?)', [...row.values]);
    }
  }

  static Json _change(Json c) => {'i': c['item'], 's': c['state'], 'r': c['rev'], if (c['text'] != '') ...{'n': c['text'], 'a': c['at']}};

  /// Ties an answer to its question and to whoever gave it, so that nobody can
  /// change theirs after reading ours, or pass off somebody else's.
  /// The question is part of it, so that no answer can be put under another.
  Future<String> _bound(String id, String who, String salt, String text) async {
    final q = await db.one("SELECT json_extract(body,'\$.text') AS q FROM msgs WHERE id=?", [id]);
    return b64(sha256(utf8.encode(jsonEncode(['tacitly-answer-v1', id, who, q?['q'] ?? '', salt, text]))));
  }

  Future<Json?> _answerOf(String id, String who) => db.one('SELECT * FROM answers WHERE msg=? AND uid=?', [id, who]);

  /// Somebody has settled on an answer. Now they may read ours, if there is one.
  Future<void> _promised(String id, String who, String hash) async {
    if (who == uid || await db.one("SELECT 1 AS x FROM msgs WHERE id=? AND kind='ask'", [id]) == null || await _answerOf(id, who) != null) return;
    await db.run('INSERT INTO answers(msg,uid,hash) VALUES(?,?,?)', [id, who, hash]);
    final ours = await _answerOf(id, uid);
    if (ours != null) await _job(who, {'t': 'open', 'id': id, 's': ours['salt'], 'text': ours['text']}, wake: 'msg');
  }

  /// The words behind an answer. False unless they are the ones promised.
  Future<bool> _opened(String id, String who, Object? salt, Object? text) async {
    if (salt is! String || !isId(salt) || text is! String || text.trim().isEmpty || text.length > maxAnswer) return false;
    final hash = await _bound(id, who, salt, text);
    // Their promise can get here before the question, and is lost then. They have
    // not read ours yet, so this is as good.
    if (await _answerOf(id, who) == null) await _promised(id, who, hash);
    final r = await _answerOf(id, who);
    if (r == null || r['text'] != null || hash != r['hash']) return false;
    await db.run('UPDATE answers SET salt=?, text=? WHERE msg=? AND uid=?', [salt, text, id, who]);
    return true;
  }

  Map<String, String?> _given(Iterable<Json> rows) {
    // Should one come early, it stays covered until we have answered.
    final may = rows.any((r) => r['uid'] == uid);
    return {for (final r in rows) r['uid'] as String: may ? r['text'] as String? : null};
  }

  /// False when it is not a message of this chat, or was there already.
  Future<bool> _keepOnTop(String chat, Object? id) async {
    if (id != '' && await db.one("SELECT 1 AS x FROM msgs WHERE id=? AND chat=? AND kind IN $_said", [id is String ? id : '', chat]) == null) return false;
    final was = (await db.one('SELECT top FROM chats WHERE id=?', [chat]))?['top'];
    if (was == id) return false;
    await db.run('UPDATE chats SET top=? WHERE id=?', [id == '' ? null : id, chat]);
    return true;
  }

  Future<void> _receipt(String from, String id, int s, {bool mesh = false}) async {
    final m = await db.one('SELECT chat,status FROM msgs WHERE id=? AND sender=?', [id, uid]);
    if (m == null) return;
    final chat = m['chat'] as String;
    final g = await group(chat);
    if (chat != from && !(g?.has(from) ?? false)) return;
    await db.run('INSERT INTO receipts VALUES(?,?,?) ON CONFLICT(msg,uid) DO UPDATE SET state=max(state,excluded.state)', [id, from, s]);
    await db.run('DELETE FROM jobs WHERE msg=? AND uid=? AND meshed>0', [id, from]);
    await db.run('DELETE FROM air WHERE msg=? AND uid=?', [id, from]);
    final need = g == null ? 1 : g.members.length - 1;
    final c = (await db.one('SELECT sum(state>=2) AS d, sum(state>=3) AS r FROM receipts WHERE msg=?', [id]))!;
    final status = (c['r'] as int) >= need ? 3 : ((c['d'] as int) >= need ? 2 : 1);
    await db.run('UPDATE msgs SET via=max(via,?), status=max(status,?) WHERE id=?', [mesh && (m['status'] as int) < 2 ? 1 : 0, status, id]);
  }

  /// A device lost its session with us: repeat what it never confirmed. Only what
  /// was sent to that person at the time: they may have joined a group since.
  Future<void> _resend(String to, String dev) async {
    final rows = await db.all(
      '''SELECT * FROM msgs WHERE sender=? AND ts>? AND kind IN $_said AND json_extract(body,'\$.up') IS NULL
         AND id NOT IN (SELECT msg FROM receipts WHERE uid=?3 AND state>=2)
         AND (chat=?3 OR id IN (SELECT msg FROM receipts WHERE uid=?3)) ORDER BY ts LIMIT 500''',
      [uid, now - 14 * _day, to],
    );
    for (final r in rows) {
      final chat = r['chat'] as String;
      if (chat != to && !((await group(chat))?.has(to) ?? false)) continue;
      // Between our own devices, messages travel as what we wrote, not received.
      await _job(to, to == uid ? {'t': 'sync', 'k': 'msg', 'chat': chat, 'm': _content(r)} : _content(r), dev: dev);
    }
    // Votes and moves have no receipts, but repeating them changes nothing.
    for (final v in await db.all('SELECT v.msg,v.picks,m.chat FROM votes v JOIN msgs m ON m.id=v.msg WHERE v.uid=? AND m.ts>? ORDER BY m.ts DESC LIMIT 100', [uid, now - 14 * _day])) {
      final chat = v['chat'] as String, p = _picks(v);
      if (to == uid) {
        await _job(to, {'t': 'sync', 'k': 'vote', 'id': v['msg'], 'p': p}, dev: dev);
      } else if (chat == to || ((await group(chat))?.has(to) ?? false)) {
        await _job(to, {'t': 'vote', 'id': v['msg'], 'p': p}, dev: dev);
      }
    }
    // Lists live longer than a chat about dinner, so these go back further.
    final lists = <String, (String, List<Json>)>{};
    for (final c in await db.all('SELECT i.*,m.chat FROM items i JOIN msgs m ON m.id=i.msg WHERE i.uid=? AND m.ts>? ORDER BY m.ts DESC LIMIT 1000', [uid, now - 90 * _day])) {
      (lists[c['msg'] as String] ??= (c['chat'] as String, [])).$2.add(_change(c));
    }
    for (final MapEntry(key: id, value: (chat, all)) in lists.entries) {
      if (to == uid) {
        await _job(to, {'t': 'sync', 'k': 'items', 'id': id, 'all': all}, dev: dev);
      } else if (chat == to || ((await group(chat))?.has(to) ?? false)) {
        await _job(to, {'t': 'items', 'id': id, 'all': all}, dev: dev);
      }
    }
  }

  Json _content(Json r) => {
    't': 'msg', 'id': r['id'], 'ts': r['ts'], 'kind': r['kind'], 'body': _shared(jsonDecode(r['body'] as String) as Json), //
    if (r['reply'] != null) 'reply': r['reply'],
    if (r['ttl'] != 0) 'ttl': r['ttl'],
    if ((r['chat'] as String).startsWith('g:')) 'g': r['chat'],
  };

  /// Without what only we need to know about a file that is still on this phone.
  static Json _shared(Json b) => b['up'] == null ? b : ({...b, 'near': 1}..remove('up')..remove('aired'));

  // -------------------------------------------------------------------- peers

  Future<void> _setPeer(String u, {String? name, String? state}) async {
    await db.run("INSERT OR IGNORE INTO peers(uid,state) VALUES(?,'known')", [u]);
    if (name != null && name.isNotEmpty) await db.run('UPDATE peers SET name=? WHERE uid=?', [name, u]);
    if (state != null) await db.run('UPDATE peers SET state=? WHERE uid=?', [state, u]);
  }

  /// Someone told us their name. A change is noted in the chat, so nobody can
  /// quietly turn into someone else.
  Future<void> _callsThemselves(String u, Object? n) async {
    final next = _clean(n), old = (await peer(u))?.name ?? '';
    if (next.isEmpty || next == old) return;
    await _setPeer(u, name: next);
    await _lookAlike(u, old, next);
    if (old.isEmpty || await db.one("SELECT 1 AS x FROM msgs WHERE chat=? AND kind<>'info' LIMIT 1", [u]) == null) return;
    await _info(u, '$old is now called $next');
  }

  /// Notes it in every group where [u] now goes by the name of somebody else.
  Future<void> _lookAlike(String u, String old, String next) async {
    for (final r in await db.all("SELECT state FROM chats WHERE kind='group'")) {
      final g = GroupState.of(jsonDecode(r['state'] as String) as Map);
      if (!g.has(u) || !g.has(uid)) continue;
      for (final m in g.members) {
        if (m.uid == u || (m.uid == uid ? name : (await peer(m.uid))?.label ?? m.name).toLowerCase() != next.toLowerCase()) continue;
        await _info(g.id, '${old.isEmpty ? 'Someone' : old} is now called $next, like another member');
        break;
      }
    }
  }

  Future<void> _ensureChat(String u) =>
      db.run("INSERT OR IGNORE INTO chats(id,kind,last) VALUES(?,'dm',?)", [u, now]);

  Future<String> _nameOf(String u) async {
    if (u == uid) return 'You';
    return (await peer(u))?.label ?? 'Unknown ${u.substring(0, 4)}';
  }

  Future<Peer?> peer(String u) async {
    final r = await db.one('SELECT * FROM peers WHERE uid=?', [u]);
    return r == null ? null : Peer(r);
  }

  Future<List<Peer>> peers(String state) async => [
    for (final r in await db.all("SELECT * FROM peers WHERE state=? ORDER BY CASE nick WHEN '' THEN name ELSE nick END COLLATE NOCASE", [state])) Peer(r),
  ];

  /// A different contact who already goes by [name], if there is one.
  Future<Peer?> namesake(String u, String name) async {
    for (final s in const ['contact', 'out']) {
      for (final p in await peers(s)) {
        if (p.uid != u && (Peer.sameName(p.label, name) || Peer.sameName(p.name, name))) return p;
      }
    }
    return null;
  }

  /// A private name for someone. Empty goes back to the one they chose.
  Future<void> setNick(String u, String nick) => _act(() async {
    await db.run('UPDATE peers SET nick=? WHERE uid=?', [_clean(nick), u]);
    await _syncPeer(u);
  });

  // ------------------------------------------------------------------- photos

  /// Everyone's photo, kept ready because lists draw many at once.
  final _photos = <String, Uint8List>{};

  /// The photo of a person or group, if there is one.
  Uint8List? photo(String id) => _photos[id];

  Future<void> _loadPhotos() async {
    await _loadAbout();
    _photos.clear();
    for (final r in await db.all('SELECT id,data FROM photos WHERE length(data)>0')) {
      if (isPhoto(r['data'] as Uint8List)) _photos[r['id'] as String] = r['data'] as Uint8List;
    }
  }

  /// False when it is not a photo, or older than the one we have.
  Future<bool> _storePhoto(String id, Json m) async {
    final data = cleanPhoto(m['p']), at = intIn(m['at'], 0, now + 1000, now);
    if (data == null || await db.one('SELECT 1 AS x FROM photos WHERE id=? AND ts>=?', [id, at]) != null) return false;
    await db.run('INSERT OR REPLACE INTO photos VALUES(?,?,?)', [id, data, at]);
    data.isEmpty ? _photos.remove(id) : _photos[id] = data;
    _drawn++;
    return true;
  }

  final _gave = <String, int>{};
  Future<Json?> _photoMessage(String id) async {
    final r = await db.one('SELECT data,ts FROM photos WHERE id=?', [id]);
    return r == null ? null : {'p': b64(r['data'] as Uint8List), 'at': r['ts']};
  }

  /// Our own photo, or that of a group, for someone who has not had it yet.
  Future<void> _givePhoto(String to, String id, {bool asked = true}) async {
    // Asking again and again must not keep us busy sending it.
    if (asked && now - (_gave['$to|$id'] ?? 0) < 3600000) return;
    _gave['$to|$id'] = now;
    final m = await _photoMessage(id);
    if (m != null) await _job(to, {'t': 'photo', ...m, if (id != uid) 'g': id});
  }

  /// Sets our own photo, or a group's when [id] is one. Null takes it away.
  Future<void> setPhoto(String id, Uint8List? jpeg) => _act(() async {
    final m = {'p': b64(jpeg ?? const []), 'at': now};
    final g = await group(id);
    if (g != null && !g.isAdmin(uid)) throw const FormatException('Only admins can change the group.');
    if (!await _storePhoto(id, m)) throw const FormatException('That picture cannot be used.');
    if (g == null) {
      for (final p in await peers('contact')) {
        await _job(p.uid, {'t': 'photo', ...m});
      }
    } else {
      await _broadcast(id, {'t': 'photo', 'new': 1, ...m});
      await _info(id, 'You changed the group photo');
    }
    await _sync({'k': 'photo', 'u': id, ...m});
  });

  // -------------------------------------------------------------------- about

  /// Our own line, as our contacts see it.
  About get about => _about;
  About _about = About.none;

  Future<void> _loadAbout() async {
    _drawn++;
    try {
      final m = jsonDecode(await db.get('about') ?? '{}') as Map;
      _about = About(cleanLine(m['s'], maxAbout), intIn(m['u'], 0, _farOff));
    } catch (_) {
      _about = About.none;
    }
  }

  /// Older news than what we have is ignored.
  Future<void> _storeAbout(String u, Json m) async {
    final at = intIn(m['at'], 0, now + 1000, now);
    await db.run('UPDATE peers SET about=?,about_until=?,about_at=? WHERE uid=? AND about_at<=?', [cleanLine(m['s'], maxAbout), intIn(m['u'], 0, _farOff), at, u, at]);
  }

  /// For someone who has not had it yet. Nothing is sent when it says nothing.
  Future<void> _giveAbout(String to) async {
    if (_about.now.isEmpty || now - (_gave['about|$to'] ?? 0) < 3600000) return;
    _gave['about|$to'] = now;
    await _job(to, {'t': 'about', ..._ownAbout(jsonDecode((await db.get('about'))!) as Json)});
  }

  static Json _ownAbout(Json m) => {'s': m['s'], 'u': m['u'], 'at': m['at']};

  /// What our contacts see beside our name, for [time] or until changed. It
  /// goes to each of them locked, like any message.
  Future<void> setAbout(String text, {Duration? time}) => _act(() async {
    final s = cleanLine(text, maxAbout), m = {'s': s, 'u': s.isEmpty || time == null ? 0 : now + time.inMilliseconds, 'at': now};
    await db.set('about', jsonEncode(m));
    await _loadAbout();
    for (final p in await peers('contact')) {
      _gave['about|${p.uid}'] = now;
      await _job(p.uid, {'t': 'about', ...m});
    }
    await _sync({'k': 'about', ...m});
  });

  // ------------------------------------------------------------------- typing

  // Who is writing is told only to devices connected at that moment and stored
  // nowhere. It stays out of the ratchet: most of these are never delivered, and
  // each gap would cost the session a key. The device's own signature takes the
  // place of the ratchet's proof of who sent it.
  static const _live = 9;
  final _typing = StreamController<String>.broadcast();
  final _writing = <String, Map<String, int>>{};
  final _toldTyping = <String, int>{}, _lastLive = <String, int>{};
  final _liveTimers = <String, Timer>{};
  bool _noLive = false;

  /// Emits a chat id whenever someone starts or stops writing there.
  Stream<String> get typing => _typing.stream;

  /// Who is writing in [chat] right now.
  List<String> typingIn(String chat) => [for (final e in (_writing[chat] ?? const <String, int>{}).entries) if (e.value > now) e.key];

  Future<bool> get typingShown async => await db.get('no_typing') == null;

  void _stopTyping(String chat, String who) {
    if (_writing[chat]?.remove(who) != null && !_typing.isClosed) _typing.add(chat);
  }

  /// Call on every keystroke. It tells the others at most every four seconds.
  Future<void> imTyping(String chat) async {
    if (!online || _noLive || now - (_toldTyping[chat] ?? 0) < 4000) return;
    _toldTyping[chat] = now;
    if (!await typingShown) return;
    await _sayLive(chat);
  }

  Future<void> _sayLive(String chat, [Json more = const {}]) async {
    final g = await group(chat);
    if (g == null ? (await peer(chat))?.state != 'contact' : !g.has(uid) || g.members.length > 20) return;
    final to = <Json>[];
    for (final u in await _audience(chat)) {
      final p = await db.one('SELECT list,state FROM peers WHERE uid=?', [u]);
      if (p == null || p['list'] == '' || p['state'] == 'blocked') continue;
      for (final d in _devices(jsonDecode(p['list'] as String)['l'] as String)) {
        final say = jsonEncode({'r': u, 'to': d['id'], 'at': now, if (g != null) 'g': chat, ...more});
        final outer = jsonEncode({'u': uid, 'd': device, 'c': _curve, 'y': _live, 'b': say, 's': b64(_account.sign('tacitly-live-v1|$say').toBytes())});
        to.add({'d': d['id'], 'b': b64(await Seal.seal(d['s'] as String, utf8.encode(outer.padRight(640))))});
      }
    }
    if (to.isEmpty) return;
    try {
      await relay?.request({'t': 'live', 'to': to});
    } on RelayError catch (e) {
      if (e.code == 'unknown_request') _noLive = true; // An older relay.
    }
  }

  // Two people holding their screens at the same time. Travels like typing, and
  // only ever because somebody presses, so it has no switch of its own.
  final _touched = <String, Timer>{};
  Future<void> _touches = Future.value();

  /// Whether the other person in [chat] is holding their screen right now.
  bool touchedIn(String chat) => _touched.containsKey(chat);

  /// Tells [chat], one other person, that we hold our screen, or let go of it.
  /// Say it again every few seconds: it runs out by itself after seven.
  Future<void> touch(String chat, bool on) {
    if (!online || _noLive) return Future.value();
    // In turn, so that letting go never overtakes the touch.
    return _touches = _touches.then((_) => _sayLive(chat, {'h': on ? 1 : 0})).catchError((_) {});
  }

  void _feltTouch(String chat, bool on) {
    final before = _touched.remove(chat)?..cancel();
    if (on) _touched[chat] = Timer(const Duration(seconds: 7), () => _feltTouch(chat, false));
    if ((before != null) != on && !_typing.isClosed) _typing.add(chat);
  }

  Future<void> _openLive(String from, String dev, String curve, Json o) async {
    if (from == uid) return;
    final state = (await peer(from))?.state;
    if (state == 'blocked' || state != 'contact' && !await _sharesGroup(from)) return;
    if (!(await _devicesOf(from)).any((d) => d['id'] == dev && d['c'] == curve)) return;
    final say = o['b'] as String;
    if (!verifySig(dev, 'tacitly-live-v1|$say', o['s'] as String)) return;
    final m = jsonDecode(say) as Json, at = m['at'];
    if (m['r'] != uid || m['to'] != device || at is! int || (at - now).abs() > 300000) return;
    if (at <= (_lastLive[dev] ?? 0)) return; // Seen before.
    final g = m['g'];
    if (g == null ? state != 'contact' : !((await group('$g'))?.has(from) ?? false)) return;
    final chat = g == null ? from : g as String, held = m['h'];
    if (held == null && !await typingShown) return;
    if (at <= (_lastLive[dev] ?? 0)) return; // A later one was quicker.
    _lastLive[dev] = at;
    if (held != null) return g == null ? _feltTouch(chat, held == 1) : null;
    (_writing[chat] ??= {})[from] = now + 6000;
    if (!_typing.isClosed) _typing.add(chat);
    _liveTimers['$chat|$from']?.cancel();
    _liveTimers['$chat|$from'] = Timer(const Duration(milliseconds: 6100), () {
      _liveTimers.remove('$chat|$from');
      if (typingIn(chat).contains(from) || _typing.isClosed) return;
      _writing[chat]?.remove(from);
      _typing.add(chat);
    });
  }

  // ------------------------------------------------------------------- drafts

  final _drafts = <String, String>{};
  final _draftTimers = <String, Timer>{};
  String draft(String chat) => _drafts[chat] ?? '';

  /// Remembers unsent text. Written down after a pause in typing.
  void setDraft(String chat, String text) {
    if (text == draft(chat)) return;
    text.isEmpty ? _drafts.remove(chat) : _drafts[chat] = text;
    _draftTimers[chat]?.cancel();
    _draftTimers[chat] = Timer(Duration(milliseconds: text.isEmpty ? 0 : 600), () => unawaited(_saveDrafts().catchError((_) {})));
  }

  /// Texts already sent off but not stored yet, which can take a moment while
  /// others are on their way. If the app closes first, they return as a draft.
  final _unsent = <(String, String)>[];

  /// Whether some of [_unsent] was written down, and must be taken out again.
  bool _unsentKept = false;

  Future<void> _saveDrafts() {
    _unsentKept = _unsent.isNotEmpty;
    final all = <String, String>{};
    for (final (chat, s) in [..._unsent, for (final e in _drafts.entries) (e.key, e.value)]) {
      all[chat] = all.containsKey(chat) ? '${all[chat]}\n$s' : s;
    }
    return db.set('drafts', all.isEmpty ? null : jsonEncode(all));
  }

  Future<Invite> invite() async => Invite(uid, name, '$server', await db.get('invite') ?? '', device: device, seal: _sealPub);

  /// Old links stop adding people automatically; they arrive as requests instead.
  /// Our other devices switch to the same new one, so theirs stop working too.
  Future<void> resetInvite() => _act(() async {
    final k = newId();
    await db.set('invite', k);
    await _sync({'k': 'invite', 'n': k});
  });

  /// Returns the chat id. Works offline; the hello is sent once connected.
  Future<String> addContact(Invite i) async {
    if (i.uid == uid) throw const FormatException('That is your own link.');
    if (Uri.parse(i.server).authority != server.authority) {
      throw FormatException('This person uses another relay (${Uri.parse(i.server).host}).');
    }
    await _lock.run(() async {
      final p = await peer(i.uid);
      await _setPeer(i.uid, name: p == null || p.name.isEmpty ? _clean(i.name) : null, state: p?.state == 'contact' ? null : 'out');
      await _ensureChat(i.uid);
      await _job(i.uid, {'t': 'hello', 'n': name, 'k': i.token}, wake: 'msg');
      await _syncPeer(i.uid);
      if (_mesh != null && i.device != '') await _meet(i);
    });
    _changed();
    unawaited(pump());
    return i.uid;
  }

  Future<void> accept(String u) => _act(() async {
    await _setPeer(u, state: 'contact');
    await _ensureChat(u);
    await _job(u, {'t': 'hello', 'n': name}, wake: 'msg');
    await _syncPeer(u);
  });

  Future<void> block(String u, {bool on = true}) => _act(() async {
    // Unblocking goes back to how things were, which for a stranger is a request.
    final was = (await peer(u))?.state;
    if (on && was != 'blocked') await db.set('was:$u', was);
    await _setPeer(u, state: on ? 'blocked' : await db.get('was:$u') ?? 'contact');
    if (on) await db.run('DELETE FROM jobs WHERE uid=?', [u]);
    // They must not see any longer when we are near, so the others get a new key.
    if (on && await db.get('near_key') != null) {
      final k = newId();
      await db.set('near_key', k);
      await _spreadNearKey(k, except: u);
    }
    _tokenSlot = -1;
    // They missed whatever we changed meanwhile, such as taking our photo away.
    if (!on && (await peer(u))?.state == 'contact') {
      final m = await _photoMessage(uid);
      await _job(u, {'t': 'profile', 'n': name});
      if (m != null) await _job(u, {'t': 'photo', ...m});
      if (await db.get('about') case final a?) await _job(u, {'t': 'about', ..._ownAbout(jsonDecode(a) as Json)});
    }
    await _syncPeer(u);
  });

  Future<void> setVerified(String u, bool v) => _act(() async {
    await db.run('UPDATE peers SET verified=? WHERE uid=?', [v ? 1 : 0, u]);
    await _syncPeer(u);
  });

  Future<void> rename(String n) => _act(() async {
    name = _clean(n);
    _drawn++;
    await db.set('name', name);
    for (final p in await peers('contact')) {
      await _job(p.uid, {'t': 'profile', 'n': name});
    }
    await _sync({'k': 'name', 'n': name});
  });

  Future<void> _act(Future<void> Function() f) async {
    await _lock.run(() => db.transaction(f));
    _wrote();
    unawaited(pump());
  }

  // ---------------------------------------------------------- own other devices

  Future<void> _sync(Json m) async {
    if ((await _devicesOf(uid)).length > 1) await _job(uid, {'t': 'sync', ...m});
  }

  Future<void> _syncPeer(String u) async {
    final p = (await peer(u))!;
    await _sync({'k': 'peer', 'u': u, 'n': p.name, 's': p.state, 'v': p.verified ? 1 : 0, 'a': p.nick});
  }

  Future<void> _applySync(Json m) async {
    switch (m['k']) {
      case 'name':
        name = _clean(m['n']);
        _drawn++;
        await db.set('name', name);
      case 'peer':
        final u = m['u'] as String;
        await _setPeer(u, name: _clean(m['n']), state: m['s'] as String);
        await db.run('UPDATE peers SET verified=? WHERE uid=?', [m['v'], u]);
        // Older versions do not know about nicknames.
        if (m['a'] != null) await db.run('UPDATE peers SET nick=? WHERE uid=?', [_clean(m['a']), u]);
        if (m['s'] == 'contact' || m['s'] == 'out') await _ensureChat(u);
      case 'about':
        final was = jsonDecode(await db.get('about') ?? '{}') as Map;
        if (intIn(m['at'], 0, _farOff) < intIn(was['at'], 0, _farOff)) return;
        await db.set('about', jsonEncode(_ownAbout(m)));
        await _loadAbout();
      case 'photo':
        if (m['u'] == uid || isGroupId(m['u'])) await _storePhoto(m['u'] as String, m);
      case 'flags':
        await _setFlags(m['chat'] as String, muted: intIn(m['m'], 0, _farOff), pinned: m['p'] == 1, archived: m['a'] == 1, later: m['u'] == 1);
      case 'invite':
        if (isId(m['n'])) await db.set('invite', m['n'] as String);
      case 'msg':
        final c = m['chat'] as String, x = m['m'] as Json;
        if (!c.startsWith('g:')) await _ensureChat(c);
        if (await _uploaded(uid, c, x, [])) return;
        final id = await _insert(x['id'], c, uid, x, status: c == uid ? 3 : 1);
        if (id != null) await _startTimers([id]);
      case 'edit':
        await db.run("UPDATE msgs SET body=json_set(body,'\$.text',?), edited=1 WHERE id=? AND sender=?", [_cap(m['text']), m['id'], uid]);
      case 'del':
        await _tombstone(m['id'] as String, uid);
      case 'once':
        await _spend(m['id'] as String);
      case 'unseal':
        await _unseal(m['id'] as String);
      case 'hide':
        await _erase([m['id'] as String]);
      case 'react':
        await _react(m['id'] as String, uid, m['e'] as String? ?? '');
      case 'star':
        await _star([for (final i in m['ids'] as List) i as String], m['on'] == 1);
      case 'vote':
        await _vote(m['id'] as String, uid, m['p']);
      case 'items':
        await _items(m['id'] as String, uid, m['all'] as List);
      case 'ans':
        final id = m['id'] as String, s = m['s'] as String, text = m['text'] as String;
        await db.run('INSERT OR IGNORE INTO answers VALUES(?,?,?,?,?)', [id, uid, await _bound(id, uid, s, text), s, text]);
      case 'pin':
        await _keepOnTop(m['chat'] as String, m['id']);
      case 'read':
        await _markRead(m['chat'] as String, m['ts'] as int);
      case 'timer':
        await db.run('UPDATE chats SET timer=? WHERE id=?', [intIn(m['s'], 0, 31536000), m['chat']]);
    }
  }

  // ----------------------------------------------------------------- messages

  Future<List<String>> _audience(String chat) async {
    if (chat == uid) return const []; // Notes go to our other devices only.
    final g = await group(chat);
    return g == null ? [chat] : [for (final m in g.members) if (m.uid != uid) m.uid];
  }

  /// Queues [m] for everyone in the chat, plus a copy for our other devices.
  Future<void> _broadcast(String chat, Json m, {String? msg, Json? sync, String wake = ''}) async {
    for (final u in await _audience(chat)) {
      await _job(u, {...m, if (chat.startsWith('g:')) 'g': chat}, msg: msg, wake: wake);
    }
    if (sync != null) await _sync(sync);
  }

  /// With [opens] it is a time capsule, which stays shut until then. A [quiet]
  /// one arrives without a notification.
  Future<String> sendText(String chat, String text, {String? reply, String? fx, DateTime? opens, bool quiet = false}) async {
    if (opens != null) return _post(chat, 'text', cleanBody('text', {'text': text.trim(), 'opens': opens.millisecondsSinceEpoch}, maxText)!, reply: reply);
    // Without anything to wait for it is stored for good just as soon.
    final kept = (chat, _cap(text.trim())), waits = _lock.busy;
    _unsent.add(kept);
    if (waits) unawaited(_saveDrafts().catchError((_) {}));
    try {
      return await _sendText(chat, kept.$2, reply, fx, quiet);
    } finally {
      _unsent.removeWhere((u) => identical(u, kept));
      if (_unsentKept) unawaited(_saveDrafts().catchError((_) {}));
    }
  }

  Future<String> _sendText(String chat, String s, String? reply, String? fx, bool quiet) async {
    final g = await group(chat);
    // Names as the group knows them: a nickname is nobody else's business.
    final found = g == null ? const <String>{} : namesFound(s, [for (final m in g.members) m.name]);
    final at = [for (final m in g?.members ?? const <Member>[]) if (m.uid != uid && found.contains(m.name)) m];
    return _post(chat, 'text', {
      'text': s, 'fx': ?fx, if (quiet) 'quiet': 1, if (at.isNotEmpty) 'at': [for (final m in at.take(20)) {'u': m.uid, 'n': m.name}], //
    }, reply: reply);
  }

  /// Asks a question with a few answers to choose from.
  Future<String> sendPoll(String chat, String question, List<String> choices, {bool many = false}) {
    final body = cleanBody('poll', {'text': question, 'opts': choices, if (many) 'multi': 1}, maxText);
    if (body == null) throw const FormatException('A poll needs a question and at least two different answers.');
    return _post(chat, 'poll', body);
  }

  /// A list that everyone in the chat can tick off and add to.
  Future<String> sendList(String chat, String title, List<String> items) {
    final body = cleanBody('list', {'text': title, 'items': items}, maxText);
    if (body == null) throw const FormatException('Give the list a name.');
    return _post(chat, 'list', body);
  }

  /// Puts [add] on a list, and ticks, unticks or takes off what is in [set].
  Future<void> changeList(String id, {List<String> add = const [], Map<String, int> set = const {}}) => _act(() async {
    final m = await message(id);
    if (m == null || !_listed.contains(m.kind)) return;
    final had = {for (final c in m.changes) c['item'] as String: c}, first = (m.body['items'] as List? ?? const []).length, people = m.sharing.length;
    final fresh = [for (final s in add) if (people > 0 ? cleanCost(s, people) : cleanLine(s, maxItem) case final t when t.isNotEmpty) t];
    if (first + had.values.where((c) => c['text'] != '').length + fresh.length > maxItems) throw const FormatException('This list is full. Start a new one.');
    final all = [
      for (final MapEntry(:key, :value) in set.entries) _change({'item': key, 'text': '', 'at': 0, ...?had[key], 'state': value, 'rev': (had[key]?['rev'] as int? ?? 0) + 1}),
      for (final (i, t) in fresh.indexed) {'i': newId(), 's': 0, 'r': 1, 'n': t, 'a': now + i},
    ];
    if (all.isEmpty) return;
    await _items(id, uid, all);
    await _broadcast(m.chat, {'t': 'items', 'id': id, 'all': all}, sync: {'k': 'items', 'id': id, 'all': all});
  });

  /// A place to write down who paid what, for everyone in the chat.
  Future<String> sendCosts(String chat, String title, String unit) async {
    final g = await group(chat), p = g == null ? await peer(chat) : null;
    final people = g == null ? [(uid, name), (chat, p?.name ?? '')] : [for (final m in g.members) (m.uid, m.name)];
    final body = cleanBody('costs', {'text': title, 'unit': unit, 'people': [for (final (u, n) in people) {'u': u, 'n': n}]}, maxText);
    if (body == null) throw const FormatException('Give it a name first.');
    return _post(chat, 'costs', body);
  }

  /// Writes down what [payer] paid for [sharers], by their places in the list.
  Future<void> addCost(String id, String what, int cents, int payer, List<int> sharers) => changeList(id, add: [jsonEncode([what, cents, payer, sharers])]);

  /// What is still to come, soonest first: plans we did not turn down, reminders
  /// and time capsules. Then lists with something left to do, newest first.
  /// Only the plans, which is quicker, with [plans].
  Future<({List<({int at, Msg m})> soon, List<Msg> lists})> agenda({bool plans = false}) async {
    final soon = <({int at, Msg m})>[], lists = <Msg>[], from = now - 3 * 3600000;
    final rows = await db.all(
      "SELECT m.* FROM msgs m INDEXED BY msgs_todo LEFT JOIN peers p ON p.uid=m.chat WHERE m.kind IN ('plan','list') AND coalesce(p.state,'') NOT IN ('blocked','in') "
      "AND (m.kind='list' AND ${plans ? 0 : 1} OR m.kind='plan' AND json_extract(m.body,'\$.at')>?) ORDER BY m.ts DESC LIMIT 200",
      [from],
    );
    for (final r in rows) {
      final m = (await message(r['id'] as String))!;
      if (m.kind == 'list') {
        if (m.entries.any((i) => !i.done)) lists.add(m);
      } else if (m.votes[uid]?.firstOrNull != 2) {
        soon.add((at: m.planned, m: m));
      }
    }
    if (plans) return (soon: soon..sort((a, b) => a.at.compareTo(b.at)), lists: lists);
    for (final r in await db.all("SELECT * FROM msgs WHERE json_extract(body,'\$.remind') IS NOT NULL ORDER BY ts DESC LIMIT 200")) {
      final m = Msg(r);
      if (m.planned == 0 || !soon.any((s) => s.m.id == m.id)) soon.add((at: m.remind, m: m));
    }
    for (final r in await db.all(
      "SELECT m.* FROM msgs m LEFT JOIN peers p ON p.uid=m.chat WHERE m.kind='text' AND json_extract(m.body,'\$.opens') IS NOT NULL AND json_extract(m.body,'\$.opened') IS NULL AND coalesce(p.state,'') NOT IN ('blocked','in') ORDER BY m.ts DESC LIMIT 200",
    )) {
      final m = Msg(r);
      if (!soon.any((s) => s.m.id == m.id)) soon.add((at: m.opens, m: m));
    }
    return (soon: soon..sort((a, b) => a.at.compareTo(b.at)), lists: lists);
  }

  /// Something to do together, at a time. We are going, or we would not ask.
  Future<String> sendPlan(String chat, String title, DateTime at, {String place = ''}) async {
    final body = cleanBody('plan', {'text': title, 'at': at.millisecondsSinceEpoch, 'place': place}, maxText);
    if (body == null) throw const FormatException('A plan needs a name and a time.');
    final id = await _post(chat, 'plan', body);
    await vote((await message(id))!, 0);
    return id;
  }

  /// Our own drawn face in one of [moods].
  Future<String> sendFace(String chat, List<int> face, int mood) => _post(chat, 'face', cleanBody('face', {'f': face, 'm': mood}, maxText)!);

  /// Asks something that everyone answers before they can read the others.
  Future<String> askFirst(String chat, String question) {
    final body = cleanBody('ask', {'text': question}, maxText);
    if (body == null) throw const FormatException('Write a question first.');
    return _post(chat, 'ask', body);
  }

  /// Our answer, which is final. Everyone hears that we have one, and those who
  /// have settled on theirs get to read it.
  Future<void> answer(String id, String text) => _act(() async {
    final m = await message(id), s = cut(text.trim(), maxAnswer);
    if (m == null || m.kind != 'ask' || s.isEmpty || m.given.containsKey(uid) || m.isHands && !const {'0', '1', '2'}.contains(s)) return;
    final salt = b64(randomBytes(16)), hash = await _bound(id, uid, salt, s);
    await db.run('INSERT INTO answers VALUES(?,?,?,?,?)', [id, uid, hash, salt, s]);
    await _broadcast(m.chat, {'t': 'ans', 'id': id, 'h': hash}, sync: {'k': 'ans', 'id': id, 's': salt, 'text': s});
    final there = await _audience(m.chat);
    for (final who in m.given.keys.where(there.contains)) {
      await _job(who, {'t': 'open', 'id': id, 's': salt, 'text': s}, wake: 'msg');
    }
  });

  /// Invites [rival] to a game. They begin.
  Future<String> startGame(String chat, Game g, String rival) => _post(chat, 'game', cleanBody('game', {'g': g.name, 'b': rival}, maxText)!);

  /// Our next move. Does nothing when it is not our turn, or not allowed.
  Future<void> move(String id, int place) => _act(() async {
    final m = await message(id);
    if (m == null || m.turn != uid || m.board!.land(place) == null) return;
    final p = [...?m.votes[uid], place];
    await _vote(id, uid, p);
    await _broadcast(m.chat, {'t': 'vote', 'id': id, 'p': p}, sync: {'k': 'vote', 'id': id, 'p': p}, wake: 'msg');
  });

  /// A word for the others to guess.
  Future<String> sendWord(String chat, String word) {
    final body = cleanBody('word', {'word': word.trim().toLowerCase()}, maxText);
    if (body == null) throw const FormatException('Pick one word of four to six letters, from A to Z.');
    return _post(chat, 'word', body);
  }

  /// Our next guess. Does nothing when we are done, or it is not a word that fits.
  Future<void> guess(String id, String word) => _act(() async {
    final m = await message(id);
    if (m == null || m.solved(uid) || !isWord(word) || word.length != m.secret.length) return;
    final p = [...?m.votes[uid], numberOf(word)];
    await _vote(id, uid, p);
    await _broadcast(m.chat, {'t': 'vote', 'id': id, 'p': p}, sync: {'k': 'vote', 'id': id, 'p': p});
  });

  /// Rock, paper, scissors. Everyone answers it with [answer].
  Future<String> sendHands(String chat) => _post(chat, 'ask', cleanBody('ask', {'hands': 1}, maxText)!);

  /// Tells people that we are fine, or need help. Goes ahead of everything else.
  Future<void> checkIn(List<String> chats, {required bool help, String note = '', ({double lat, double lon, int acc})? at, int? battery}) async {
    final body = cleanBody('safe', {
      's': help ? 'help' : 'ok', 'text': note, if (at != null) ...{'la': at.lat, 'lo': at.lon, 'acc': at.acc}, 'bat': ?battery, //
    }, maxText)!;
    for (final c in chats) {
      await _post(c, 'safe', body);
    }
  }

  /// Passes on someone we know, by the name they gave themselves. Whoever gets
  /// it can ask to be added, which is still up to them.
  Future<String> sendPerson(String chat, String who) async {
    final p = await peer(who), body = p == null || p.state != 'contact' ? null : cleanBody('card', {'who': who, 'name': p.name.isEmpty ? p.label : p.name}, maxText);
    if (body == null) throw const FormatException('You can share people who have accepted you.');
    return _post(chat, 'card', body);
  }

  /// Lets chance decide, and shows everyone how it went.
  Future<String> tryLuck(String chat, Luck l, {String text = '', List<String> choices = const []}) {
    final r = Random.secure(), sides = l == Luck.pick ? choices.length.clamp(1, maxChoices) : l.sides;
    final body = cleanBody('luck', {'text': text, 'g': l.name, 'v': [for (var i = 0; i < (l == Luck.dice ? 2 : 1); i++) r.nextInt(sides)], 'opts': choices}, maxText);
    if (body == null) throw const FormatException('Write at least two different choices, and ten at most.');
    return _post(chat, 'luck', body);
  }

  /// Our vote in a poll. Choosing the same again takes it back.
  Future<void> vote(Msg m, int choice) => _act(() async {
    final had = (await message(m.id))?.votes[uid] ?? const <int>[];
    final p = had.contains(choice) ? [for (final i in had) if (i != choice) i] : [if (m.manyChoices) ...had, choice];
    await _vote(m.id, uid, p);
    if (m.planned > 0) {
      // An hour before, unless we asked for some other time ourselves.
      final before = m.planned - 3600000, set = (await message(m.id))?.remind ?? 0;
      if (p.contains(0) && set == 0 && before > now + 60000) await _remind(m.id, before);
      if (!p.contains(0) && set == before) await _remind(m.id, null);
    }
    await _broadcast(m.chat, {'t': 'vote', 'id': m.id, 'p': p}, sync: {'k': 'vote', 'id': m.id, 'p': p});
  });

  /// Keeps a message at the top of the chat for everyone. Null takes it away.
  Future<void> keepOnTop(String chat, String? id) => _act(() async {
    if (!await _keepOnTop(chat, id ?? '')) return;
    if (id != null) await _info(chat, 'You pinned a message');
    await _broadcast(chat, {'t': 'pin', 'id': id ?? ''}, sync: {'k': 'pin', 'chat': chat, 'id': id ?? ''});
  });

  /// Our own chat, made when it is first opened.
  Future<String> notes() async {
    await _act(() => _ensureChat(uid));
    return uid;
  }

  /// Sends a copy of [m] to another chat. Files are encrypted and uploaded
  /// again, so the two copies cannot be linked and expire on their own.
  /// Photos passed on together stay together when they share a new [album].
  Future<void> forward(Msg m, String chat, {String? album}) async {
    if (m.sealed || m.once) return;
    if (m.kind == 'face' || m.kind == 'card') {
      await _post(chat, m.kind, m.body);
    } else if (m.kind == 'text') {
      await _post(chat, 'text', {'text': m.text, 'fwd': 1});
    } else if (m.kind == 'file') {
      final b = m.body;
      await sendFile(chat, await fetchFile(m), fileName: b['name'] as String? ?? '', mime: b['mime'] as String? ?? '', caption: m.text, extra: {
        for (final k in const ['w', 'h', 'voice', 'secs', 'wave', 'stk']) k: ?b[k], 'fwd': 1, 'alb': ?album, //
      });
    }
  }

  Future<String> _post(String chat, String kind, Json body, {String? reply, String? id}) async {
    final mid = id ?? newId();
    await _act(() async {
      final ttl = (await db.one('SELECT timer FROM chats WHERE id=?', [chat]))?['timer'] as int? ?? 0;
      await db.run('INSERT INTO msgs(id,chat,sender,ts,kind,body,reply,ttl,status) VALUES(?,?,?,?,?,?,?,?,?)', [
        mid, chat, uid, now, kind, jsonEncode(body), reply, ttl, chat == uid ? 3 : 0, //
      ]);
      await db.run('UPDATE chats SET last=?, archived=0 WHERE id=?', [now, chat]);
      if (body['up'] == null) await _dispatch(mid);
      await _startTimers([mid]);
    });
    return mid;
  }

  Future<void> _dispatch(String id) async {
    final r = (await db.one('SELECT * FROM msgs WHERE id=?', [id]))!;
    final m = _content(r);
    final chat = r['chat'] as String;
    for (final u in await _audience(chat)) {
      await db.run('INSERT OR IGNORE INTO receipts VALUES(?,?,0)', [id, u]);
    }
    await _broadcast(chat, m, msg: id, sync: {'k': 'msg', 'chat': chat, 'm': m}, wake: m['kind'] == 'safe' ? 'sos' : (m['body'] as Map)['quiet'] == 1 ? '' : 'msg');
  }

  Future<String> sendFile(String chat, Uint8List data, {required String fileName, required String mime, String caption = '', Json extra = const {}, String? reply}) async {
    if (data.length > 100 << 20) throw const FormatException('Files can be up to 100 MB.');
    final id = newId();
    final e = await FileCipher.lock(data);
    await files.write(id, e.data);
    await _post(chat, 'file', {
      ...extra, 'name': fileName, 'mime': mime, 'size': data.length, 'key': e.key, 'up': 1, //
      if (caption.isNotEmpty) 'text': caption,
    }, reply: reply, id: id);
    unawaited(_resumeUploads());
    unawaited(_airFiles());
    return id;
  }

  bool _uploading = false;
  Future<void> _resumeUploads() async {
    if (_uploading) return;
    _uploading = true;
    try {
      while (online && phase == Phase.ready) {
        final r = await db.one("SELECT id FROM msgs WHERE kind='file' AND sender=? AND json_extract(body,'\$.up')=1 ORDER BY ts LIMIT 1", [uid]);
        if (r == null) break;
        final id = r['id'] as String;
        final data = await files.read(id);
        String? blob;
        if (data != null) {
          // Gone from the server soon after it disappears from the chat.
          final ttl = (await db.one('SELECT ttl FROM msgs WHERE id=?', [id]))?['ttl'] as int? ?? 0;
          blob = await relay!.upload(data, ttl: ttl == 0 ? null : Duration(days: 1, seconds: ttl));
        }
        await _act(() async {
          if (blob == null) return db.run('DELETE FROM msgs WHERE id=?', [id]);
          await db.run("UPDATE msgs SET body=json_remove(json_set(body,'\$.blob',?),'\$.up','\$.aired') WHERE id=? AND kind='file'", [blob, id]);
          final still = await db.one("SELECT json_extract(body,'\$.once') AS o FROM msgs WHERE id=? AND kind='file'", [id]);
          if (still != null) await _dispatch(id);
          // We chose the photo ourselves, so we need no second copy of it.
          if (still?['o'] == 1) await files.delete(id);
        });
      }
    } catch (_) {
      Timer(const Duration(seconds: 15), _resumeUploads);
    } finally {
      _uploading = false;
    }
  }

  final _toFetch = <Msg>[];
  final _fetched = <String, ({int day, int bytes})>{};
  int _fetchers = 0;

  /// How much one person can make us download by ourselves in a day. Anything
  /// past that waits until it is looked at.
  static const maxFetched = 200 << 20;

  /// Downloads a file that just arrived, no more than two at a time.
  void _fetchSoon(Msg m) {
    final day = now ~/ _day, was = _fetched[m.sender];
    // Even the smallest one costs something.
    final all = (was?.day == day ? was!.bytes : 0) + max<int>(64 << 10, intIn(m.body['size'], 0, 100 << 20));
    if (all > maxFetched || _toFetch.length >= 500) return;
    _fetched[m.sender] = (day: day, bytes: all);
    _toFetch.add(m);
    if (_fetchers < 2) unawaited(_fetchAll());
  }

  Future<void> _fetchAll() async {
    _fetchers++;
    while (_toFetch.isNotEmpty) {
      final m = _toFetch.removeAt(0);
      try {
        await fetchFile(m);
      } catch (_) {} // Tried again when it is looked at.
    }
    _fetchers--;
  }

  /// Decrypted bytes of an attachment, downloading it first if needed.
  Future<Uint8List> fetchFile(Msg m) async {
    var data = await files.read(m.id);
    if (data == null) {
      final blob = (await message(m.id))?.body['blob'] as String? ?? m.body['blob'] as String?;
      final near = _mesh != null && direct != null && m.sender != uid && !m.once;
      if (blob == null && m.body['near'] != 1 || relay == null) throw RelayError('gone');
      if (blob == null || near && !online) {
        if (near) _want(m.id, again: true);
        throw RelayError(blob == null ? 'near' : 'offline');
      }
      data = await relay!.download(blob, max: intIn(m.body['size'], 0, 100 << 20));
      final plain = await FileCipher.unlock(data, m.body['key'] as Map);
      if (!m.once && await message(m.id) != null) await files.write(m.id, data);
      _changed();
      return plain;
    }
    return FileCipher.unlock(data, m.body['key'] as Map);
  }

  /// A photo that can be looked at one time. It is never stored here, and once
  /// this returns, nothing is left to get it with.
  Future<Uint8List> openOnce(String id) async {
    final m = await message(id);
    if (m == null || !m.once || m.spent || m.sender == uid) throw const FormatException('This photo was opened already.');
    final data = await fetchFile(m);
    await _act(() async {
      if ((await message(id))?.spent ?? true) throw const FormatException('This photo was opened already.');
      await _spend(id);
      final p = await peer(m.chat);
      if (await readReceipts && (p == null || p.isContact)) await _job(m.sender, {'t': 'once', 'id': id});
      await _sync({'k': 'once', 'id': id});
    });
    return data;
  }

  Future<void> _spend(String id) async {
    await db.run("UPDATE msgs SET body=json_set(json_remove(body,'\$.key','\$.blob','\$.name'),'\$.seen',1) WHERE id=? AND kind='file' AND json_extract(body,'\$.once')=1", [id]);
    await files.delete(id);
  }

  /// Opens a time capsule, on all our devices. Does nothing before its time.
  Future<void> openCapsule(String id) => _act(() async {
    await _unseal(id);
    await _sync({'k': 'unseal', 'id': id});
  });

  Future<void> _unseal(String id) async {
    await db.run("UPDATE msgs SET body=json_set(body,'\$.opened',1) WHERE id=? AND kind='text' AND json_extract(body,'\$.opens')<=?", [id, now]);
    await _startTimers([id]);
  }

  /// Brings a message up again at [when], or no longer when that is null. With
  /// [ring] it calls, as a person would.
  Future<void> remind(String id, DateTime? when, {bool ring = false}) => _act(() => _remind(id, when?.millisecondsSinceEpoch, ring: ring));

  Future<void> _remind(String id, int? when, {bool ring = false}) => when == null
      ? db.run("UPDATE msgs SET body=json_remove(body,'\$.remind','\$.reminded','\$.ring') WHERE id=?", [id])
      : db.run("UPDATE msgs SET body=json_set(json_remove(body,'\$.reminded','\$.ring'),'\$.remind',?${ring ? ",'\$.ring',?1" : ''}) WHERE id=?2 AND kind IN $_said", [when, id]);

  /// How long a reminder calls before it gives up.
  static const ringFor = Duration(seconds: 60);

  /// Whether [m] calls right now.
  bool ringsNow(Msg m) => m.reminded && m.ring > 0 && m.ring <= now && now - m.ring < ringFor.inMilliseconds;

  /// The reminders that call right now.
  Future<List<Msg>> ringing() async => [
    for (final r in await db.all("SELECT * FROM msgs WHERE json_extract(body,'\$.ring')>? ORDER BY json_extract(body,'\$.ring'), ts", [now - ringFor.inMilliseconds]))
      if (Msg(r) case final m when ringsNow(m)) m,
  ];

  /// What called, or will call, at [at].
  Future<List<Msg>> ringsAt(int at) async => [for (final r in await db.all("SELECT * FROM msgs WHERE json_extract(body,'\$.ring')=?", [at])) Msg(r)];

  /// Dealt with: nothing is left of the reminder. With [later], it calls again
  /// after a while.
  Future<void> answerRing(String id, {Duration? later}) => _act(() async {
    final r = await db.one('SELECT chat FROM msgs WHERE id=?', [id]);
    if (r == null) return;
    await _remind(id, later == null ? null : now + later.inMilliseconds, ring: true);
    // It was marked only for this.
    if (await db.one("SELECT 1 AS x FROM msgs WHERE chat=? AND json_extract(body,'\$.reminded')=1 LIMIT 1", [r['chat']]) == null) await db.run('UPDATE chats SET later=0 WHERE id=? AND later=1', [r['chat']]);
  });

  /// Nobody answered. From here on it is a reminder like any other.
  Future<void> missRing(String id) => _act(() => db.run("UPDATE msgs SET body=json_remove(body,'\$.ring') WHERE id=?", [id]));

  Future<List<Msg>> _due() async {
    const at = "json_extract(body,'\$.remind')";
    final all = await db.all('SELECT id,chat FROM msgs WHERE $at IS NOT NULL AND $at<=?', [now]);
    for (final r in all) {
      await db.run("UPDATE msgs SET body=json_set(json_remove(body,'\$.remind'),'\$.reminded',1) WHERE id=?", [r['id']]);
      await db.run('UPDATE chats SET later=1 WHERE id=?', [r['chat']]);
    }
    return [for (final r in all) (await message(r['id'] as String))!];
  }

  /// The next things to tell about by the clock: when, and whether it is a time
  /// capsule or something that calls. Nothing about what they say.
  Future<List<({int at, bool capsule, bool ring})>> upcoming({int limit = 20}) async {
    const opens = "json_extract(m.body,'\$.opens')", at = "json_extract(body,'\$.remind')";
    final all = [
      for (final r in await db.all(
        """SELECT $opens AS at FROM msgs m LEFT JOIN peers p ON p.uid=m.chat LEFT JOIN chats c ON c.id=m.chat WHERE m.kind='text' AND $opens IS NOT NULL AND $opens>?
           AND json_extract(m.body,'\$.told') IS NULL AND (m.sender<>? OR m.chat=?2) AND coalesce(p.state,'')<>'blocked' AND coalesce(c.muted,0)=0 ORDER BY 1 LIMIT ?""",
        [now, uid, limit],
      )) (at: (r['at'] as num).toInt(), capsule: true, ring: false),
      for (final r in await db.all("SELECT $at AS at, json_extract(body,'\$.ring') AS ring FROM msgs WHERE $at IS NOT NULL AND $at>? ORDER BY 1 LIMIT ?", [now, limit])) (at: (r['at'] as num).toInt(), capsule: false, ring: r['ring'] != null),
    ]..sort((a, b) => a.at - b.at);
    return all.take(limit).toList();
  }

  /// Time capsules whose moment has come, each of them once.
  Future<List<Msg>> _ripe() async {
    final all = await db.all(
      """SELECT m.* FROM msgs m LEFT JOIN peers p ON p.uid=m.chat WHERE m.kind='text' AND json_extract(m.body,'\$.opens') IS NOT NULL AND json_extract(m.body,'\$.opens')<=?
         AND json_extract(m.body,'\$.told') IS NULL AND json_extract(m.body,'\$.opened') IS NULL AND (m.sender<>? OR m.chat=?2) AND coalesce(p.state,'')<>'blocked'""",
      [now, uid],
    );
    for (final r in all) {
      await db.run("UPDATE msgs SET body=json_set(body,'\$.told',1) WHERE id=?", [r['id']]);
      await db.run('UPDATE chats SET later=1 WHERE id=?', [r['chat']]);
    }
    return [for (final r in all) Msg(r)];
  }

  Future<void> edit(String id, String text) => _act(() async {
    final r = await db.one("SELECT chat FROM msgs WHERE id=? AND sender=? AND kind IN ('text','file')", [id, uid]);
    if (r == null) return;
    await db.run("UPDATE msgs SET body=json_set(body,'\$.text',?), edited=1 WHERE id=?", [_cap(text.trim()), id]);
    final m = {'id': id, 'text': _cap(text.trim())};
    await _broadcast(r['chat'] as String, {'t': 'edit', ...m}, sync: {'k': 'edit', ...m});
  });

  Future<void> deleteForEveryone(String id) => _act(() async {
    final r = await db.one('SELECT chat FROM msgs WHERE id=? AND sender=?', [id, uid]);
    if (r == null) return;
    // Anything not sent yet simply never leaves.
    await db.run('DELETE FROM jobs WHERE msg=?', [id]);
    await _tombstone(id, uid);
    await _broadcast(r['chat'] as String, {'t': 'del', 'id': id}, sync: {'k': 'del', 'id': id});
  });

  Future<void> deleteForMe(String id) => _act(() async {
    await _erase([id]);
    await _sync({'k': 'hide', 'id': id});
  });

  /// Marks messages to find again. Only our own devices know.
  Future<void> setStarred(List<String> ids, bool on) => _act(() async {
    await _star(ids, on);
    await _sync({'k': 'star', 'ids': ids, 'on': on ? 1 : 0});
  });

  Future<void> _star(List<String> ids, bool on) => _each("UPDATE msgs SET star=${on ? 1 : 0} WHERE kind IN $_said AND id IN", ids);

  Future<List<Msg>> starred({String? chat}) async => [
    for (final r in await db.all('SELECT * FROM msgs WHERE star=1 ${chat == null ? '' : 'AND chat=? '}ORDER BY ts DESC LIMIT 500', [?chat])) Msg(r), //
  ];

  Future<void> react(String id, String emoji) => _act(() async {
    final r = await db.one('SELECT chat FROM msgs WHERE id=?', [id]);
    if (r == null) return;
    final cur = (await db.one('SELECT emoji FROM reacts WHERE msg=? AND uid=?', [id, uid]))?['emoji'];
    final e = cur == emoji ? '' : emoji;
    await _react(id, uid, e);
    final m = {'id': id, 'e': e};
    await _broadcast(r['chat'] as String, {'t': 'react', ...m}, sync: {'k': 'react', ...m});
  });

  static String _timerText(int s) => s == 0
      ? 'turned off disappearing messages'
      : 'set messages to disappear after ${s >= 86400 ? '${s ~/ 86400} d' : (s >= 3600 ? '${s ~/ 3600} h' : (s >= 60 ? '${s ~/ 60} min' : '$s s'))}';

  Future<void> setTimer(String chat, int seconds) => _act(() async {
    await db.run('UPDATE chats SET timer=? WHERE id=?', [seconds, chat]);
    await _info(chat, 'You ${_timerText(seconds)}');
    await _broadcast(chat, {'t': 'timer', 's': seconds}, sync: {'k': 'timer', 'chat': chat, 's': seconds});
  });

  Future<bool> get readReceipts async => await db.get('no_read') == null;
  Future<void> setReadReceipts(bool on) => db.set('no_read', on ? null : '1');

  /// Only those sent up to [until], when what came after was not seen yet.
  Future<void> markRead(String chat, {int? until}) async {
    final n = await db.one('SELECT count(*) AS n FROM msgs WHERE chat=? AND status=0 AND sender<>? AND sender<>?', [chat, uid, '']);
    if (n!['n'] == 0 && (await db.one('SELECT later FROM chats WHERE id=?', [chat]))?['later'] != 1) return;
    await _act(() async {
      final read = await _markRead(chat, until ?? now + 1000);
      final p = await peer(chat);
      if (await readReceipts && (p == null || p.isContact)) {
        for (final e in read.entries) {
          for (var i = 0; i < e.value.length; i += 500) {
            await _job(e.key, {'t': 'rcpt', 's': 3, 'ids': e.value.sublist(i, min(i + 500, e.value.length))});
          }
        }
      }
      await _sync({'k': 'read', 'chat': chat, 'ts': until ?? now + 1000});
    });
  }

  Future<Map<String, List<String>>> _markRead(String chat, int until) async {
    await db.run('UPDATE chats SET later=0 WHERE id=? AND later=1', [chat]);
    final rows = await db.all('SELECT id,sender FROM msgs WHERE chat=? AND status=0 AND sender<>? AND sender<>? AND ts<=?', [chat, uid, '', until]);
    final by = <String, List<String>>{};
    for (final r in rows) {
      (by[r['sender'] as String] ??= []).add(r['id'] as String);
    }
    final ids = [for (final r in rows) r['id'] as String];
    await _each('UPDATE msgs SET status=3 WHERE id IN', ids);
    await _startTimers(ids);
    return by;
  }

  /// Disappearing messages count down from sending, or from reading.
  Future<void> _startTimers(List<String> ids) async {
    await _each('UPDATE msgs SET expires=?+ttl*1000 WHERE ttl>0 AND expires IS NULL AND NOT (json_extract(body,\'\$.opens\') IS NOT NULL AND json_extract(body,\'\$.opened\') IS NULL) AND id IN', ids, [now]);
  }

  Future<void> _erase(List<String> ids) async {
    for (final q in const ['DELETE FROM msgs WHERE id IN', 'DELETE FROM reacts WHERE msg IN', 'DELETE FROM receipts WHERE msg IN', 'DELETE FROM votes WHERE msg IN', 'DELETE FROM answers WHERE msg IN', 'DELETE FROM items WHERE msg IN']) {
      await _each(q, ids);
    }
    for (final id in ids) {
      await files.delete(id);
    }
  }

  int _pruned = 0;
  Future<void> sweep() => _lock.run(() async {
    if (phase != Phase.ready) return;
    // A queued message is kept until it has gone out.
    final rows = await db.all('SELECT id FROM msgs WHERE expires<=? AND NOT (status=0 AND sender=? AND id IN (SELECT msg FROM jobs WHERE msg IS NOT NULL))', [now, uid]);
    if (rows.isNotEmpty) {
      final ids = [for (final r in rows) r['id'] as String];
      await _each('DELETE FROM jobs WHERE msg IN', ids);
      await _each('DELETE FROM air WHERE msg IN', ids);
      await _erase(ids);
      _wrote();
    }
    final ripe = [...await _ripe(), ...await _due()];
    if (ripe.isNotEmpty) {
      ripe.forEach(_incoming.add);
      _wrote();
    }
    if (now - _pruned > 3600000) {
      _pruned = now;
      await db.run('DELETE FROM seen WHERE ts<?', [now - 30 * _day]);
    }
  });

  // ------------------------------------------------------------------- groups

  Future<GroupState?> group(String id) async {
    if (!id.startsWith('g:')) return null;
    final r = await db.one('SELECT state FROM chats WHERE id=?', [id]);
    return r == null ? null : GroupState.of(jsonDecode(r['state'] as String) as Map);
  }

  Future<void> _storeGroup(GroupState g) async {
    await db.run("INSERT INTO chats(id,kind,state,last) VALUES(?,'group',?,?) ON CONFLICT(id) DO UPDATE SET state=excluded.state", [
      g.id, jsonEncode(g.toJson()), now, //
    ]);
    for (final m in g.members) {
      if (m.uid == uid) continue;
      final p = await peer(m.uid);
      await _setPeer(m.uid, name: p == null || p.name.isEmpty ? _clean(m.name) : null);
    }
  }

  Future<String> createGroup(String title, List<String> uids) async {
    if (uids.length + 1 > maxGroup) throw const FormatException('Groups can have up to $maxGroup people.');
    final id = 'g:${newId()}';
    await _act(() async {
      final g = GroupState(id, _clean(title), [
        Member(uid, name, admin: true),
        for (final u in uids) Member(u, (await peer(u))?.name ?? ''),
      ], 1);
      await _storeGroup(g);
      await _info(id, 'You created the group');
      await _announce(g, g.members);
    });
    return id;
  }

  Future<void> _announce(GroupState g, List<Member> to) async {
    for (final m in to) {
      if (m.uid != uid) await _job(m.uid, {'t': 'group', 'g': g.toJson()}, wake: 'msg');
    }
    if ((await _devicesOf(uid)).length > 1) await _job(uid, {'t': 'group', 'g': g.toJson()});
  }

  /// Admin change to name or members. People removed are told, and from then on
  /// messages are simply not encrypted to them: there is no shared group key.
  Future<void> updateGroup(String id, {String? title, List<String> add = const [], List<String> remove = const [], String? promote}) => _act(() async {
    final g = (await group(id))!;
    if (!g.isAdmin(uid)) throw const FormatException('Only admins can change the group.');
    final members = [
      for (final m in g.members)
        if (!remove.contains(m.uid)) Member(m.uid, m.name, admin: m.admin || m.uid == promote),
      for (final u in add)
        if (!g.has(u)) Member(u, (await peer(u))?.name ?? ''),
    ];
    if (members.length > maxGroup) throw const FormatException('Groups can have up to $maxGroup people.');
    final n = GroupState(id, title == null ? g.name : _clean(title), members, g.ver + 1);
    await _describe(uid, g, n);
    await _storeGroup(n);
    await _announce(n, [...n.members, for (final m in g.members) if (!n.has(m.uid)) m]);
    for (final u in add) {
      if (!g.has(u)) await _givePhoto(u, id, asked: false);
    }
  });

  Future<String> _called(Member m) async {
    if (m.uid == uid) return 'you';
    final p = await peer(m.uid);
    return p == null || (p.nick.isEmpty && p.name.isEmpty) ? m.name : p.label;
  }

  Future<void> _describe(String by, GroupState a, GroupState b) async {
    final who = await _nameOf(by);
    if (a.name != b.name) await _info(a.id, '$who renamed the group to ${b.name}');
    for (final m in b.members) {
      if (!a.has(m.uid)) await _info(a.id, '$who added ${await _called(m)}');
    }
    for (final m in a.members) {
      if (!b.has(m.uid)) await _info(a.id, '$who removed ${await _called(m)}');
    }
  }

  Future<void> _applyGroup(String from, GroupState g, bool self) async {
    if (!g.id.startsWith('g:') || g.members.length > maxGroup) return;
    final cur = await group(g.id);
    if (cur == null) {
      // Only people we know may put us in a group.
      if (!g.has(uid) || !(self || g.isAdmin(from) && (await peer(from))?.state == 'contact')) return;
      await _storeGroup(g);
      if (!self) await _info(g.id, '${await _nameOf(from)} added you');
      return;
    }
    if (!self && !cur.isAdmin(from)) return;
    // A sudden leap would leave no room for anyone else's changes.
    if (g.ver < cur.ver || g.ver > cur.ver + 1000000) return;
    // Two admins acting at once: every device settles on the same one.
    if (g.ver == cur.ver && jsonEncode(g.toJson()).compareTo(jsonEncode(cur.toJson())) <= 0) return;
    await _describe(from, cur, g);
    await _storeGroup(g);
  }

  GroupState _without(GroupState g, String who) {
    final rest = [for (final m in g.members) if (m.uid != who) m];
    if (rest.isNotEmpty && !rest.any((m) => m.admin)) {
      // The last admin left. Everyone picks the same successor.
      final next = rest.map((m) => m.uid).reduce((a, b) => a.compareTo(b) < 0 ? a : b);
      return GroupState(g.id, g.name, [for (final m in rest) Member(m.uid, m.name, admin: m.uid == next)], g.ver);
    }
    return GroupState(g.id, g.name, rest, g.ver);
  }

  Future<void> _applyLeave(String from, String id) async {
    final g = await group(id);
    if (g == null || !g.has(from)) return;
    await _info(id, '${await _nameOf(from)} left');
    await _storeGroup(_without(g, from));
  }

  Future<void> leaveGroup(String id) => _act(() async {
    await _broadcast(id, {'t': 'leave'});
    final g = _without((await group(id))!, uid);
    await _storeGroup(g);
    if ((await _devicesOf(uid)).length > 1) {
      await _job(uid, {'t': 'group', 'g': {...g.toJson(), 'ver': g.ver + 1}});
    }
  });

  Future<void> deleteChat(String id) => _act(() async {
    final rows = await db.all('SELECT id FROM msgs WHERE chat=?', [id]);
    await _erase([for (final r in rows) r['id'] as String]);
    setDraft(id, '');
    if ((await group(id))?.has(uid) ?? false) return;
    await db.run('DELETE FROM chats WHERE id=?', [id]);
    await db.set('look:$id', null);
    await db.set('bg:$id', null);
    if (!isGroupId(id)) return;
    await db.run('DELETE FROM photos WHERE id=?', [id]);
    _photos.remove(id);
  });

  /// New messages bring a chat back from the archive, unless it is muted.
  String get _wakeUp => ', archived=CASE WHEN muted=1 OR muted>$now THEN archived ELSE 0 END';

  Future<void> _setFlags(String chat, {required int muted, required bool pinned, required bool archived, required bool later}) =>
      db.run('UPDATE chats SET muted=?,pinned=?,archived=?,later=? WHERE id=?', [muted, pinned ? 1 : 0, archived ? 1 : 0, later ? 1 : 0, chat]);
  static const _farOff = 1125899906842624; // Written out, as a browser cannot shift this far.

  Future<void> _flag(String chat, String column, int v) => _act(() async {
    await db.run('UPDATE chats SET $column=? WHERE id=?', [v, chat]);
    final r = await db.one('SELECT muted,pinned,archived,later FROM chats WHERE id=?', [chat]);
    if (r != null) await _sync({'k': 'flags', 'chat': chat, 'm': r['muted'], 'p': r['pinned'], 'a': r['archived'], 'u': r['later']});
  });

  /// For [time], or until turned back on.
  Future<void> setMuted(String chat, bool on, {Duration? time}) => _flag(chat, 'muted', !on ? 0 : (time == null ? 1 : now + time.inMilliseconds));
  Future<void> setPinned(String chat, bool on) => _flag(chat, 'pinned', on ? 1 : 0);
  Future<void> setArchived(String chat, bool on) => _flag(chat, 'archived', on ? 1 : 0);

  /// A note to ourselves to come back to it. The sender is not told anything.
  Future<void> markUnread(String chat) => _flag(chat, 'later', 1);

  // ------------------------------------------------------------------ queries

  Future<Msg?> message(String id) async {
    final r = await db.one('SELECT * FROM msgs WHERE id=?', [id]);
    return r == null ? null : Msg(r, reacts: {
      for (final e in await db.all('SELECT uid,emoji FROM reacts WHERE msg=?', [id])) e['uid'] as String: e['emoji'] as String, //
    }, votes: {
      if (_counted.contains(r['kind'])) for (final v in await db.all('SELECT uid,picks FROM votes WHERE msg=?', [id])) v['uid'] as String: _picks(v), //
    }, given: r['kind'] == 'ask' ? _given(await db.all('SELECT uid,text FROM answers WHERE msg=? ORDER BY uid', [id])) : const {}, changes: _listed.contains(r['kind']) ? await db.all('SELECT * FROM items WHERE msg=?', [id]) : const []);
  }

  static String _marks(int n) => List.filled(n, '?').join(',');

  /// What to call everyone who appears in [msgs].
  Future<Map<String, String>> namesIn(Chat c, List<Msg> msgs) async {
    final u = {if (c.peer != null) c.id, for (final m in msgs) if (m.sender.isNotEmpty) m.sender, ...?c.group?.members.map((m) => m.uid)}.toList();
    return {for (final r in await db.all('SELECT * FROM peers WHERE uid IN (${_marks(u.length)})', u)) r['uid'] as String: Peer(r).label};
  }

  /// The messages that [msgs] answer, by id. Only from the same chat.
  Future<Map<String, Msg>> quotes(List<Msg> msgs) async {
    final ids = {for (final m in msgs) ?m.reply}.toList();
    if (ids.isEmpty) return const {};
    return {for (final r in await db.all('SELECT * FROM msgs WHERE chat=? AND id IN (${_marks(ids.length)})', [msgs.first.chat, ...ids])) r['id'] as String: Msg(r)};
  }

  /// Where the unread part of a chat begins. Told which index to use, or
  /// it walks the whole chat in order.
  Future<String?> firstUnread(String chat) async =>
      (await db.one("SELECT id FROM msgs INDEXED BY msgs_unread WHERE chat=? AND status=0 AND sender<>? AND sender<>'' ORDER BY ts, rowid LIMIT 1", [chat, uid]))?['id'] as String?;

  /// The first message on or after [ts], or the newest one before it.
  Future<Msg?> firstFrom(String chat, int ts) async {
    const from = "SELECT * FROM msgs WHERE chat=? AND kind NOT IN ('info','call') AND ts";
    final r = await db.one('$from>=? ORDER BY ts, rowid LIMIT 1', [chat, ts]) ?? await db.one('$from<? ORDER BY ts DESC, rowid DESC LIMIT 1', [chat, ts]);
    return r == null ? null : Msg(r);
  }

  /// What was said right after this, by anyone.
  Future<Msg?> after(Msg m) async {
    final r = await db.one('SELECT * FROM msgs WHERE chat=? AND ts>? ORDER BY ts, rowid LIMIT 1', [m.chat, m.ts]);
    return r == null ? null : Msg(r);
  }

  /// How many messages in the same chat came after this one.
  Future<int> newerThan(Msg m) async => (await db.one('SELECT count(*) AS n FROM msgs WHERE chat=? AND ts>?', [m.chat, m.ts]))!['n'] as int;

  /// Messages containing [words], newest first. Searches this device only.
  /// In one [chat], or in all but those in [without].
  Future<List<Msg>> search(String words, {int limit = 20, String? chat, Set<String> without = const {}}) async {
    final like = words.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
    // Looks at the message as it is stored first, which is much quicker than
    // taking each one apart. Only where that says the same.
    final odd = words.contains(RegExp(r'[\x00-\x1f"\\\x7f]'));
    return [
      for (final r in await db.all(
        "SELECT m.* FROM msgs m LEFT JOIN peers p ON p.uid=m.chat WHERE m.kind IN $_said AND coalesce(p.state,'')<>'blocked' ${chat != null ? 'AND m.chat=?2 ' : without.isEmpty ? '' : 'AND m.chat NOT IN (${[for (var i = 0; i < without.length; i++) '?${i + 2}'].join(',')}) '}"
        "${odd ? '' : "AND (m.kind IN ('list','costs') OR m.body LIKE ?1 ESCAPE '\\') "}"
        "AND (json_extract(m.body,'\$.text') LIKE ?1 ESCAPE '\\' OR m.kind='plan' AND json_extract(m.body,'\$.place') LIKE ?1 ESCAPE '\\' "
        "OR m.kind='card' AND json_extract(m.body,'\$.name') LIKE ?1 ESCAPE '\\' OR m.kind IN ('list','costs') AND (json_extract(m.body,'\$.items') LIKE ?1 ESCAPE '\\' OR EXISTS(SELECT 1 FROM items i WHERE i.msg=m.id AND i.state<2 AND i.text LIKE ?1 ESCAPE '\\'))) AND (json_extract(m.body,'\$.opens') IS NULL OR json_extract(m.body,'\$.opened')=1) ORDER BY m.ts DESC LIMIT $limit",
        ['%$like%', if (chat != null) chat else ...without],
      ))
        Msg(r),
    ];
  }

  /// Messages with things on them that anyone can change.
  static const _listed = {'list', 'costs'};

  /// Messages with something of each person beside them.
  static const _counted = {'poll', 'plan', 'game', 'word'};

  static List<int> _picks(Json v) => [for (final i in (v['picks'] as String).split(',')) int.parse(i)];

  /// The newest messages after the first [skip], newest first. [had] are those
  /// already read, which saves work.
  Future<List<Msg>> messages(String chat, {int limit = 60, int skip = 0, List<Msg> had = const []}) async {
    final rows = await db.all('SELECT * FROM msgs WHERE chat=? ORDER BY ts DESC, rowid DESC LIMIT ? OFFSET ?', [chat, limit, skip]);
    final old = {for (final m in had) m.id: m};
    // By id, or a long history would be read in full for each redraw.
    final rs = <String, Map<String, String>>{};
    for (final r in await _in('SELECT * FROM reacts WHERE msg IN', [for (final r in rows) r['id'] as String])) {
      (rs[r['msg'] as String] ??= {})[r['uid'] as String] = r['emoji'] as String;
    }
    final vs = <String, Map<String, List<int>>>{};
    for (final v in await _in('SELECT * FROM votes WHERE msg IN', [for (final r in rows) if (_counted.contains(r['kind'])) r['id'] as String])) {
      (vs[v['msg'] as String] ??= {})[v['uid'] as String] = _picks(v);
    }
    final said = <String, List<Json>>{};
    for (final a in await _in('SELECT * FROM answers WHERE msg IN', [for (final r in rows) if (r['kind'] == 'ask') r['id'] as String])) {
      (said[a['msg'] as String] ??= []).add(a);
    }
    final items = <String, List<Json>>{};
    for (final c in await _in('SELECT * FROM items WHERE msg IN', [for (final r in rows) if (_listed.contains(r['kind'])) r['id'] as String])) {
      (items[c['msg'] as String] ??= []).add(c);
    }
    return [for (final r in rows) Msg(r, was: old[r['id']], reacts: rs[r['id']] ?? const {}, votes: vs[r['id']] ?? const {}, given: _given(said[r['id']] ?? const []), changes: items[r['id']] ?? const [])];
  }

  /// Photos and files in a chat, newest first.
  Future<List<Msg>> media(String chat, {int limit = 300}) async => [
    for (final r in await db.all("SELECT * FROM msgs WHERE chat=? AND kind='file' AND json_extract(body,'\$.once') IS NULL ORDER BY ts DESC LIMIT ?", [chat, limit])) Msg(r),
  ];

  /// Every call, newest first.
  Future<List<Msg>> callLog({int limit = 300, String? chat}) async => [
    for (final r in await db.all("SELECT * FROM msgs WHERE kind='call'${chat == null ? '' : ' AND chat=?1'} ORDER BY ts DESC LIMIT $limit", [?chat])) Msg(r),
  ];

  /// Missed calls since the list of calls was last looked at.
  Future<int> missedCalls() async => (await db.one(
    "SELECT count(*) AS n FROM msgs WHERE kind='call' AND ts>? AND sender<>? AND json_extract(body,'\$.missed')=1", //
    [int.tryParse(await db.get('calls_seen') ?? '') ?? 0, uid],
  ))!['n'] as int;

  Future<void> sawCalls() async {
    if (await missedCalls() == 0) return;
    await db.set('calls_seen', '$now');
    _wrote();
  }

  /// Takes calls out of the list, and out of the chats they are noted in.
  Future<void> forgetCalls([String? chat]) => _act(() => db.run("DELETE FROM msgs WHERE kind='call'${chat == null ? '' : ' AND chat=?1'}", [?chat]));

  /// Groups that both we and [u] are in.
  Future<List<Chat>> groupsWith(String u) async => [for (final c in await chats()) if (c.group != null && c.group!.has(u) && c.group!.has(uid)) c];

  /// How much photos and files take up here, by chat, largest first.
  Future<List<({String chat, int files, int bytes})>> storage() async {
    final sizes = await files.sizes(), by = <String, (int, int)>{};
    for (final r in await _in('SELECT id,chat FROM msgs WHERE id IN', sizes.keys.toList())) {
      final (n, b) = by[r['chat']] ?? (0, 0);
      by[r['chat'] as String] = (n + 1, b + sizes[r['id']]!);
    }
    return [for (final e in by.entries) (chat: e.key, files: e.value.$1, bytes: e.value.$2)]..sort((a, b) => b.bytes - a.bytes);
  }

  /// Removes the photos and files of a chat from this device. The messages
  /// stay, and so does anything starred or still on its way out.
  Future<void> freeUp(String chat) async {
    final sizes = await files.sizes();
    for (final r in await db.all("SELECT id FROM msgs WHERE chat=? AND kind='file' AND star=0 AND json_extract(body,'\$.up') IS NULL", [chat])) {
      if (sizes.containsKey(r['id'])) await files.delete(r['id'] as String);
    }
    _changed();
  }

  /// A chat as plain text, to read or keep elsewhere. Messages set to disappear
  /// are left out.
  Future<String> transcript(Chat c) async {
    final rows = await db.all("SELECT * FROM msgs WHERE chat=? AND ttl=0 AND kind<>'deleted' ORDER BY ts, rowid", [c.id]), things = <String, List<Json>>{};
    for (final i in await _in('SELECT * FROM items WHERE msg IN', [for (final r in rows) if (_listed.contains(r['kind'])) r['id'] as String])) {
      (things[i['msg'] as String] ??= []).add(i);
    }
    final all = [for (final r in rows) Msg(r, changes: things[r['id']] ?? const [])];
    final names = await namesIn(c, const []), out = StringBuffer('${c.title}\n\n');
    String two(int n) => '$n'.padLeft(2, '0');
    String stamp(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
    }

    for (final m in all) {
      if (m.sender.isNotEmpty && m.sender != uid && !names.containsKey(m.sender)) names[m.sender] = (await peer(m.sender))?.label ?? 'Someone';
      final who = m.kind == 'info' || m.sender.isEmpty ? '' : '${m.sender == uid ? name : names[m.sender]}: ';
      out.writeln('${stamp(m.ts)}  $who${m.kind == 'text' && !m.sealed ? m.text : [m.summary, if (m.luck != null) m.outcome, if (m.planned > 0) stamp(m.planned), if (m.place.isNotEmpty) m.place].join(', ')}');
      for (final k in m.costs) {
        out.writeln('    ${k.label}, ${money(k.cents, m.unit)}, paid by ${m.sharing[k.payer].name}${k.back ? ' to ${m.sharing[k.sharers[0]].name}' : ''}');
      }
      for (final i in m.entries) {
        out.writeln('    [${i.done ? 'x' : ' '}] ${i.text}');
      }
    }
    return '$out';
  }

  /// What a chat adds up to. Counted here, and told to nobody.
  Future<Numbers> numbers(String chat) async {
    final by = <String, int>{}, hours = List.filled(24, 0), days = <int>{}, wins = <String, int>{};
    var total = 0, photos = 0, voice = 0, first = 0;
    for (final r in await db.all("SELECT ts,sender,kind,json_extract(body,'\$.voice') AS v,json_extract(body,'\$.mime') AS t FROM msgs WHERE chat=? AND sender<>'' AND kind IN $_said ORDER BY ts", [chat])) {
      final ts = r['ts'] as int, d = DateTime.fromMillisecondsSinceEpoch(ts);
      if (total++ == 0) first = ts;
      by[r['sender'] as String] = (by[r['sender']] ?? 0) + 1;
      hours[d.hour]++;
      // As dates alone, so clocks going forward or back lose no day.
      days.add(DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ _day);
      if (r['v'] == 1) voice++;
      if ('${r['t']}'.startsWith('image/')) photos++;
    }
    var run = 0, best = 0, before = -2;
    for (final d in days) {
      run = d == before + 1 ? run + 1 : 1;
      before = d;
      best = max(best, run);
    }
    for (final r in await db.all("SELECT id FROM msgs WHERE chat=? AND kind='game'", [chat])) {
      if ((await message(r['id'] as String))?.winner case final w?) wins[w] = (wins[w] ?? 0) + 1;
    }
    final face = await db.one('SELECT r.emoji,count(*) AS n FROM reacts r JOIN msgs m ON m.id=r.msg WHERE m.chat=? GROUP BY r.emoji ORDER BY n DESC, r.emoji LIMIT 1', [chat]);
    return (total: total, by: by, hours: hours, days: days.length, streak: best, photos: photos, voice: voice, first: first, wins: wins, reaction: face?['emoji'] as String?, reactions: face?['n'] as int? ?? 0);
  }

  /// How far a message of ours got with each person: 0 sent, 2 delivered, 3 read.
  Future<Map<String, int>> progress(String id) async => {
    for (final r in await db.all('SELECT uid,state FROM receipts WHERE msg=?', [id])) r['uid'] as String: r['state'] as int,
  };

  static const _chatSql = '''
    SELECT c.*, p.name AS pname, p.nick AS pnick, p.state AS pstate, p.verified AS pver, p.about AS pabout, p.about_until AS puntil,
      (SELECT count(*) FROM msgs WHERE chat=c.id AND status=0 AND sender<>?1 AND sender<>'') AS unread,
      c.kind='group' AND EXISTS(SELECT 1 FROM msgs WHERE chat=c.id AND status=0 AND sender<>?1 AND kind IN ('text','file') AND instr(body,'"u":"'||?1||'"')>0) AS named,
      (SELECT id FROM msgs WHERE chat=c.id ORDER BY ts DESC, rowid DESC LIMIT 1) AS lastid
    FROM chats c LEFT JOIN peers p ON p.uid=c.id''';

  Chat _chat(Json r, Map<String, Msg> msgs, Map<String, String> names) {
    final last = msgs[r['lastid']];
    final g = r['kind'] == 'group' ? GroupState.of(jsonDecode(r['state'] as String) as Map) : null;
    final p = g == null ? Peer({'uid': r['id'], 'name': r['pname'] ?? '', 'nick': r['pnick'], 'state': r['pstate'] ?? 'known', 'verified': r['pver'] ?? 0, 'about': r['pabout'], 'about_until': r['puntil']}) : null;
    return Chat(
      r['id'] as String, g == null ? p!.label : Peer.notOurs(g.name), group: g, peer: p, timer: r['timer'] as int, //
      last: r['last'] as int, unread: r['unread'] as int, muted: r['muted'] == 1 || (r['muted'] as int) > now, mutedUntil: (r['muted'] as int) > now ? r['muted'] as int : 0, later: r['later'] == 1, pinned: r['pinned'] == 1, archived: r['archived'] == 1, preview: last, top: r['top'] as String?, named: r['named'] == 1,
      by: g == null || last == null || last.sender.isEmpty || last.sender == uid ? '' : names[last.sender] ?? '',
    );
  }

  /// Three queries however many chats there are.
  Future<List<Chat>> _chats(List<Json> rows) async {
    final ids = [for (final r in rows) ?r['lastid'] as String?];
    final msgs = {for (final r in await _in('SELECT * FROM msgs WHERE id IN', ids)) r['id'] as String: Msg(r)};
    final names = {for (final r in await _in('SELECT * FROM peers WHERE uid IN', {for (final m in msgs.values) m.sender}.toList())) r['uid'] as String: Peer(r).label};
    return [for (final r in rows) _chat(r, msgs, names)];
  }

  Future<void> _each(String sql, List<String> ids, [List<Object?> first = const []]) async {
    for (var i = 0; i < ids.length; i += 500) {
      final part = ids.sublist(i, min(i + 500, ids.length));
      await db.run('$sql (${_marks(part.length)})', [...first, ...part]);
    }
  }

  Future<List<Json>> _in(String sql, List<Object> ids) async => [
    for (var i = 0; i < ids.length; i += 500) ...await db.all('$sql (${_marks(min(500, ids.length - i))})', ids.sublist(i, min(i + 500, ids.length))),
  ];

  Future<List<Chat>> chats() async =>
      _chats(await db.all("$_chatSql WHERE c.kind='group' OR p.state<>'blocked' ORDER BY c.pinned DESC, c.last DESC", [uid]));

  Future<Chat?> chat(String id) async {
    final r = await db.one('$_chatSql WHERE c.id=?2', [uid, id]);
    return r == null ? null : (await _chats([r])).first;
  }

  String safetyCodeWith(String u) => safetyCode(uid, u);

  // -------------------------------------------------------------------- calls

  /// Call setup messages are worthless late, so they expire instead of queueing.
  /// Except with [keep], for what is still worth knowing tomorrow.
  Future<void> signal(String to, Json data, {String dev = '', bool ring = false, bool keep = false}) => _act(
    () => _job(to, {'t': 'call', 'ts': now, ...data}, dev: dev, wake: ring ? 'call' : (keep ? 'msg' : ''), expires: keep ? null : now + 45000),
  );

  /// Notes a call down. With its [id] it is noted only once, however many times
  /// and ways we hear of it. [tell] when nobody here chose not to answer.
  Future<void> logCall(String chat, {required bool outgoing, required bool missed, int seconds = 0, bool video = false, String? id, DateTime? at, bool tell = false}) => _act(() async {
    final row = id == null ? newId() : 'c:$id', ts = at?.millisecondsSinceEpoch ?? now;
    if (id != null && await db.one('SELECT 1 FROM msgs WHERE id=?', [row]) != null) return;
    await db.run('INSERT INTO msgs(id,chat,sender,ts,kind,body,status) VALUES(?,?,?,?,?,?,?)', [
      row, chat, outgoing ? uid : (chat.startsWith('g:') ? '' : chat), ts, 'call', //
      jsonEncode({'missed': missed ? 1 : 0, 'secs': seconds, 'video': video ? 1 : 0}), missed && !outgoing ? 0 : 3,
    ]);
    await db.run('UPDATE chats SET last=max(last,?) WHERE id=?', [ts, chat]);
    if (tell) _missed.add((chat: chat, video: video));
  });

  /// Someone called and got no answer: from a ring that came too late, or from
  /// the word they left because nothing of ours could be reached.
  Future<void> missedCall(CallSignal s, {bool tell = true}) async {
    final g = s.data['g'];
    if (s.uid == uid) return;
    if (g is String) {
      final k = await group(g);
      if (k == null || !k.has(s.uid) || !k.has(uid)) return;
    } else if ((await peer(s.uid))?.isContact != true) {
      return;
    }
    await logCall(g is String ? g : s.uid, outgoing: false, missed: true, video: s.data['v'] == 1, id: s.data['c'] as String, at: s.sentAt, tell: tell);
  }

  Future<List<Json>> iceServers() async =>
      [for (final i in (await relay!.request({'t': 'ice'}))['ice'] as List? ?? const []) i as Json];

  Future<void> setPush(String? subscription) async {
    await db.set('push', subscription);
    if (online) await relay!.request({'t': 'set_push', 'push': subscription ?? ''});
  }

  // --------------------------------------------------------- linking & backups

  String _linkSecret = '';

  /// On a new device: returns the text to show as a QR code.
  Future<String> startLinking(Uri srv) async {
    await _lock.run(() async {
      await db.wipe();
      await _newDevice(srv);
      _linkSecret = newId();
    });
    _setPhase(Phase.linking);
    _connect();
    final j = {..._deviceEntry, 'k': _linkSecret, 'v': '$srv'};
    return 'tacitly-link#${b64(utf8.encode(jsonEncode(j)))}';
  }

  Future<void> cancelLinking() async {
    if (phase != Phase.linking) return;
    await relay?.stop();
    await _lock.run(db.wipe);
    _setPhase(Phase.fresh);
  }

  /// On the main device: approve the device whose code was scanned.
  Future<void> linkDevice(String code, {String label = 'Browser'}) async {
    if (!isPrimary) throw const FormatException('Link new devices from your main phone.');
    final Json j;
    try {
      if (!code.startsWith('tacitly-link#')) throw const FormatException();
      j = jsonDecode(utf8.decode(unb64(code.split('#').last))) as Json;
    } catch (_) {
      throw const FormatException('That is not a Tacitly linking code.');
    }
    if (Uri.parse(j['v'] as String).authority != server.authority) {
      throw const FormatException('That device is set up for a different relay.');
    }
    final entry = {'id': j['id'], 'c': j['c'], 's': j['s']};
    if (!entry.values.every(isKey) || !isId(j['k'])) throw const FormatException('That is not a Tacitly linking code.');
    final snap = utf8.encode(jsonEncode(await _export(since: now - 30 * _day, limit: 1000)));
    final e = await FileCipher.lock(Uint8List.fromList(snap));
    final blob = await relay!.upload(e.data, ttl: const Duration(hours: 1));
    await _lock.run(() async {
      final mine = await _ownList();
      final devs = _devices(mine.list)..removeWhere((d) => d['id'] == j['id']);
      if (devs.length >= 6) throw const FormatException('Remove a linked device first.');
      final ver = parseList(mine.list)!.ver;
      await _signList(ver + 1, [...devs, entry]);
      final next = await _ownList();
      // Encrypted while the new device is still waiting, since publishing the
      // list is what turns it into a full member.
      try {
        final body = await _encrypt(uid, entry, {
          't': 'link', 'i': newId(), 'k': j['k'], 'list': next.list, 'sig': next.sig, 'blob': blob, 'key': e.key, //
        });
        await _putList(relay!);
        await relay!.request({'t': 'send', 'to': [{'d': j['id'], 'b': body}]});
      } catch (_) {
        // Half linked is worse than not linked: take it off again, now or later.
        await _signList(ver + 2, devs);
        await db.set('list_unsent', '1');
        if (online) await _putList(relay!).catchError((_) {});
        rethrow;
      }
      final names = await db.getJson('devnames');
      await db.set('devnames', jsonEncode({...names, j['id'] as String: {'n': label, 'at': now}}));
    });
    _changed();
  }

  Future<List<({String id, String name, bool current})>> devices() async {
    final names = await db.getJson('devnames');
    return [
      for (final d in _devices((await _ownList()).list))
        (
          id: d['id'] as String,
          name: (names[d['id']] as Map?)?['n'] as String? ?? (d['id'] == device ? 'This device' : 'Main phone'),
          current: d['id'] == device,
        ),
    ];
  }

  /// False when the relay could not be told yet; that happens on reconnecting.
  Future<bool> revokeDevice(String id) async {
    final told = await _lock.run(() async {
      final mine = await _ownList();
      final devs = _devices(mine.list)..removeWhere((d) => d['id'] == id);
      await _signList(parseList(mine.list)!.ver + 1, devs);
      await db.set('list_unsent', '1');
      await db.run('DELETE FROM sessions WHERE device=?', [id]);
      if (!online) return false;
      return _putList(relay!).then((_) => true, onError: (_) => false);
    });
    // Contacts notice the newer list version and stop encrypting to the device.
    await _act(() async {
      for (final p in await peers('contact')) {
        await _job(p.uid, {'t': 'profile', 'n': name});
      }
    });
    return told;
  }

  Future<void> _openLink(Json o) async {
    final u = o['u'] as String;
    final r = _account.createInboundSession(
      theirIdentityKey: vod.Curve25519PublicKey.fromBytes(unb64(o['c'] as String)),
      preKeyMessageBase64: o['b'] as String,
    );
    final inner = jsonDecode(r.plaintext) as Json;
    final m = inner['m'] as Json;
    if (inner['u'] != u || inner['to'] != device || m['t'] != 'link' || m['k'] != _linkSecret) return;
    final list = m['list'] as String;
    if (!verifySig(u, 'tacitly-list-v1|$list', m['sig'] as String)) return;
    final devs = _devices(list);
    if (parseList(list)?.uid != u || !devs.any((d) => d['id'] == device) || !devs.any((d) => d['id'] == o['d'] && d['c'] == o['c'])) return;

    final snap = await FileCipher.unlock(await relay!.download(m['blob'] as String, max: 200 << 20), m['key'] as Map);
    await db.transaction(() async {
      uid = u;
      await db.set('uid', uid);
      await _saveAccount();
      await _saveSession(o['d'] as String, r.session);
      await _storeList(uid, list, m['sig'] as String, parseList(list)!.ver, state: 'self');
      final s = jsonDecode(utf8.decode(snap)) as Json;
      await _import(s);
      name = s['name'] as String? ?? '';
      await db.set('name', name);
    });
    _linkSecret = '';
    _setPhase(Phase.ready);
    // Reconnect so the relay treats this device as part of the account. Deferred
    // because we are inside the lock and the current batch still needs its ack.
    Timer(const Duration(milliseconds: 300), _connect);
  }

  Future<Json> _export({int since = 0, int limit = 1 << 30}) async => {
    'v': 1,
    'name': name,
    'about': await db.get('about'),
    'peers': await db.all("SELECT uid,name,state,verified,list,ver,nick,about,about_until,about_at FROM peers WHERE state<>'self'"),
    'chats': await db.all('SELECT * FROM chats'),
    'msgs': await db.all("SELECT * FROM msgs WHERE ts>? AND json_extract(body,'\$.up') IS NULL AND json_extract(body,'\$.once') IS NULL ORDER BY ts DESC LIMIT ?", [since, limit]),
    'reacts': await db.all('SELECT r.* FROM reacts r JOIN msgs m ON m.id=r.msg WHERE m.ts>?', [since]),
    'votes': await db.all('SELECT v.* FROM votes v JOIN msgs m ON m.id=v.msg WHERE m.ts>?', [since]),
    'answers': await db.all('SELECT a.* FROM answers a JOIN msgs m ON m.id=a.msg WHERE m.ts>?', [since]),
    'items': await db.all('SELECT i.* FROM items i JOIN msgs m ON m.id=i.msg WHERE m.ts>?', [since]),
    'photos': [for (final r in await db.all('SELECT * FROM photos')) {'id': r['id'], 'p': b64(r['data'] as Uint8List), 'at': r['ts']}],
  };

  static const _columns = {
    'peers': ['uid', 'name', 'state', 'verified', 'list', 'ver', 'nick', 'about', 'about_until', 'about_at'],
    'chats': ['id', 'kind', 'state', 'timer', 'last', 'muted', 'pinned', 'archived', 'top', 'later'],
    'msgs': ['id', 'chat', 'sender', 'ts', 'kind', 'body', 'reply', 'status', 'ttl', 'expires', 'edited', 'star', 'via', 'passed'],
    'reacts': ['msg', 'uid', 'emoji'],
    'votes': ['msg', 'uid', 'picks'],
    'answers': ['msg', 'uid', 'hash', 'salt', 'text'],
    'items': ['msg', 'item', 'uid', 'rev', 'state', 'at', 'text'],
  };

  /// For backups made before these existed.
  static const _defaults = {'nick': '', 'pinned': 0, 'archived': 0, 'star': 0, 'via': 0, 'passed': 0, 'later': 0, 'about': '', 'about_until': 0, 'about_at': 0};

  Future<void> _import(Json s) async {
    if (s['about'] is String) await db.set('about', s['about'] as String);
    await _loadAbout();
    for (final Map r in s['photos'] as List? ?? const []) {
      await _storePhoto(r['id'] as String, {'p': r['p'], 'at': r['at']});
    }
    for (final e in _columns.entries) {
      final marks = List.filled(e.value.length, '?').join(',');
      for (final Map r in s[e.key] as List? ?? const []) {
        await db.run('INSERT OR REPLACE INTO ${e.key}(${e.value.join(',')}) VALUES($marks)', [for (final c in e.value) r[c] ?? _defaults[c]]);
      }
    }
  }

  /// Messages and contacts, encrypted with a key from the recovery phrase.
  Future<Uint8List> exportBackup() async => BackupCipher.encrypt(_entropy!, utf8.encode(jsonEncode(await _export())));
}
