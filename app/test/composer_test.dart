import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/app.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/ui/chat.dart';
import 'package:tacitly/ui/pictures.dart';
import 'package:tacitly/ui/theme.dart';
import 'package:tacitly/ui/touch.dart';

import 'harness.dart';

void main() {
  late TestServer s;
  setUpAll(() async {
    await initCrypto();
    s = await TestServer.start();
  });
  tearDownAll(() => s.stop());

  Uint8List png({required bool cut}) {
    final p = img.Image(width: 120, height: 120, numChannels: 4);
    img.fill(p, color: img.ColorRgba8(200, 40, 40, cut ? 0 : 255));
    img.fillCircle(p, x: 60, y: 60, radius: 40, color: img.ColorRgba8(40, 90, 200, 255));
    return img.encodePng(p);
  }

  Uint8List gif() {
    final p = img.Image(width: 40, height: 30);
    for (var i = 0; i < 3; i++) {
      final f = i == 0 ? p : p.addFrame();
      img.fill(f, color: img.ColorRgb8(80 * i, 0, 120));
    }
    return img.encodeGif(p);
  }

  /// Lets what happens outside the test's own clock happen.
  Future<void> live(WidgetTester t, [int n = 12]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Waits for [f] with the page still going. What the page began runs on the
  /// test's own clock, so waiting with that stopped could take forever.
  Future<T> during<T>(WidgetTester t, Future<T> Function() f) async {
    T? v;
    Object? wrong;
    var done = false;
    unawaited(() async {
      try {
        v = await f();
      } catch (e) {
        wrong = e;
      }
      done = true;
    }());
    for (var i = 0; i < 400 && !done; i++) {
      await live(t, 1);
    }
    if (!done) fail('never finished');
    if (wrong != null) fail('$wrong');
    return v as T;
  }

  /// Keeps the page going until [e] has [n] messages.
  Future<void> arrive(WidgetTester t, Engine e, String chat, int n) async {
    for (var i = 0; i < 80; i++) {
      if ((await during(t, () => e.messages(chat))).length == n) return;
      await live(t, 4);
    }
    fail('never got $n messages');
  }

  Future<void> leave(WidgetTester t, List<Engine> all) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20)); // Connections that are kept for a while.
    for (final e in all) {
      await during(t, e.close);
      closed.add(e);
    }
    await t.pump(const Duration(seconds: 20));
  }

  testWidgets('GIFs and stickers from the keyboard go out at once, other pictures are shown first', (t) async {
    late Engine a, b;
    await t.runAsync(() async {
      a = await join(s, 'Asha');
      b = await join(s, 'Ben');
      await befriend(a, b);
      App.around(a);
    });
    quietPhone(t);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light, Accent.blue), home: ChatScreen(b.uid)));
    await live(t);
    final keys = t.widget<TextField>(find.byType(TextField)).contentInsertionConfiguration!;
    expect(keys.allowedMimeTypes, containsAll(['image/gif', 'image/webp.wasticker']));
    void insert(String mime, Uint8List? d) => keys.onContentInserted(KeyboardInsertedContent(mimeType: mime, uri: 'content://x', data: d));

    final moving = gif();
    insert('image/gif', moving);
    await live(t);
    insert('image/webp.wasticker', png(cut: true)); // Named wrongly, as keyboards do.
    await live(t);
    await arrive(t, b, a.uid, 2);
    final got = await during(t, () => b.messages(a.uid));
    expect([for (final m in got) m.summary], ['Sticker', 'GIF']);
    expect(got[0].body['mime'], 'image/png');
    expect(await during(t, () => b.fetchFile(got[1])), moving, reason: 'still moves');
    expect(find.byType(PictureSticker), findsOneWidget);
    expect(find.byType(SendPreview), findsNothing);

    insert('image/png', null);
    await live(t);
    expect(find.textContaining('did not pass on'), findsOneWidget);

    insert('image/png', png(cut: false));
    await live(t);
    expect(find.byType(SendPreview), findsOneWidget);
    expect(await during(t, () async => (await a.messages(b.uid)).length), 2);
    await leave(t, [a, b]);
  });

  testWidgets('two people holding at once feel each other', (t) async {
    late Engine a, b;
    late Widget page;
    await t.runAsync(() async {
      a = await join(s, 'Asha');
      b = await join(s, 'Ben');
      await befriend(a, b);
      App.around(a);
      page = TouchPage((await a.chat(b.uid))!);
    });
    quietPhone(t);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light, Accent.blue), home: page));
    await live(t, 3);
    final finger = await t.startGesture(t.getCenter(find.byIcon(LucideIcons.fingerprintPattern)));
    await live(t, 6);
    expect(find.text('Waiting for Ben'), findsOneWidget);
    expect(b.touchedIn(a.uid), isTrue);
    await during(t, () => b.touch(a.uid, true));
    await live(t, 6);
    expect(find.text('You are both here'), findsOneWidget);
    await finger.moveBy(const Offset(0, 60)); // A thumb that slips is still there.
    await live(t, 3);
    expect(find.text('You are both here'), findsOneWidget);
    await finger.up();
    await live(t, 6);
    expect(find.text('Ben is holding'), findsOneWidget);
    expect(b.touchedIn(a.uid), isFalse);
    await leave(t, [a, b]);
  });

  testWidgets('a voice message can wait to be heard, then be sent or thrown away', (t) async {
    late Engine a, b;
    late Directory dir;
    await t.runAsync(() async {
      a = await join(s, 'Asha');
      b = await join(s, 'Ben');
      await befriend(a, b);
      App.around(a);
      dir = await Directory.systemTemp.createTemp('tacitly-voice');
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    quietPhone(t);
    final quiet = t.binding.defaultBinaryMessenger.allMessagesHandler!;
    var path = '';
    const codec = StandardMethodCodec();
    t.binding.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) async {
      if (channel == 'plugins.flutter.io/path_provider') return codec.encodeSuccessEnvelope(dir.path);
      if (channel != 'com.llfbandit.record/messages') return quiet(channel, handler, message);
      final call = codec.decodeMethodCall(message);
      if (call.method == 'start') {
        path = (call.arguments as Map)['path'] as String;
        File(path).writeAsBytesSync(List.filled(500, 7));
      }
      return codec.encodeSuccessEnvelope(switch (call.method) {
        'hasPermission' || 'isEncoderSupported' => true,
        'getAmplitude' => {'current': -20.0, 'max': -10.0},
        'stop' => path,
        _ => null,
      });
    };
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light, Accent.blue), home: ChatScreen(b.uid)));
    await live(t);

    Future<void> record() async {
      await t.tap(find.byTooltip('Record voice message'));
      await live(t, 32);
      await t.tap(find.byTooltip('Stop and listen first'));
      await live(t, 6);
      expect(find.byTooltip('Listen'), findsOneWidget);
      expect(File(path).existsSync(), isFalse, reason: 'nothing readable stays on the phone');
    }

    await record();
    await t.tap(find.byTooltip('Discard recording'));
    await live(t, 4);
    expect(find.byTooltip('Record voice message'), findsOneWidget);
    expect(await during(t, () async => (await a.messages(b.uid)).length), 0);

    await record();
    await t.tap(find.byTooltip('Send voice message'));
    await live(t, 6);
    await arrive(t, b, a.uid, 1);
    final m = (await during(t, () => b.messages(a.uid))).single;
    expect(m.body['wave'], hasLength(30));
    expect(await during(t, () => b.fetchFile(m)), List.filled(500, 7));
    await leave(t, [a, b]);
  });
}
