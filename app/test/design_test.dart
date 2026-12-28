import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Shortcuts;
import 'package:tacitly/app.dart';
import 'package:tacitly/core/calls.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/core/update.dart';
import 'package:tacitly/ui/about.dart';
import 'package:tacitly/ui/add.dart';
import 'package:tacitly/ui/agenda.dart';
import 'package:tacitly/ui/appearance.dart';
import 'package:tacitly/ui/ask.dart';
import 'package:tacitly/ui/call.dart';
import 'package:tacitly/ui/calls.dart';
import 'package:tacitly/ui/chat.dart';
import 'package:tacitly/ui/costs.dart';
import 'package:tacitly/ui/details.dart';
import 'package:tacitly/ui/draw.dart';
import 'package:tacitly/ui/face.dart';
import 'package:tacitly/ui/folders.dart';
import 'package:tacitly/ui/help.dart';
import 'package:tacitly/ui/home.dart';
import 'package:tacitly/ui/list.dart';
import 'package:tacitly/ui/nearby.dart';
import 'package:tacitly/ui/numbers.dart';
import 'package:tacitly/ui/onboarding.dart';
import 'package:tacitly/ui/phrases.dart';
import 'package:tacitly/ui/ringing.dart';
import 'package:tacitly/ui/plan.dart';
import 'package:tacitly/ui/reminding.dart';
import 'package:tacitly/ui/poll.dart';
import 'package:tacitly/ui/safe.dart';
import 'package:tacitly/ui/settings.dart';
import 'package:tacitly/ui/shortcuts.dart';
import 'package:tacitly/ui/starred.dart';
import 'package:tacitly/ui/storage.dart';
import 'package:tacitly/ui/theme.dart';
import 'package:tacitly/ui/update.dart';

import 'harness.dart';

// Holds the pages to docs/DESIGN.md.

/// What is inside the brackets that open at [i].
String inside(String s, int i) {
  var depth = 0;
  for (var j = i; j < s.length; j++) {
    if (s[j] == '(') depth++;
    if (s[j] == ')' && --depth == 0) return s.substring(i + 1, j);
  }
  return '';
}

double light(Color c) {
  double f(double v) => v <= .04045 ? v / 12.92 : pow((v + .055) / 1.055, 2.4).toDouble();
  return .2126 * f(c.r) + .7152 * f(c.g) + .0722 * f(c.b);
}

double contrast(Color a, Color b) {
  final x = light(a), y = light(b);
  return (max(x, y) + .05) / (min(x, y) + .05);
}

/// There is no phone here to ring or to notify, so every such request is
/// answered with nothing, or with no.
void quietPhone(WidgetTester tester) {
  tester.binding.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) => handler?.call(message) ?? Future.value(channel.startsWith('flutter/') ? null : const StandardMethodCodec().encodeSuccessEnvelope(channel == 'tacitly/ring' ? false : null));
  AndroidFlutterLocalNotificationsPlugin.registerWith();
}

/// The page of a call, as if one was going on.
Widget during(CallPhase p, String chat) {
  App.i.calls
    ..phase = p
    ..chat = chat
    ..caller = p == CallPhase.ringing ? chat : null
    ..video = p == CallPhase.ringing;
  return const CallScreen();
}

