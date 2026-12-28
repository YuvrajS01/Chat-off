import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/games.dart';
import '../core/models.dart';
import 'effects.dart';
import 'play.dart';
import 'glass.dart';
import 'guess.dart';
import 'theme.dart';
import 'widgets.dart';

BoxDecoration _card(Tone t) => BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.line));

/// Something to play, picked from small pictures. True once it was sent.
Future<bool> openPlay(BuildContext c, Chat chat) async {
  final pick = await popover<Object>(c, width: 324, (c) => _Shelf(games: !chat.isNotes && (chat.group?.members.length ?? 2) > 1));
  if (pick == null || !c.mounted) return false;
  final e = App.i.engine;
  if (pick is Game) {
    final rival = chat.group == null ? chat.id : await _pickRival(c, chat.group!);
    return rival != null && c.mounted && await attempt(c, () => e.startGame(chat.id, pick, rival));
  }
  if (pick == _Extra.word) return newWord(c, chat.id);
  if (pick == _Extra.hands) return attempt(c, () => e.sendHands(chat.id));
  return tryLuck(c, chat, pick as Luck);
}

/// Asks for whatever it needs first. True once it was sent.
Future<bool> tryLuck(BuildContext c, Chat chat, Luck l, {String text = '', List<String> choices = const []}) async {
  if (l == Luck.ball && text.isEmpty) {
    final q = await askText(c, title: 'Ask the ball', hint: 'Will it rain on Sunday?', note: 'It knows everything, and is often wrong.', action: 'Ask', max: 200);
    if (q == null || q.isEmpty) return false;
    text = q;
  }
  if (l == Luck.pick && choices.isEmpty) {
    if (!c.mounted) return false;
    final names = chat.group == null ? '' : [for (final m in chat.group!.members.take(10)) m.name].join('\n');
    final s = await askText(c, title: 'Let luck decide', initial: names, hint: 'Pizza\nNoodles', note: 'Write one choice on each line, up to ten.', action: 'Decide', max: 1000, lines: 6);
    if (s == null) return false;
    choices = [for (final o in s.split('\n')) if (o.trim().isNotEmpty) o.trim()];
  }
  return c.mounted && await attempt(c, () => App.i.engine.tryLuck(chat.id, l, text: text, choices: choices));
}

Future<String?> _pickRival(BuildContext c, GroupState g) => popover<String>(
  c, width: 280, //
  (c) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .6),
    child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(0, 4, 0, 12), children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text('Play against', style: Theme.of(c).textTheme.labelLarge)),
      for (final m in g.members)
        if (m.uid != App.i.engine.uid) ListTile(leading: Avatar(m.name, id: m.uid, size: 34), title: Text(m.name), onTap: () => Navigator.pop(c, m.uid)),
    ]),
  ),
);

class _Shelf extends StatelessWidget {
  const _Shelf({required this.games});
  final bool games;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context), x = Theme.of(context).textTheme;
    final all = <(Object, String, Widget)>[
      if (games) (Game.tic, 'Tic-tac-toe', _toy(_MiniPainter(Game.tic, t))),
      if (games) (Game.four, 'Four in a row', _toy(_MiniPainter(Game.four, t))),
      if (games) (_Extra.word, 'Guess my word', _toy(const _LetterPainter())),
      if (games) (_Extra.hands, 'Rock, paper, scissors', const Center(child: Text('✌️', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 31, height: 1.2)))),
      (Luck.coin, 'Flip a coin', _toy(const _CoinPainter(0))), (Luck.dice, 'Roll dice', _toy(_DiePainter(4, t))), //
      (Luck.pick, 'Pick one', _toy(_MiniPainter(null, t))), (Luck.ball, 'Ask the ball', _toy(const _BallPainter(0))),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(12, isWide(context) ? 10 : 4, 12, 14),
      child: LayoutBuilder(builder: (c, k) {
        final w = (k.maxWidth - 8) / 2;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (v, label, toy) in all)
            SizedBox(
              width: w,
              child: Semantics(
                button: true, label: label, excludeSemantics: true, onTap: () => Navigator.pop(c, v), //
                child: Squish(to: .95, child: Material(
                  color: t.fill.withValues(alpha: .6), borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias, //
                  child: InkWell(
                    onTap: () => Navigator.pop(c, v),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                      child: Row(children: [
                        Spring(on: true, first: true, from: .5, child: SizedBox.square(dimension: 38, child: toy)), const SizedBox(width: 11), //
                        Expanded(child: Text(label, maxLines: 2, style: x.labelMedium!.copyWith(height: 1.25))),
                      ]),
                    ),
                  ),
                )),
              ),
            ),
        ]);
      }),
    );
  }

  static Widget _toy(CustomPainter p) => CustomPaint(size: const Size.square(38), painter: p);
}

