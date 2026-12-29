import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:tacitly/app.dart';
import 'package:tacitly/core/engine.dart';
import 'package:tacitly/ui/chat.dart';
import 'package:tacitly/ui/home.dart';
import 'package:tacitly/ui/theme.dart';
import 'package:tacitly/ui/widgets.dart';

import 'harness.dart';

/// Pages should only build what looks different. These fail when something makes
/// them start over with every change, which is what made the app slow once.
void main() {
  late TestServer server;
  setUpAll(() async {
    await initCrypto();
    server = await TestServer.start();
  });
  tearDownAll(() => server.stop());

  testWidgets('pages leave alone what has not changed', (tester) async {
    late Engine a, b;
    await tester.runAsync(() async {
      a = await join(server, 'Asha');
      b = await join(server, 'Ben');
      await befriend(a, b);
      App.around(a);
      final now = DateTime.now().millisecondsSinceEpoch;
      await a.db.transaction(() async {
        for (var i = 0; i < 300; i++) {
          await a.db.run("INSERT INTO msgs(id,chat,sender,ts,kind,body,status) VALUES(?,?,?,?,'text',?,3)", ['m$i', b.uid, i.isEven ? b.uid : a.uid, now - (300 - i) * 60000, '{"text":"message $i with a few words"}']);
        }
        for (var i = 0; i < 40; i++) {
          await a.db.run("INSERT INTO peers(uid,name,state) VALUES(?,?,'contact')", ['p$i', 'Person $i']);
          await a.db.run("INSERT INTO chats(id,kind,last) VALUES(?,'dm',?)", ['p$i', now - i * 1000]);
        }
      });
    });
    addTearDown(tester.view.reset);
    quietPhone(tester);
    tester.view
      ..physicalSize = const Size(360, 780)
      ..devicePixelRatio = 1;

    Future<void> settle([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    /// Waits for [f] while the pages go on, as they take turns with it.
    Future<T> go<T>(Future<T> Function() f) async {
      T? got;
      var done = false;
      await tester.runAsync(() async => unawaited(f().then((v) {
        got = v;
        done = true;
      })));
      for (var i = 0; i < 100 && !done; i++) {
        await settle(1);
      }
      expect(done, isTrue);
      return got as T;
    }

    /// Slow machines need longer, but it has to come.
    Future<void> shows(Finder f, Matcher m) async {
      for (var i = 0; i < 200 && !m.matches(f, {}); i++) {
        await settle(1);
      }
      expect(f, m);
    }

    /// How many widgets are built while [f] happens and settles, each counted
    /// once, as slow machines see more steps of an animation. The time on screen
    /// may move on to the next minute meanwhile, so the best of three.
    Future<int> built(Future<void> Function() f) async {
      var least = 1 << 30;
      for (var i = 0; i < 3; i++) {
        final all = <Element>{};
        debugOnRebuildDirtyWidget = (e, _) => all.add(e);
        await go(f);
        // Every answer of the database takes a step here, so this needs several.
        await settle(20);
        debugOnRebuildDirtyWidget = null;
        if (all.length < least) least = all.length;
      }
      return least;
    }

    Widget app(Widget w) => MaterialApp(key: UniqueKey(), theme: buildTheme(Brightness.light, Accent.blue), home: MediaQuery.withNoTextScaling(child: w));
    // Tells every page to ask again, though nothing they show is different.
    Future<void> nothing() => a.setMuted('gone', true);

    await tester.pumpWidget(app(const Home()));
    await settle();
    final list = await built(nothing);
    final row = await built(() async => a.db.run("UPDATE peers SET name=name||'!' WHERE uid='p3'").then((_) => nothing()));
    expect(find.text('Person 3!!!'), findsOneWidget);
    expect(find.byType(Avatar), findsWidgets);

    // From tab to tab there is always something to see, also when the finger
    // changes its mind, and in the end just the open one is left.
    final home = tester.state<HomeState>(find.byType(Home));
    double seen() => tester.widgetList<FadeTransition>(find.byWidgetPredicate((w) => w is FadeTransition && w.child is TickerMode)).fold(0, (s, w) => s + w.opacity.value);
    int laid() => tester.widgetList<Offstage>(find.byWidgetPredicate((w) => w is Offstage && w.child is FadeTransition)).where((w) => !w.offstage).length;
    expect((laid(), seen()), (1, 1));
    for (final to in [Place.calls, Place.people, Place.chats]) {
      home.show(to);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        expect(seen(), greaterThan(.4), reason: 'an empty page on the way to $to');
      }
    }
    await settle(12);
    expect((laid(), seen()), (1, 1));
    expect(find.text('Person 3!!!'), findsOneWidget);

    await tester.pumpWidget(app(ChatScreen(b.uid)));
    await settle();
    final chat = await built(nothing);
    final one = await built(() => a.sendText(b.uid, 'One more'));
    await settle(12); // The last one slides in.
    await shows(find.text('One more'), findsNWidgets(3));
    debugPrint('list $list, one row $row, chat $chat, one message $one');
    expect(list, lessThan(5));
    expect(chat, lessThan(5));
    // Not nothing either, or it was not looked at for long enough.
    expect(row, inInclusiveRange(20, 270));
    expect(one, inInclusiveRange(20, 270));

    // What does not come from the database has to appear all the same.
    final p = Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 64)));
    expect(find.descendant(of: find.byType(ChatScreen), matching: find.byType(Image)), findsNothing);
    await go(() => b.setPhoto(b.uid, p));
    await go(() => eventually(() async => a.photo(b.uid) != null, 'photo'));
    await shows(find.descendant(of: find.byType(ChatScreen), matching: find.byType(Image)), findsWidgets);
    await go(() => a.setNick(b.uid, 'Benny'));
    await shows(find.text('Benny'), findsOneWidget);

    // A reaction and an edit change a message that is there already.
    final id = await go(() => a.sendText(b.uid, 'Before'));
    await settle();
    await go(() => a.edit(id, 'After'));
    await go(() => a.react(id, '👍'));
    await shows(find.text('Before'), findsNothing);
    await shows(find.text('After'), findsOneWidget);
    await shows(find.text('👍'), findsWidgets);

    // Back to the very first message, page by page, and nothing twice.
    final view = find.descendant(of: find.byType(ChatScreen), matching: find.byType(Scrollable)).first;
    final old = find.textContaining('message 0 ');
    // The other side's answers to what was just sent come first.
    await go(() => eventually(() async => (await a.messages(b.uid, limit: 1)).first.status >= 2 && await a.db.one('SELECT 1 AS x FROM jobs') == null, 'delivered'));
    await settle(20);
    var pages = 0;
    debugOnRebuildDirtyWidget = (e, _) => pages += e.widget is Scaffold ? 1 : 0;
    for (var i = 0; i < 60 && old.evaluate().isEmpty; i++) {
      await tester.drag(view, const Offset(0, 2500), warnIfMissed: false);
      await settle(2);
    }
    debugOnRebuildDirtyWidget = null;
    expect(pages, 0, reason: 'older messages join the list, and the rest stays');
    expect(old, findsOneWidget);
    // What changes that far back is noticed as well.
    await go(() => a.react('m0', '🎉'));
    await shows(find.text('🎉'), findsWidgets);
    // And once at the end again, so is what is new there.
    tester.state<ScrollableState>(view).position.jumpTo(0);
    await settle();
    await go(() => b.sendText(a.uid, 'Fresh from Ben'));
    await go(() => eventually(() async => (await a.messages(b.uid, limit: 1)).first.text == 'Fresh from Ben', 'news'));
    await settle(12);
    await shows(find.text('Fresh from Ben'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    await go(a.close);
    await go(b.close);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
