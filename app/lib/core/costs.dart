import 'dart:convert';

import 'checks.dart' show cleanLine;

/// Something one person paid for several.
class Cost {
  const Cost(this.id, this.what, this.cents, this.payer, this.sharers, this.by);

  /// [payer] and [sharers] are places in the list of people; [by] is the account
  /// that wrote it down.
  final String id, what, by;
  final int cents, payer;
  final List<int> sharers;

  /// Money given back, which nobody spent. It is written down without a name.
  bool get back => what.isEmpty;
  String get label => back ? 'Paid back' : what;
}

/// Ten million, in hundredths. Sums of a full list stay exact in a browser too.
const maxCents = 1000000000;

/// A cost in the one spelling we store, or empty when it makes no sense among
/// [people] people.
String cleanCost(Object? s, int people) {
  if (s is! String || s.length > 1500) return '';
  try {
    final v = jsonDecode(s);
    if (v is! List || v.length != 4) return '';
    final what = cleanLine(v[0], 100), cents = v[1], payer = v[2], with_ = v[3];
    if (cents is! int || cents < 1 || cents > maxCents || payer is! int || payer < 0 || payer >= people || with_ is! List || with_.isEmpty || with_.length > people) return '';
    if (with_.any((i) => i is! int || i < 0 || i >= people) || with_.toSet().length != with_.length) return '';
    // Only a payment from one person to another needs no name.
    if (what.isEmpty && (with_.length != 1 || with_[0] == payer)) return '';
    return jsonEncode([what, cents, payer, with_.cast<int>().toList()..sort()]);
  } catch (_) {
    return '';
  }
}

/// What each person is owed, or owes when below zero. Adds up to nothing.
List<int> balances(List<Cost> all, int people) {
  final out = List.filled(people, 0);
  for (final c in all) {
    out[c.payer] += c.cents;
    final each = c.cents ~/ c.sharers.length, left = c.cents % c.sharers.length;
    // The odd cents go to the first ones, so everyone counts the same.
    for (final (i, p) in c.sharers.indexed) {
      out[p] -= each + (i < left ? 1 : 0);
    }
  }
  return out;
}

/// Who pays whom to be even, in few steps.
List<({int from, int to, int cents})> settle(List<int> balances) {
  final left = [...balances], out = <({int from, int to, int cents})>[];
  while (true) {
    var from = 0, to = 0;
    for (var i = 1; i < left.length; i++) {
      if (left[i] < left[from]) from = i;
      if (left[i] > left[to]) to = i;
    }
    if (left.isEmpty || left[from] >= 0 || left[to] <= 0) return out;
    final cents = -left[from] < left[to] ? -left[from] : left[to];
    left[from] += cents;
    left[to] -= cents;
    out.add((from: from, to: to, cents: cents));
  }
}

/// An amount as people write it, with a point or a comma. Null when it is none.
int? centsOf(String s) {
  final t = s.replaceAll(RegExp(r"[\s'’]"), '');
  if (!RegExp(r'^\d[\d.,]*$').hasMatch(t)) return null;
  final m = RegExp(r'^(.*?)[.,](\d{1,2})$').firstMatch(t);
  final whole = (m?[1] ?? t).replaceAll(RegExp('[.,]'), '');
  if (whole.length > 9) return null;
  final cents = int.parse(whole) * 100 + int.parse((m?[2] ?? '0').padRight(m == null ? 1 : 2, '0'));
  return cents < 1 || cents > maxCents ? null : cents;
}

String money(int cents, String unit) {
  final c = cents.abs(), whole = '${c ~/ 100}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ' ');
  final n = c % 100 == 0 ? whole : '$whole.${'${c % 100}'.padLeft(2, '0')}';
  return unit.length > 1 ? '$n $unit' : '$unit$n';
}