/// Played by everyone in the chat at once, so there is nobody to choose.
enum _Extra { word, hands }

/// A few letters as the guessing game shows them.
class _LetterPainter extends CustomPainter {
  const _LetterPainter();
  @override
  void paint(Canvas c, Size s) {
    final k = s.width, d = k * .46;
    for (final (i, (color, round)) in const [(0xFF2E7D4F, .26), (0xFFB45309, .5), (0xFF71717A, .26), (0xFF2E7D4F, .26)].indexed) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH((i % 2) * k * .54, (i ~/ 2) * k * .54, d, d), Radius.circular(d * round)), Paint()..color = Color(color));
    }
  }

  @override
  bool shouldRepaint(_LetterPainter o) => false;
}

/// A game in the chat. The pieces are the players themselves.
class GameCard extends StatefulWidget {
  const GameCard(this.m, {super.key, required this.width, required this.names, required this.canPlay});
  final Msg m;
  final double width;
  final Map<String, String> names;
  final bool canPlay;
  @override
  State<GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<GameCard> {
  /// The square of a move made while looking.
  int? _new;

  @override
  void didUpdateWidget(GameCard old) {
    super.didUpdateWidget(old);
    final b = widget.m.board, was = old.m.board;
    if (b == null || was == null || widget.m.id != old.m.id || b.moves <= was.moves) return;
    _new = b.last;
    if (widget.m.winner == App.i.engine.uid) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? celebrate(context, 'confetti') : null);
  }

  String _who(String u) => u == App.i.engine.uid ? 'You' : widget.names[u] ?? 'Someone';

  @override
  Widget build(BuildContext context) {
    final m = widget.m, b = m.board!, g = b.game, e = App.i.engine, t = Tone.of(context), x = Theme.of(context).textTheme;
    final me = e.uid, ours = widget.canPlay && m.turn == me, players = [m.rival, m.sender], inIt = players.contains(me), other = m.sender == me ? m.rival : m.sender;
    final state = m.winner != null ? (m.winner == me ? 'You won' : '${_who(m.winner!)} won') : b.over ? 'A draw' : m.turn == me ? 'Your turn' : '${_who(m.turn!)} to play';
    final inner = min(widget.width - 28, g.drop ? 300.0 : 228.0), gap = g.drop ? 3.0 : 6.0, side = (inner - (g.drop ? 12 : 0) - gap * (g.cols - 1)) / g.cols;

    void play(int place) {
      HapticFeedback.lightImpact();
      attempt(context, () => e.move(m.id, place));
    }

    Widget piece(int at) {
      final who = players[b.cells[at]!], won = b.won.contains(at);
      return _Land(
        key: ValueKey('p$at'), on: at == _new, fall: g.drop ? (at ~/ g.cols + 1) * (side + gap) : 0, //
        child: Container(
          width: side, height: side, padding: EdgeInsets.all(won ? 2.5 : 2), //
          decoration: BoxDecoration(shape: BoxShape.circle, color: t.raised, border: Border.all(color: won ? t.signal : (who == me ? t.ink : t.line), width: won ? 3 : 1.6)),
          child: FittedBox(child: Avatar(who == me ? e.name : widget.names[who] ?? '', id: who, size: 40)),
        ),
      );
    }

    Widget cell(int at) => Container(
      width: side, height: side, alignment: Alignment.center, //
      decoration: g.drop ? BoxDecoration(shape: BoxShape.circle, color: t.raised) : BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(10)),
      child: b.cells[at] == null ? null : g.drop ? piece(at) : Padding(padding: const EdgeInsets.all(6), child: FittedBox(child: piece(at))),
    );
    String held(int at) => b.cells[at] == null ? 'empty' : _who(players[b.cells[at]!]);

