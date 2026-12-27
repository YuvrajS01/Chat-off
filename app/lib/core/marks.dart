/// Pieces of a message with a style of their own. Links are found first where
/// both would match, so an address with underscores stays whole.
enum Look { plain, link, block, code, bold, italic, strike, hidden }

class Piece {
  const Piece(this.kind, this.text, [this.inner = const []]);
  final Look kind;
  final String text;
  final List<Piece> inner;
}

const _hiddenMark = r'(?<![\w|])\|\|(?=[^\s|])([^|]*[^\s|])\|\|(?![\w|])';
final _hidden = RegExp(_hiddenMark);

/// Where to cut [s] so that it is no longer than [end], and no hidden part or
/// emoji is left half open. Half a hidden part would be shown to everyone.
int cutAt(String s, int end) {
  if (end >= s.length) return s.length;
  for (final m in _hidden.allMatches(s)) {
    if (m.start >= end) break;
    if (m.end > end) return m.start;
  }
  return end > 0 && (s.codeUnitAt(end - 1) & 0xfc00) == 0xd800 ? end - 1 : end;
}

final _marks = RegExp(
  r'((?:https?://|www\.)[^\s<>"]*[^\s<>".,;:!?)\]}’”*~])' // 1 link
  r'|```\n?([^`]+?)\n?```' // 2 block
  r'|`([^`\n]+)`' // 3 code
  r'|(?<![\w*])\*(?=[^\s*])([^*\n]*[^\s*])\*(?![\w*])' // 4 bold
  r'|(?<![\w_])_(?=[^\s_])([^_\n]*[^\s_])_(?![\w_])' // 5 italic
  r'|(?<![\w~])~(?=[^\s~])([^~\n]*[^\s~])~(?![\w~])' // 6 strike
  '|$_hiddenMark', // 7 hidden
  caseSensitive: false,
);

/// Splits text into its marked pieces. Marks may hold other marks.
List<Piece> piecesOf(String s, [int depth = 0]) {
  final out = <Piece>[];
  var at = 0;
  void plain(int to) {
    if (to > at) out.add(Piece(Look.plain, s.substring(at, to)));
  }

  for (final m in _marks.allMatches(s)) {
    final g = [for (var i = 1; i <= 7; i++) m[i]], i = g.indexWhere((v) => v != null);
    final kind = Look.values[i + 1], text = g[i]!;
    plain(m.start);
    at = m.end;
    out.add(Piece(kind, text, kind.index >= Look.bold.index && depth < 3 ? piecesOf(text, depth + 1) : const []));
  }
  plain(s.length);
  return out;
}

/// Finds the names written in a message, as in "@Asha". Longer names come first,
/// so "@Ben Two" is not taken for Ben. Null when there is nobody to look for.
RegExp? namesPattern(Iterable<String> names) {
  final all = {...names}..remove('');
  if (all.isEmpty) return null;
  final longest = all.toList()..sort((a, b) => b.length - a.length);
  return RegExp('@(${longest.map(RegExp.escape).join('|')})(?![\\p{L}\\p{N}_])', unicode: true);
}

/// Which of [names] are written in [s].
Set<String> namesFound(String s, Iterable<String> names) =>
    s.contains('@') ? {...?namesPattern(names)?.allMatches(s).map((m) => m[1]!)} : const {};

/// The same text with the marks taken out, for previews and notifications.
/// Hidden parts stay hidden there.
String plainOf(String s) => s.contains(_mark) ? piecesOf(s).map(_flat).join() : s;
final _mark = RegExp('[*_~`|]');
String _flat(Piece p) => p.kind == Look.hidden ? '•••••' : p.inner.isEmpty ? p.text : p.inner.map(_flat).join();
