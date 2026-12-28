import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/update.dart';
import 'package:tacitly/platform/platform.dart';

void main() {
  test('the version shown is the version built', () {
    expect(RegExp(r'^version: ([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())![1], appVersion);
  });

  test('versions are compared as numbers', () {
    expect(isNewer('0.10.0', '0.9.0'), isTrue);
    expect(isNewer('1.0', '0.99.9'), isTrue);
    expect(isNewer('0.9.1', '0.9'), isTrue);
    expect(isNewer('0.9.0', '0.9.0'), isFalse);
    expect(isNewer('0.9', '0.9.0'), isFalse);
    expect(isNewer('0.9.0', '0.10.0'), isFalse);
  });

  test('only an offer that makes sense counts', () {
    final good = {'version': '1.2.3', 'abi': 'arm64-v8a', 'size': 1000, 'sha256': 'a' * 64, 'notes': ['One', ' ', 'x' * 500]};
    final o = Offer.parse(jsonEncode(good))!;
    expect((o.version, o.size, o.notes.length, o.notes.last.length), ('1.2.3', 1000, 2, 201));
    expect(Offer.parse(jsonEncode({...good}..remove('notes')))!.notes, isEmpty);
    for (final bad in [
      {'version': 'latest'}, {'version': '1'}, {'version': '99999.1'}, {'size': 0}, {'size': -1}, {'size': 1 << 30}, {'size': '1000'}, //
      {'sha256': 'abc'}, {'sha256': null}, {'abi': 5}, {'notes': 'text'},
    ]) {
      expect(Offer.parse(jsonEncode({...good, ...bad})), isNull, reason: '$bad');
    }
    expect(Offer.parse('<html>'), isNull);
    expect(Offer.parse('[]'), isNull);
  });

  test('it comes from the release it was announced in', () {
    const o = Offer(version: '1.2.3', abi: '', size: 1, sha256: '', notes: []);
    expect('$latest', 'https://github.com/YuvrajS01/tacitly/releases/latest/download/update.json');
    expect('${o.file}', 'https://github.com/YuvrajS01/tacitly/releases/download/v1.2.3/tacitly-1.2.3.apk');
    // The files are named by the script that gathers them.
    expect(File('tool/offer_update.sh').readAsStringSync(), contains(r'name=tacitly-$version.apk'));
  });

  group('a download', () {
    late HttpServer server;
    late Directory dir;
    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('tacitly');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        if (r.uri.path == '/gone') r.response.statusCode = 404;
        r.response.add(List.filled(100000, 7));
        await r.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
    final broken = throwsA(isA<FormatException>());

    test('arrives whole, and tells how far it is', () async {
      final seen = <double>[];
      final f = File(await Download(at('/app'), 100000).run(seen.add));
      expect(await f.length(), 100000);
      expect(seen.last, 1);
    });

    test('is dropped when it is not what was announced', () async {
      await expectLater(Download(at('/app'), 99999).run((_) {}), broken);
      await expectLater(Download(at('/app'), 100001).run((_) {}), broken);
      await expectLater(Download(at('/gone'), 100000).run((_) {}), broken);
      expect(await dir.list(recursive: true).where((f) => f is File).isEmpty, isTrue);
    });
  });
}
