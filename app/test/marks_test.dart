import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/checks.dart';
import 'package:tacitly/core/emoji.dart';
import 'package:tacitly/core/emoji_names.dart';
import 'package:tacitly/core/marks.dart';
import 'package:tacitly/ui/emoji.dart' show pickable;

String show(String s) => piecesOf(s).map((p) => p.kind == Look.plain ? p.text : '<${p.kind.name}:${p.inner.isEmpty ? p.text : p.inner.map((q) => q.kind == Look.plain ? q.text : '<${q.kind.name}:${q.text}>').join()}>').join();

void main() {
  test('marks become styles', () {
    expect(show('a *b* _c_ ~d~ `e`'), 'a <bold:b> <italic:c> <strike:d> <code:e>');
    expect(show('*b _c_*'), '<bold:b <italic:c>>');
    expect(show('```\nx *y*\n```'), '<block:x *y*>');
  });

  test('ordinary writing is left alone', () {
    for (final s in ['2 * 3 * 4', 'snake_case_name', '* a\n* b', '5*4*3', '~ roughly ~', '**', '__', '``', 'a_b', '*open', '*a\nb*']) {
      expect(show(s), s);
    }
  });

  test('links are whole and end before punctuation', () {
    expect(show('see https://a.b/x_y_z.'), 'see <link:https://a.b/x_y_z>.');
    expect(show('(www.a.b/c)'), '(<link:www.a.b/c>)');
    expect(show('*https://a.b/c*'), '<bold:<link:https://a.b/c>>');
  });

  test('nothing is lost and previews have no marks', () {
    expect(plainOf('*Hi* _there_ `x` ~no~ 2*3'), 'Hi there x no 2*3');
    expect(plainOf('https://a.b/x_y_z'), 'https://a.b/x_y_z');
  });

  test('hidden parts never show by accident', () {
    expect(show('it was ||the butler||!'), 'it was <hidden:the butler>!');
    expect(show('||two\nlines||'), '<hidden:two\nlines>');
    expect(show('||*a* b||'), '<hidden:<bold:a> b>');
    for (final s in ['a || b || c', 'x||y||z', '||', '||||', '|| a ||', '||open', 'a|b|c']) {
      expect(show(s), s);
    }
    expect(plainOf('it was ||the butler||!'), 'it was •••••!');
    expect(plainOf('*so ||secret|| yes*'), 'so ••••• yes');
    // Cutting a long message short must not open one up.
    const s = 'before ||ssssss|| after';
    for (var i = 0; i <= s.length; i++) {
      expect(plainOf(s.substring(0, cutAt(s, i))), isNot(contains('s')), reason: '$i');
    }
    expect(cutAt('ab🎉', 3), 2);
  });

  test('a reaction from someone else is an emoji or nothing', () {
    for (final s in ['👍', '❤️', '👩‍👩‍👧', '👍🏽']) {
      expect(cleanReaction(s), s);
    }
    expect(cleanReaction(''), '');
    for (final Object s in ['ok', 'admin', '1', '👍 👍', '👍' * 20, '👍x', 5, ['👍']]) {
      expect(cleanReaction(s), isNull, reason: '$s');
    }
  });

  test('every emoji in the picker can be found by a word', () {
    expect(namedEmoji.toSet(), pickable.toSet());
    expect(findEmoji('heart'), isNotEmpty);
    expect(findEmoji('HEART').toList(), findEmoji('heart').toList());
    expect(findEmoji('qqqq'), isEmpty);
  });

  test('hostile text is quick', () {
    final w = Stopwatch()..start();
    for (final s in ['*a ' * 8000, '_' * 20000, '*_~' * 8000, '`' * 20000, 'www.' * 6000, '```' * 8000, '||a ' * 8000, '|' * 20000, '||a|' * 8000, '||${'a ' * 10000}', '*${'a' * 20000}', '${'*_~' * 40}x${'~_*' * 40}']) {
      piecesOf(s);
    }
    expect(w.elapsedMilliseconds, lessThan(1500));
  });

  test('emoji alone are told from text', () {
    for (final s in ['🎉', '🏕️🔥', '👩‍👩‍👧', '👍🏽', '❤️', '🇮🇳']) {
      expect(onlyEmoji(s), isTrue, reason: s);
    }
    for (final s in ['', '1', '#', 'ok 🎉', '12', '©x']) {
      expect(onlyEmoji(s), isFalse, reason: s);
    }
  });
}