void main() {
  group('measures', () {
    final files = [for (final f in Directory('lib/ui').listSync()) if (f is File && !f.path.endsWith('tokens.dart')) f];
    // A number of its own: not part of a name, a sum or an index.
    final number = RegExp(r'(?<![\w.$\[*/<>] ?)(?<![*/<>=] )\b[1-9]\d*(?:\.\d+)?\b(?! ?[*/<>\]])');

    List<String> look(String what, Iterable<String> Function(String s) find) => [
      for (final f in files) for (final hit in find(f.readAsStringSync())) '${f.path}: $what $hit',
    ];

    test('space comes from the one scale', () {
      final bad = [
        ...look('EdgeInsets', (s) sync* {
          for (final m in RegExp(r'EdgeInsets\.\w+(?=\()').allMatches(s)) {
            // Sums with what the phone reports are worked out, not chosen.
            final v = inside(s, m.end).replaceAll(RegExp(r'\w+\([^()]*\)'), '');
            if (number.hasMatch(v)) yield v;
          }
        }),
        ...look('gap', (s) => RegExp(r'SizedBox\((?:width|height): \d+(?:\.\d+)?\)|\b(?:run)?[sS]pacing: [1-9][\d.]*').allMatches(s).map((m) => m[0]!)),
      ];
      expect(bad, isEmpty);
    });

    test('corners, icons and text come from their scales', () {
      final bad = [
        ...look('corner', (s) => RegExp(r'^(?!.*(?:arcToPoint|fromRectAndCorners|\* k\b)).*(?:Radius\.circular\(|\bradius: )[1-9][\d.]*\b(?! \*)', multiLine: true).allMatches(s).map((m) => m[0]!.trim())),
        ...look('icon', (s) => RegExp(r'\bIcon\([^()]*size: [1-9][\d.]*').allMatches(s).map((m) => m[0]!)),
        ...look('text', (s) => RegExp(r'fontSize: [1-9][\d.]*').allMatches(s).map((m) => m[0]!)),
      ];
      expect(bad, isEmpty);
    });

    test('text styles keep to the grid and stay large enough', () {
      for (final dense in [false, true]) {
        final x = buildTheme(Brightness.light, Accent.blue, dense: dense).textTheme;
        for (final s in [x.displayMedium, x.displaySmall, x.headlineSmall, x.titleLarge, x.titleMedium, x.bodyLarge, x.bodyMedium, x.bodySmall, x.labelLarge, x.labelMedium, x.labelSmall]) {
          expect(s!.fontSize, greaterThanOrEqualTo(12));
          expect((s.fontSize! * s.height!) % 4, anyOf(closeTo(0, .01), closeTo(4, .01)), reason: '$s');
        }
      }
    });
  });

  test('text can be read on everything it stands on', () {
    for (final b in Brightness.values) {
      for (final a in Accent.values) {
        for (final strong in [false, true]) {
          final t = buildTheme(b, a, strong: strong).extension<Tone>()!, least = strong ? 7.0 : 4.5;
          void check(String what, Color front, Color back, double least) => expect(contrast(front, back), greaterThanOrEqualTo(least), reason: '$what, ${b.name}, ${a.name}${strong ? ', strong' : ''}');
          for (final (name, back) in [('page', t.paper), ('side', t.side), ('card', t.raised), ('fill', t.fill)]) {
            check('text on $name', t.ink, back, least);
            check('small print on $name', t.quiet, back, least);
          }
          check('a sent message', t.onMine, t.mine, 4.5);
          check('a main button', t.onMain, t.main, 4.5);
          check('links', t.signal, t.paper, 4.5);
          check('danger', t.danger, t.paper, 4.5);
        }
      }
    }
  });

  test('a call can be read in the colours of whoever calls', () {
    for (var i = 0; i < 60; i++) {
      final c = CallGlow.of('$i');
      for (final back in [c.near, c.far]) {
        expect(contrast(Color.alphaBlend(Colors.white.withValues(alpha: .82), back), back), greaterThanOrEqualTo(4.5), reason: '$back');
      }
    }
  });

  test('a face lands before its round is over', () {
    for (final b in Being.values) {
      for (var v = 0.0; v <= 1; v += .01) {
        final (up, wide) = leap(b, v);
        expect(up, inInclusiveRange(0, 1));
        expect(wide.abs(), lessThan(.05));
      }
      expect(leap(b, 1).$1, closeTo(0, .01));
    }
  });

  group('pages', () {
    late TestServer server;
    setUpAll(() async {
      await initCrypto();
      for (final (name, file) in [('Geist', 'Geist'), ('GeistMono', 'GeistMono')]) {
        await (FontLoader(name)..addFont(Future.value(ByteData.sublistView(File('assets/fonts/$file.ttf').readAsBytesSync())))).load();
      }
      server = await TestServer.start();
    });
    tearDownAll(() => server.stop());

    /// Shows [w], and lets it ask the database what it needs.
    Future<void> show(WidgetTester tester, Widget w, Size size, double text, {bool night = false}) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(text), disableAnimations: true),
        child: Builder(
          builder: (c) => MaterialApp(
            key: UniqueKey(), theme: buildTheme(night ? Brightness.dark : Brightness.light, Accent.blue, dense: isDense(c)), //
            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text), disableAnimations: true), child: child!),
            home: w,
          ),
        ),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    // In halves, which can run beside each other.
    // ignore: curly_braces_in_flow_control_structures
    for (final half in [0, 1]) testWidgets('fit every screen and text size, and are easy to hit, ${half + 1} of 2', (tester) async {
      late Engine a, b;
      late Map<String, Widget Function()> pages;
      await tester.runAsync(() async {
        a = await join(server, 'Asha');
        b = await join(server, 'Bartholomew Featherstonehaugh');
        await befriend(a, b);
        App.around(a);
        final to = b.uid, at = DateTime.now().add(const Duration(days: 2));
        await a.sendText(to, 'Are we still on for the lake? I can bring the boat, and enough food for everyone who said they would come.');
        await b.sendText(a.uid, 'Yes!');
        final list = await a.sendList(to, 'For the weekend at the lake', ['Tent', 'Something warm to wear in the evening', 'Firewood']);
        final costs = await a.sendCosts(to, 'Weekend at the lake', '€');
        await a.sendPoll(to, 'Which day suits everyone best?', ['Saturday morning', 'Sunday']);
        final plan = await a.sendPlan(to, 'Picnic by the water', at, place: 'The old boathouse');
        await a.sendFace(to, [1, 2, 0, 3, 4], 2);
        await a.sendHands(to);
        await a.sendWord(to, 'canoe');
        await a.setStarred([plan], true);
        final group = await a.createGroup('Everyone who is coming to the lake', [to]);
        await a.sendText(group, 'Hello all');
        await eventually(() async => (await a.messages(to)).any((m) => m.text == 'Yes!'), 'an answer');
        final note = await a.sendText(await a.notes(), 'Take the cake out of the oven, and let it cool before the icing goes on'), noted = (await a.message(note))!;
        final chat = (await a.chat(to))!, many = (await a.chat(group))!, spent = (await a.message(costs))!, names = {a.uid: 'Asha', to: 'Bartholomew'};
        pages = {
          'Home': () => const Home(), 'Chat': () => ChatScreen(to), 'Group': () => ChatScreen(group), 'Settings': () => const Settings(), 'Privacy': () => const PrivacyPage(), //
          'Notices': () => const NoticesPage(), 'Phrase': () => const PhrasePage(), 'Devices': () => const Devices(), 'About you': () => const AboutPage(), 'Appearance': () => const Appearance(),
          'Look': () => ChatLookPage(to), 'Details': () => Details(to), 'Group details': () => Details(group), 'Media': () => Media(chat), 'Numbers': () => NumbersPage(chat),
          'Storage': () => const Storage(), 'Coming up': () => const Agenda(), 'Starred': () => const Starred(), 'Phrases': () => const PhrasesPage(), 'Check in': () => const CheckIn(),
          'Help': () => const Help(), 'Shortcuts': () => const Shortcuts(), 'Nearby': () => const Nearby(), 'Add': () => const AddPerson(), 'New group': () => const NewGroup(),
          'Folder': () => const FolderPage(), 'Archived': () => const Archived(), 'New call': () => const NewCall(), 'Calls': () => CallDetails(to), 'Poll': () => NewPoll(to),
          'New list': () => NewList(to), 'List': () => ListPage(list, canChange: true), 'New costs': () => NewCosts(to), 'Costs': () => CostsPage(costs, canChange: true), 'Add cost': () => AddCost(spent, names),
          'New plan': () => NewPlan(to), 'Question': () => NewAsk(to), 'Face': () => FaceMaker(a.uid), 'Draw': () => const DrawPad(), 'Welcome': () => const Welcome(), 'Create': () => const Create(),
          'Update': () => UpdatePage(look: (_) async => (newer: true, offer: const Offer(version: '99.0', abi: 'arm64-v8a', size: 35000000, sha256: '', notes: ['Answer right from a notification', 'Calls ring with a face and larger buttons']))),
          'No update': () => UpdatePage(look: (_) async => (newer: false, offer: null)),
          'Ringing': () => during(CallPhase.ringing, to), 'Calling': () => during(CallPhase.calling, to), 'Group call': () => during(CallPhase.calling, group),
          'Reminding': () {
            App.i.calls.phase = CallPhase.idle;
            App.i.reminding.value = noted;
            return const RemindingScreen();
          },
          'Notes': () {
            App.i.reminding.value = null;
            return ChatScreen(a.uid);
          },
        };
        expect(many.isGroup, isTrue);
      });
      addTearDown(tester.view.reset);
      quietPhone(tester);
      final wrong = <String>[], handle = tester.ensureSemantics(), before = FlutterError.onError;
      var where = '';
      FlutterError.onError = (d) {
        final s = d.toString();
        wrong.add('$where: ${d.exceptionAsString().split('\n').take(2).join(' ')} ${RegExp(r'lib/ui/\S+\.dart:\d+').firstMatch(s)?[0] ?? ''}');
      };
      String brief(String? s) => '$s'.replaceAll(RegExp(r'actions: \[.*?\], |flags: \[.*?\], |textDirection: \w+|See also:.*', dotAll: true), '').replaceAll('\n', ' ');
      for (final (i, MapEntry(key: name, value: page)) in pages.entries.indexed) {
        if (i % 2 != half) continue;
        for (final (size, text) in const [(Size(320, 640), 2.0), (Size(360, 740), 1.0), (Size(700, 900), 1.0), (Size(844, 390), 1.0), (Size(1280, 800), 1.3)]) {
          where = '$name at ${size.width.round()} by ${size.height.round()}, text $text';
          // The widest is a computer with a mouse, where things sit closer.
          debugDefaultTargetPlatformOverride = size.width == 1280 ? TargetPlatform.linux : null;
          await show(tester, page(), size, text, night: size.width == 700);
          if (size.width != 360) continue;
          final hit = await iOSTapTargetGuideline.evaluate(tester);
          if (!hit.passed) wrong.add('$where: ${brief(hit.reason)}');
          final said = await labeledTapTargetGuideline.evaluate(tester);
          if (!said.passed) wrong.add('$where: ${brief(said.reason)}');
        }
      }
      FlutterError.onError = before;
      debugDefaultTargetPlatformOverride = null;
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(() async {
        await a.close();
        await b.close();
      });
      expect(wrong.toSet().join('\n'), isEmpty);
    });

    testWidgets('a chat keeps its place as the window grows and shrinks', (tester) async {
      late Engine a, b;
      await tester.runAsync(() async {
        a = await join(server, 'Asha');
        b = await join(server, 'Ben');
        await befriend(a, b);
        App.around(a);
      });
      addTearDown(tester.view.reset);
      quietPhone(tester);
      tester.view.devicePixelRatio = 1;
      Future<void> at(double w, double h) async {
        tester.view.physicalSize = Size(w, h);
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light, Accent.blue), home: const Home()));
      await at(800, 1000);
      openChat(tester.element(find.byType(Home)), b.uid);
      await at(800, 1000);
      expect(find.byType(BackButton).evaluate().length + find.byTooltip('Back').evaluate().length, 1);
      await tester.enterText(find.byType(TextField).last, 'Half a thought');
      await at(1000, 800);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).pane, isTrue);
      expect(find.byType(ChatList), findsOneWidget);
      expect(find.text('Half a thought'), findsWidgets);
      await at(800, 1000);
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).pane, isFalse);
      expect(find.text('Half a thought'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(() async {
        await a.close();
        await b.close();
      });
    });
  });
}
