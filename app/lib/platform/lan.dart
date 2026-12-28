import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/crypto.dart' show newId;
import '../core/direct.dart';

/// Files over a network both phones are in: a router, a hotspot, or one that
/// WifiLink.kt makes just for this.
class LanDirect extends Direct {
  LanDirect({this.reach, this.own});

  /// For tests, where every phone is on one computer.
  final String Function(String host)? reach;
  final List<String>? own;

  static const _ch = MethodChannel('tacitly/wifi');
  static const _time = Duration(minutes: 3);

  @override
  Future<List<String>> addresses() async => own ?? [
    for (final n in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final a in n.addresses) if (isLocal(a.address)) a.address,
  ];

  @override
  Future<({int port, String key})> offer(String id, Uint8List data) async {
    final key = newId(), s = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    final end = Timer(_time, s.close);
    var open = 0;
    s.listen((c) async {
      // Whoever is in the same network can knock, but only the one who was told
      // the key gets an answer, and nobody can keep more than a few lines busy.
      if (++open > 4) {
        open--;
        return c.destroy();
      }
      try {
        final said = BytesBuilder();
        final ok = Completer<bool>();
        final sub = c.listen((d) {
          if (ok.isCompleted) return;
          said.add(d);
          if (said.length >= key.length) ok.complete(said.length == key.length && latin1.decode(said.takeBytes()) == key);
        }, onError: (_) => ok.isCompleted ? null : ok.complete(false), onDone: () => ok.isCompleted ? null : ok.complete(false));
        if (await ok.future.timeout(const Duration(seconds: 5), onTimeout: () => false)) {
          c.add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List());
          await c.addStream(_pieces(data)).timeout(_time);
          await c.flush();
          end.cancel();
          unawaited(s.close());
        }
        await sub.cancel();
      } catch (_) {
        // They went away. The next try gets a new key.
      } finally {
        open--;
        c.destroy();
      }
    }, onError: (_) {});
    return (port: s.port, key: key);
  }

  static Stream<List<int>> _pieces(Uint8List d) async* {
    for (var i = 0; i < d.length; i += 1 << 16) {
      yield Uint8List.sublistView(d, i, i + (1 << 16) > d.length ? d.length : i + (1 << 16));
    }
  }

  @override
  Future<Uint8List?> take(String host, int port, String key, {required int max}) async {
    Socket? c;
    try {
      c = await Socket.connect(reach?.call(host) ?? host, port, timeout: const Duration(seconds: 6));
      c.add(latin1.encode(key));
      final out = BytesBuilder(copy: false);
      int? size;
      await for (final d in c.timeout(const Duration(seconds: 15))) {
        out.add(d);
        if (size == null && out.length >= 4) {
          final all = out.takeBytes();
          size = ByteData.sublistView(all).getUint32(0);
          if (size > max) return null;
          out.add(Uint8List.sublistView(all, 4));
        }
        if (size != null && out.length >= size) break;
      }
      return size != null && out.length == size ? out.takeBytes() : null;
    } catch (_) {
      return null;
    } finally {
      c?.destroy();
    }
  }

  bool _can = false;
  @override
  bool get canHost => _can;

  /// Asked again after a permission was given.
  Future<void> check() async {
    if (Platform.isAndroid) _can = await _ch.invokeMethod<bool>('can').catchError((_) => false) ?? false;
  }

  @override
  Future<({String name, String pass, String host})?> host() async {
    final r = await _ch.invokeMapMethod<String, String>('host').catchError((_) => null);
    return r == null ? null : (name: r['name']!, pass: r['pass']!, host: r['host']!);
  }

  @override
  Future<bool> join(String name, String pass) async => await _ch.invokeMethod<bool>('join', {'name': name, 'pass': pass}).catchError((_) => false) ?? false;

  @override
  Future<void> leave() => _ch.invokeMethod<void>('leave').catchError((_) {});
}
