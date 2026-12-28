/// Guessing a word one of us chose, in a few tries.
const maxTries = 6;

/// What can be chosen: four to six plain letters, so that everyone can type it.
final _word = RegExp(r'^[a-z]{4,6}$');
bool isWord(Object? s) => s is String && _word.hasMatch(s);

/// How close one letter is: not in the word, somewhere else in it, or right.
enum Hit { no, near, yes }

/// Guesses travel as numbers, with the letters as its digits.
int numberOf(String word) => word.codeUnits.fold(0, (n, c) => n * 26 + c - 97);
String wordOf(int n, int length) {
  final out = List.filled(length, 97);
  for (var i = length - 1; i >= 0; i--) {
    out[i] += n % 26;
    n ~/= 26;
  }
  return String.fromCharCodes(out);
}

/// How [guess] compares with [word]. A letter is only near as often as the word
/// still has it.
List<Hit> compare(String guess, String word) {
  final out = List.filled(word.length, Hit.no), left = <int, int>{};
  for (var i = 0; i < word.length; i++) {
    final c = word.codeUnitAt(i);
    guess.codeUnitAt(i) == c ? out[i] = Hit.yes : left[c] = (left[c] ?? 0) + 1;
  }
  for (var i = 0; i < word.length; i++) {
    final c = guess.codeUnitAt(i), n = left[c] ?? 0;
    if (out[i] == Hit.yes || n == 0) continue;
    out[i] = Hit.near;
    left[c] = n - 1;
  }
  return out;
}

/// Someone's guesses, or none when they break the rules: too many, not a word
/// of this length, or going on after finding it.
List<int> cleanGuesses(Object? v, String word) {
  if (v is! List || v.length > maxTries) return const [];
  var most = 1;
  for (var i = 0; i < word.length; i++) {
    most *= 26;
  }
  final right = numberOf(word), out = <int>[];
  for (final n in v) {
    if (n is! int || n < 0 || n >= most || out.contains(right)) return const [];
    out.add(n);
  }
  return out;
}
