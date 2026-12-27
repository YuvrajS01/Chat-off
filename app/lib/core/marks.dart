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

/// Things that shops, ad networks and apps add to a link to see who passed it
/// on to whom. Known ones only: anything else may be needed to open the page.
final _trackers = RegExp(r'^(utm_\w+|fbclid|gclid|gclsrc|dclid|gbraid|wbraid|msclkid|yclid|twclid|ttclid|igshid|igsh|mc_cid|mc_eid|mkt_tok|_hsenc|_hsmi|vero_id|oly_anon_id|oly_enc_id|wickedid|rb_clickid|s_cid|ml_subscriber|ml_subscriber_hash|_openstat)$', caseSensitive: false);

/// The same, but only on these sites, as the names are too short to be sure.
final _perSite = {
  RegExp(r'(^|\.)(youtube\.com|youtu\.be|spotify\.com)$'): const {'si', 'pp', 'feature'},
  RegExp(r'(^|\.)(x\.com|twitter\.com)$'): const {'s', 't', 'ref_src', 'ref_url'},
  RegExp(r'(^|\.)tiktok\.com$'): const {'_r', '_t', 'is_from_webapp', 'sender_device', 'share_app_id', 'share_link_id'},
  RegExp(r'(^|\.)amazon\.[a-z.]{2,6}$'): const {'pd_rd_w', 'pd_rd_r', 'pd_rd_wg', 'pd_rd_i', 'pf_rd_p', 'pf_rd_r', 'crid', 'sprefix', 'ref_', 'qid'},
};

/// [s] with the trackers taken out of its links, and how many there were. All
/// else stays as it was written, letter for letter.
(String, int) cleanLinks(String s) {
  if (!s.contains('?')) return (s, 0);
  var n = 0;
  String one(String link) {
    final q = link.indexOf('?');
    if (q < 0 || link.lastIndexOf('#', q) >= 0) return link;
    final host = Uri.tryParse(link.toLowerCase().startsWith('www.') ? 'https://$link' : link)?.host.toLowerCase() ?? '';
    if (host.isEmpty) return link;
    final here = {for (final e in _perSite.entries) if (e.key.hasMatch(host)) ...e.value};
    final hash = link.indexOf('#', q), end = hash < 0 ? link.length : hash;
    final parts = link.substring(q + 1, end).split('&'), kept = [
      for (final p in parts) if (!_trackers.hasMatch(p.split('=').first) && !here.contains(p.split('=').first)) p, //
    ];
    if (kept.length == parts.length) return link;
    n += parts.length - kept.length;
    return '${link.substring(0, q)}${kept.isEmpty ? '' : '?${kept.join('&')}'}${link.substring(end)}';
  }

  final out = s.replaceAllMapped(_marks, (m) => m[1] == null ? _inside(m[0]!, one) : one(m[1]!));
  return (out, n);
}

/// Links within *bold* and the like count too, but `code` is left alone.
String _inside(String s, String Function(String) one) => s.startsWith('`') ? s : s.replaceAllMapped(_link, (m) => one(m[0]!));
final _link = RegExp('(?:https?://|www\\.)[^\\s<>"*~|]*[^\\s<>".,;:!?)\\]}’”*~_|]', caseSensitive: false);