    Widget press(int place, String label, Widget child) {
      final can = ours && b.land(place) != null;
      return Semantics(
        container: true, button: can, label: label, excludeSemantics: true, onTap: can ? () => play(place) : null, //
        child: MouseRegion(cursor: can ? SystemMouseCursors.click : MouseCursor.defer, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: can ? () => play(place) : null, child: child)),
      );
    }

    final board = g.drop
        ? Container(
            padding: const EdgeInsets.all(6), //
            decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < g.cols; i++) ...[
                if (i > 0) SizedBox(width: gap),
                press(
                  i, 'Column ${i + 1}, from the bottom: ${[for (var j = g.rows - 1; j >= 0; j--) if (b.cells[j * g.cols + i] != null) held(j * g.cols + i)].join(', ')}', //
                  Column(children: [for (var j = 0; j < g.rows; j++) Padding(padding: EdgeInsets.only(top: j > 0 ? gap : 0), child: cell(j * g.cols + i))]),
                ),
              ],
            ]),
          )
        : Column(mainAxisSize: MainAxisSize.min, children: [
            for (var j = 0; j < g.rows; j++)
              Padding(
                padding: EdgeInsets.only(top: j > 0 ? gap : 0),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < g.cols; i++) ...[if (i > 0) SizedBox(width: gap), press(j * g.cols + i, 'Row ${j + 1}, column ${i + 1}, ${held(j * g.cols + i)}', cell(j * g.cols + i))],
                ]),
              ),
          ]);

    return Container(
      width: widget.width, padding: const EdgeInsets.all(14), decoration: _card(t), //
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.label, style: x.titleMedium), const SizedBox(height: 3), //
              Semantics(liveRegion: true, child: Text(state, style: x.labelSmall!.copyWith(color: m.turn == me || m.winner == me ? t.signal : t.quiet, fontWeight: FontWeight.w500))),
            ]),
          ),
          for (final u in players)
            AnimatedOpacity(
              opacity: b.over ? (m.winner == null || m.winner == u ? 1 : .4) : (m.turn == u ? 1 : .4), duration: const Duration(milliseconds: 180), //
              child: Padding(padding: const EdgeInsets.only(left: 6), child: Spring(on: m.winner == u || m.turn == u, from: .75, child: Avatar(u == me ? e.name : widget.names[u] ?? '', id: u, size: 28))),
            ),
        ]),
        const SizedBox(height: 14),
        board,
        if (b.over && inIt && widget.canPlay)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: SizedBox(width: double.infinity, child: OutlinedButton(onPressed: () => attempt(context, () => e.startGame(m.chat, g, other)), child: const Text('Play again'))),
          ),
      ]),
    );
  }
}

/// A piece arriving: falls into place, or pops up when there is nowhere to
/// fall from.
class _Land extends StatefulWidget {
  const _Land({super.key, required this.on, required this.fall, required this.child});
  final bool on;
  final double fall;
  final Widget child;
  @override
  State<_Land> createState() => _LandState();
}

class _LandState extends State<_Land> with SingleTickerProviderStateMixin {
  AnimationController? _a;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_a != null || !widget.on || MediaQuery.disableAnimationsOf(context)) return;
    _a = AnimationController(vsync: this, duration: Duration(milliseconds: widget.fall > 0 ? 520 : 480));
    unawaited(_a!.forward());
  }

  @override
  void dispose() {
    _a?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _a == null
      ? widget.child
      : AnimatedBuilder(
          animation: _a!,
          builder: (_, child) => widget.fall > 0
              ? Transform.translate(offset: Offset(0, -widget.fall * (1 - Curves.bounceOut.transform(_a!.value))), child: child)
              : Transform.scale(scale: Curves.elasticOut.transform(_a!.value), child: child),
          child: widget.child,
        );
}

/// How chance decided. Plays out once when it has just been sent.
class LuckCard extends StatefulWidget {
  const LuckCard(this.m, {super.key, required this.width, required this.fresh, required this.onAgain});
  final Msg m;
  final double width;
  final bool fresh;

  /// Null when it is not the newest message, or nothing can be written here.
  final VoidCallback? onAgain;
  @override
  State<LuckCard> createState() => _LuckCardState();
}

