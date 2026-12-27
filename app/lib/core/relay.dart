import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class RelayError implements Exception {
  RelayError(this.code);
  final String code;

  /// Problems that go away on their own, so the request should be retried.
  bool get transient => const {'offline', 'timeout', 'rate', 'internal', 'full', 'not_linked'}.contains(code);
  @override
  String toString() => 'relay: $code';
}

typedef Frame = Map<String, dynamic>;

/// Connection to the relay: authenticates as a device, matches replies to
/// requests, and reconnects by itself.
class Relay {
  Relay({required this.server, required this.device, required this.sign, http.Client? client})
    : _http = client ?? http.Client();

  final Uri server;
  final String device;
  final String Function(String) sign;
  final http.Client _http;

  /// Called with the account the relay has for this device, or '' if none.
  Future<void> Function(String uid, String vapid)? onReady;
  /// With the seconds each one waited at the relay, if it says.
  Future<void> Function(List<({int seq, String body, int? age})> msgs)? onMessages;
  void Function(Frame f)? onEvent;
  void Function(bool online)? onState;

  WebSocketChannel? _ws;
  StreamSubscription? _sub;
  Timer? _retry, _beat;
  final _waiting = <int, Completer<Frame>>{};
  int _next = 1, _fails = 0;
  bool _running = false, online = false;
  DateTime _heard = DateTime.now(), _began = DateTime.now();

  void start() {
    if (_running) return;
    _running = true;
    _connect();
  }

  Future<void> stop() async {
    _running = false;
    _retry?.cancel();
    await _drop();
  }

  /// Reconnect now, for example when the app returns to the foreground.
  /// With [now], also when something was heard only a moment ago.
  void poke({bool now = false}) {
    if (!_running) return;
    if (!online) {
      // An attempt under way is not cut short, or a slow network would never do.
      if (now && _ws != null && DateTime.now().difference(_began) < const Duration(seconds: 12)) return;
      _fails = 0;
      _retry?.cancel();
      _connect();
    } else if (now || DateTime.now().difference(_heard) > const Duration(seconds: 20)) {
      request({'t': 'ping'}, timeout: const Duration(seconds: 5)).catchError((_) {
        _lost(_ws);
        return <String, dynamic>{};
      });
    }
  }

  Uri get _wsUri => server.replace(scheme: server.scheme == 'http' ? 'ws' : 'wss', path: '/ws');

  Future<void> _connect() async {
    _began = DateTime.now();
    await _drop();
    if (!_running) return;
    final WebSocketChannel ws;
    try {
      ws = _ws = WebSocketChannel.connect(_wsUri);
      // Subscribed before awaiting so the first frame cannot be missed.
      _sub = ws.stream.listen((d) => _frame(ws, d), onDone: () => _lost(ws), onError: (_) => _lost(ws));
      await ws.ready.timeout(const Duration(seconds: 12));
    } catch (_) {
      _lost(_ws);
    }
  }

  Future<void> _drop() async {
    _beat?.cancel();
    final ws = _ws;
    _ws = null;
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(ws?.sink.close().catchError((_) {}));
    for (final c in _waiting.values.toList()) {
      c.completeError(RelayError('offline'));
    }
    _waiting.clear();
    if (online) {
      online = false;
      onState?.call(false);
    }
  }

  void _lost(WebSocketChannel? ws) {
    if (ws != null && !identical(ws, _ws)) return;
    _drop();
    if (!_running) return;
    _retry?.cancel();
    final base = min(60000, 500 * (1 << min(_fails++, 7)));
    _retry = Timer(Duration(milliseconds: base ~/ 2 + Random().nextInt(base)), _connect);
  }

  void _frame(WebSocketChannel ws, dynamic data) {
    if (!identical(ws, _ws)) return;
    _heard = DateTime.now();
    final f = jsonDecode(data as String) as Frame;
    switch (f['t']) {
      case 'challenge':
        _send({'t': 'auth', 'device': device, 'sig': sign('tacitly-auth-v1|${f['nonce']}')});
      case 'ready':
        online = true;
        _fails = 0;
        _beat = Timer.periodic(const Duration(seconds: 40), (_) => poke());
        onState?.call(true);
        onReady?.call(f['uid'] as String? ?? '', f['vapid'] as String? ?? '');
      case 'msgs':
        final m = [
          for (final x in f['msgs'] as List) (seq: x['seq'] as int, body: x['b'] as String, age: x['a'] as int?),
        ];
        onMessages?.call(m);
      default:
        final c = _waiting.remove(f['id']);
        if (c == null) {
          onEvent?.call(f);
        } else if (f['err'] != null) {
          c.completeError(RelayError(f['err'] as String));
        } else {
          c.complete(f);
        }
    }
  }

  void _send(Frame f) => _ws?.sink.add(jsonEncode(f));

  Future<Frame> request(Frame f, {Duration timeout = const Duration(seconds: 20)}) {
    if (!online) return Future.error(RelayError('offline'));
    final id = _next++;
    final c = _waiting[id] = Completer<Frame>();
    _send({...f, 'id': id});
    return c.future.timeout(timeout, onTimeout: () {
      _waiting.remove(id);
      throw RelayError('timeout');
    });
  }

  void ack(List<int> seqs) {
    if (seqs.isNotEmpty) _send({'t': 'ack', 'seqs': seqs});
  }

  Future<String> upload(Uint8List data, {Duration? ttl}) async {
    final t = await request({'t': 'upload'});
    final r = await _http.put(
      server.replace(path: '/blob'),
      headers: {'X-Token': t['token'] as String, if (ttl != null) 'X-Ttl': '${ttl.inSeconds}'},
      body: data,
      // Slower than this has stalled, and would hold up every later file.
    ).timeout(Duration(seconds: 120 + data.length ~/ 8000), onTimeout: () => throw RelayError('timeout'));
    if (r.statusCode == 413) throw RelayError('too_large');
    if (r.statusCode == 507) throw RelayError('full');
    if (r.statusCode != 200) throw RelayError('upload');
    return r.body;
  }

  /// Stops as soon as more than [max] bytes arrive, or none for a while.
  Future<Uint8List> download(String id, {required int max}) async {
    const patience = Duration(seconds: 45);
    final r = await _http.send(http.Request('GET', server.replace(path: '/blob/$id'))).timeout(patience, onTimeout: () => throw RelayError('timeout'));
    if (r.statusCode == 404) throw RelayError('gone');
    if (r.statusCode != 200) throw RelayError('download');
    final out = BytesBuilder(copy: false);
    await for (final c in r.stream.timeout(patience, onTimeout: (s) => s..addError(RelayError('timeout'))..close())) {
      out.add(c);
      if (out.length > max) throw RelayError('download');
    }
    return out.takeBytes();
  }
}
