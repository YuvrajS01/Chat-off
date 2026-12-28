/// Small games for two, played inside a chat. A game is a message, and each
/// player's moves are a list of numbers beside it, so a lost or repeated
/// delivery can never leave the two boards different.
enum Game {
  tic('Tic-tac-toe', 3, 3, 3, drop: false),
  four('Four in a row', 7, 6, 4, drop: true);

  const Game(this.label, this.cols, this.rows, this.line, {required this.drop});
  final String label;
  final int cols, rows;

  /// How many in a row win.
  final int line;

  /// Pieces fall to the bottom, so a move names a column instead of a square.
  final bool drop;

  int get cells => cols * rows;

  /// A move is a number below this.
  int get places => drop ? cols : cells;
}

/// Where a game stands, worked out from the moves of both players. Player 0
/// begins. Everything after a move that breaks the rules is left out.
class Board {
  Board(this.game, List<int> first, List<int> second) : cells = List.filled(game.cells, null) {
    final by = [first, second];
    while (!over) {
      final mine = by[moves % 2], i = moves ~/ 2, at = i < mine.length ? land(mine[i]) : null;
      if (at == null) break;
      cells[at] = moves % 2;
      last = at;
      moves++;
      _look(at);
    }
  }

  final Game game;
  final List<int?> cells;
  int moves = 0;
  int? winner, last;

  /// The squares that won.
  Set<int> won = const {};

  int get turn => moves % 2;
  bool get over => winner != null || moves == game.cells;

  /// The square a move ends up in, or null when it is not allowed.
  int? land(int place) {
    if (place < 0 || place >= game.places) return null;
    if (!game.drop) return cells[place] == null ? place : null;
    for (var at = place + (game.rows - 1) * game.cols; at >= 0; at -= game.cols) {
      if (cells[at] == null) return at;
    }
    return null;
  }

  void _look(int at) {
    final x = at % game.cols, y = at ~/ game.cols, who = cells[at];
    for (final (dx, dy) in const [(1, 0), (0, 1), (1, 1), (1, -1)]) {
      final run = {at};
      for (final way in const [1, -1]) {
        for (var n = 1; n < game.cols + game.rows; n++) {
          final i = x + dx * n * way, j = y + dy * n * way;
          if (i < 0 || j < 0 || i >= game.cols || j >= game.rows || cells[j * game.cols + i] != who) break;
          run.add(j * game.cols + i);
        }
      }
      if (run.length >= game.line) {
        winner = who;
        won = {...won, ...run};
      }
    }
  }
}

/// Things decided by chance, on the device of whoever asks.
enum Luck {
  coin('Flipped a coin', 2),
  dice('Rolled the dice', 6),
  pick('Let luck decide', 0),
  ball('Asked the ball', 12);

  const Luck(this.did, this.sides);
  final String did;

  /// How many ways it can go. For [pick], as many as there are choices.
  final int sides;
}

const answers = [
  'Yes', 'Definitely', 'Looks like it', 'Without a doubt', 'Ask again after a snack', 'Hard to say', //
  'Maybe tomorrow', 'I would sleep on it', 'Not today', 'No', 'Absolutely not', 'You already know',
];

/// Rock, paper, scissors: a question with three answers, which stay hidden until
/// everyone who reads them has given their own.
const handsGame = 'Rock, paper, scissors', hands = ['Rock', 'Paper', 'Scissors'];

/// Above zero when the hand [a] beats [b], below when it loses.
int beats(int a, int b) => a == b ? 0 : ((a - b) % 3 == 1 ? 1 : -1);

/// What can fly over a chat when a message arrives.
const effects = {'confetti': 'confetti', 'hearts': 'hearts', 'balloons': 'balloons', 'faces': 'faces', 'nudge': 'a nudge'};