class _LuckCardState extends State<LuckCard> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500), value: 1);
  bool _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_begun && widget.fresh && !MediaQuery.disableAnimationsOf(context)) unawaited(_a.forward(from: 0).then((_) => HapticFeedback.mediumImpact()));
    _begun = true;
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m, t = Tone.of(context), x = Theme.of(context).textTheme, l = m.luck!;
    return Semantics(
      container: true, label: '${m.summary}. ${m.outcome}', //
      child: Container(
        width: widget.width, padding: const EdgeInsets.fromLTRB(14, 14, 14, 14), decoration: _card(t), //
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ExcludeSemantics(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (m.text.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(m.text, textAlign: TextAlign.center, style: x.titleMedium)),
              RepaintBoundary(child: AnimatedBuilder(animation: _a, builder: (_, _) => _toy(l, m, t, x))),
              if (l != Luck.pick)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FadeTransition(
                    opacity: CurvedAnimation(parent: _a, curve: const Interval(.8, 1)),
                    child: Text(l == Luck.dice ? '${m.rolled[0] + m.rolled[1] + 2}' : m.outcome, textAlign: TextAlign.center, style: x.titleLarge),
                  ),
                ),
            ]),
          ),
          if (widget.onAgain != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SizedBox(width: double.infinity, child: OutlinedButton(onPressed: widget.onAgain, child: Text(switch (l) { Luck.coin => 'Flip again', Luck.dice => 'Roll again', Luck.pick => 'Pick again', Luck.ball => 'Ask something else' }))),
            ),
        ]),
      ),
    );
  }

  Widget _toy(Luck l, Msg m, Tone t, TextTheme x) {
    final v = _a.value, out = Curves.easeOutCubic.transform(v);
    switch (l) {
      case Luck.coin:
        // Half turns, ending on the right side.
        final turn = (10 + m.rolled[0]) * out, up = sin(min(1.0, v / .8) * pi);
        return SizedBox(
          height: 96,
          child: Transform(
            alignment: Alignment.center, transform: Matrix4.identity()..translateByDouble(0, -14 * up, 0, 1)..scaleByDouble(1 + .12 * up, max(.04, cos(turn * pi).abs()), 1, 1), //
            child: CustomPaint(size: const Size.square(84), painter: _CoinPainter(turn.round() % 2)),
          ),
        );
      case Luck.dice:
        return SizedBox(
          height: 84,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final (i, n) in m.rolled.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: Transform.translate(
                  offset: Offset((i == 0 ? -1 : 1) * 50 * (1 - out), -18 * (sin(v * pi * 3) * (1 - v)).abs()),
                  child: Transform.rotate(
                    angle: (i == 0 ? -.09 : .07) + (i == 0 ? -1 : 1) * (1 - out) * 7,
                    // Other sides show while it rolls.
                    child: CustomPaint(size: const Size.square(58), painter: _DiePainter(v > .72 ? n : (n + 1 + (out * 14).floor() * (i + 1)) % 6, t)),
                  ),
                ),
              ),
          ]),
        );
      case Luck.ball:
        final wobble = sin(v * pi * 10) * (1 - v);
        return Transform.translate(offset: Offset(wobble * 12, 0), child: Transform.rotate(angle: wobble * .25, child: CustomPaint(size: const Size.square(88), painter: _BallPainter(v < .8 ? 1 : 0))));
      case Luck.pick:
        // Runs down the list, slower and slower, and stops on the right one.
        final n = m.choices.length, at = (out * (n * 3 + m.rolled[0])).round() % n, done = v == 1;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, s) in m.choices.indexed)
            Container(
              margin: EdgeInsets.only(top: i > 0 ? 4 : 0), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), //
              decoration: BoxDecoration(color: i != at ? t.fill.withValues(alpha: .5) : (done ? t.main : t.signal.withValues(alpha: .22)), borderRadius: BorderRadius.circular(9)),
              child: Row(children: [
                Expanded(child: Text(s, style: x.bodyMedium!.copyWith(color: done ? (i == at ? t.onMain : t.quiet) : t.ink, fontWeight: i == at && done ? FontWeight.w600 : null))),
                if (i == at && done) Icon(LucideIcons.check, size: 16, color: t.onMain),
              ]),
            ),
        ]);
    }
  }
}

