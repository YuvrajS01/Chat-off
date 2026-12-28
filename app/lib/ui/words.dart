import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/marks.dart';
import 'widgets.dart';
import 'theme.dart';

/// Message text: links open, and *bold*, _italic_, ~strike~ and `code` show as
/// such. ||Hidden|| parts show once tapped. Very long messages are folded.
class Words extends StatefulWidget {
  const Words(this.text, {super.key, required this.style, this.named = const {}, this.us});
  final String text;

  /// People named in it, by the name written there.
  final Map<String, String> named;

  /// How our own name stands out.
  final Color? us;
  final TextStyle style;
  @override
  State<Words> createState() => _WordsState();
}

class _WordsState extends State<Words> {
  static const _fold = 900, _lines = 22;
  final _taps = <TapGestureRecognizer>[];
  late InlineSpan _span;
  bool _open = false, _long = false, _shown = false;

  RegExp? _names;
  List<InlineSpan> _withNames(String s) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _names!.allMatches(s)) {
      out
        ..add(TextSpan(text: s.substring(at, m.start)))
        ..add(TextSpan(text: m[0], style: TextStyle(fontWeight: FontWeight.w600, color: widget.named[m[1]] == App.i.engine.uid ? widget.us : null)));
      at = m.end;
    }
    return out..add(TextSpan(text: s.substring(at)));
  }

  InlineSpan _make(Piece p) {
    final fg = widget.style.color!;
    TextSpan within(TextStyle s) => p.inner.isEmpty ? TextSpan(text: p.text, style: s) : TextSpan(style: s, children: [for (final q in p.inner) _make(q)]);
    final mono = TextStyle(fontFamily: 'GeistMono', fontFamilyFallback: const ['Geist', 'monospace'], fontSize: widget.style.fontSize! - 2, letterSpacing: 0, backgroundColor: fg.withValues(alpha: .09));
    switch (p.kind) {
      case Look.plain:
        return _names == null || !p.text.contains('@') ? TextSpan(text: p.text) : TextSpan(children: _withNames(p.text));
      case Look.link:
        final u = Uri.tryParse(p.text.toLowerCase().startsWith('www.') ? 'https://${p.text}' : p.text);
        if (u == null || u.host.isEmpty) return TextSpan(text: p.text);
        final tap = TapGestureRecognizer()..onTap = () => attempt(context, () => launchUrl(u, mode: LaunchMode.externalApplication));
        _taps.add(tap);
        return TextSpan(text: p.text, recognizer: tap, style: TextStyle(decoration: TextDecoration.underline, decorationColor: fg.withValues(alpha: .45)));
      case Look.block || Look.code:
        return TextSpan(text: p.text, style: mono);
      case Look.bold:
        return within(const TextStyle(fontWeight: FontWeight.w600));
      case Look.italic:
        return within(const TextStyle(fontStyle: FontStyle.italic));
      case Look.strike:
        return within(TextStyle(decoration: TextDecoration.lineThrough, decorationColor: fg));
      case Look.hidden:
        final over = TextStyle(backgroundColor: fg.withValues(alpha: _shown ? .1 : .2));
        if (_shown) return within(over);
        final tap = TapGestureRecognizer()..onTap = () => setState(() {
          _shown = true;
          _build();
        });
        _taps.add(tap);
        // The real text is not even laid out until it is asked for.
        return TextSpan(text: ' ${'•' * p.text.length.clamp(4, 12)} ', semanticsLabel: 'Hidden text', recognizer: tap, style: over);
    }
  }

  void _build() {
    for (final r in _taps) {
      r.dispose();
    }
    _taps.clear();
    _names = namesPattern(widget.named.keys);
    var s = widget.text;
    _long = s.length > _fold + 200 || '\n'.allMatches(s).length > _lines + 6;
    if (_long && !_open) {
      var end = s.length > _fold ? _fold : s.length;
      for (var i = 0, n = 0; i < end; i++) {
        if (s.codeUnitAt(i) == 10 && ++n == _lines) end = i;
      }
      final space = s.lastIndexOf(' ', end - 1 < 0 ? 0 : end - 1);
      if (end < s.length && space > end - 60) end = space;
      s = '${s.substring(0, cutAt(s, end))}…';
    }
    _span = TextSpan(style: widget.style, children: [for (final p in piecesOf(s)) _make(p)]);
  }

  @override
  void initState() {
    super.initState();
    _build();
  }

  @override
  void didUpdateWidget(Words old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _shown = false;
    if (old.text != widget.text || old.style != widget.style) _build();
  }

  @override
  void dispose() {
    for (final r in _taps) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_long
      ? Text.rich(_span)
      : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text.rich(_span),
          InkWell(
            onTap: () => setState(() {
              _open = !_open;
              _build();
            }),
            child: Padding(
              padding: const EdgeInsets.only(top: s8, bottom: s2),
              child: Text(_open ? 'Show less' : 'Show more', style: widget.style.copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
        ]);
}