/// Gold, with a face on one side and a tail on the other.
class _CoinPainter extends CustomPainter {
  const _CoinPainter(this.side);
  final int side;
  @override
  void paint(Canvas c, Size s) {
    const gold = Color(0xFFF2B632), rim = Color(0xFFCB8F13), dark = Color(0xFF6B4700);
    final k = s.width, m = Offset(k / 2, k / 2);
    c
      ..drawCircle(m, k / 2, Paint()..color = rim)
      ..drawCircle(m, k * .43, Paint()..color = gold);
    if (side == 0) return const FacePainter.of((eyes: 3, mouth: 1, blush: true, extra: Extra.none, side: 0, tilt: 0), dark, gold).paint(c, s);
    final line = Paint()
      ..color = dark
      ..style = PaintingStyle.stroke
      ..strokeWidth = k * .06
      ..strokeCap = StrokeCap.round;
    // A curly one.
    final tail = Path()..moveTo(k * .26, k * .66);
    for (var a = 0.0; a <= 1; a += .02) {
      final r = k * .2 * (1 - a * .82), w = pi * .78 - a * pi * 3.4;
      tail.lineTo(k * .55 + cos(w) * r, k * .47 + sin(w) * r);
    }
    c.drawPath(tail, line..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_CoinPainter o) => o.side != side;
}

class _DiePainter extends CustomPainter {
  const _DiePainter(this.n, this.t);

  /// One less than what it shows.
  final int n;
  final Tone t;
  static const _pips = [[4], [2, 6], [2, 4, 6], [0, 2, 6, 8], [0, 2, 4, 6, 8], [0, 2, 3, 5, 6, 8]];
  @override
  void paint(Canvas c, Size s) {
    final k = s.width, box = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(k * .24));
    c
      ..drawRRect(box, Paint()..color = t.main)
      ..drawRRect(box.deflate(.5), Paint()..color = t.onMain.withValues(alpha: .18)..style = PaintingStyle.stroke);
    for (final p in _pips[n]) {
      c.drawCircle(Offset(k * (.26 + .24 * (p % 3)), k * (.26 + .24 * (p ~/ 3))), k * .078, Paint()..color = t.onMain);
    }
  }

  @override
  bool shouldRepaint(_DiePainter o) => o.n != n || o.t != t;
}

/// A black ball with a face in its window. Thinks first, then knows.
class _BallPainter extends CustomPainter {
  const _BallPainter(this.mood);
  final int mood;
  @override
  void paint(Canvas c, Size s) {
    const ink = Color(0xFF17171C), pale = Color(0xFFF4F4F5);
    final k = s.width, d = k * .62;
    c
      ..drawCircle(Offset(k / 2, k / 2), k / 2, Paint()..color = ink)
      ..drawCircle(Offset(k / 2, k / 2), k / 2 - .7, Paint()..color = const Color(0x33FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 1.4)
      ..drawArc(Rect.fromCircle(center: Offset(k / 2, k / 2), radius: k * .42), pi * 1.12, pi * .22, false, Paint()..color = const Color(0x59FFFFFF)..style = PaintingStyle.stroke..strokeWidth = k * .035..strokeCap = StrokeCap.round)
      ..drawCircle(Offset(k / 2, k / 2), d / 2, Paint()..color = pale)
      ..save()
      ..translate((k - d) / 2, (k - d) / 2);
    FacePainter.of((eyes: mood == 1 ? 2 : 4, mouth: mood == 1 ? 3 : 4, blush: false, extra: Extra.none, side: 0, tilt: 0), ink, pale).paint(c, Size(d, d));
    c.restore();
  }

  @override
  bool shouldRepaint(_BallPainter o) => o.mood != mood;
}

/// Small pictures of the two games, and of a choice when there is none.
class _MiniPainter extends CustomPainter {
  const _MiniPainter(this.game, this.t);
  final Game? game;
  final Tone t;
  @override
  void paint(Canvas c, Size s) {
    final k = s.width, one = Paint()..color = t.signal, two = Paint()..color = t.ink, none = Paint()..color = t.line;
    if (game == null) {
      for (var i = 0; i < 3; i++) {
        final on = i == 1, r = Rect.fromLTWH(on ? 0 : k * .08, k * (.08 + i * .31), on ? k : k * .84, k * .22);
        c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(k * .08)), on ? one : none);
      }
      return;
    }
    final n = game == Game.tic ? 3 : 4, g = k * .07, d = (k - g * (n - 1)) / n;
    final cells = game == Game.tic ? const [1, 0, 2, 0, 1, 2, 0, 0, 1] : const [0, 0, 0, 1, 0, 0, 1, 2, 0, 1, 2, 2, 1, 2, 1, 2];
    for (final (i, v) in cells.indexed) {
      c.drawCircle(Offset((i % n) * (d + g) + d / 2, (i ~/ n) * (d + g) + d / 2), d / 2, v == 0 ? none : (v == 1 ? one : two));
    }
  }

  @override
  bool shouldRepaint(_MiniPainter o) => o.game != game || o.t != t;
}
