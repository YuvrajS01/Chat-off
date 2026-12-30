import 'dart:convert';

/// This version. A test holds it to pubspec.yaml.
const appVersion = '0.11.0';

/// Where new versions of the Android app come from, for whichever server.
final releases = Uri.parse('https://github.com/YuvrajS01/tacitly/releases');

/// What the newest release says about itself.
final latest = Uri.parse('$releases/latest/download/update.json');

/// The app as a release hands it out, see tool/offer_update.sh.
class Offer {
  const Offer({required this.version, required this.abi, required this.size, required this.sha256, required this.notes});
  final String version, abi, sha256;
  final int size;
  final List<String> notes;

  /// Of this very version, should another one come out meanwhile.
  Uri get file => Uri.parse('$releases/download/v$version/tacitly-$version.apk');

  /// Null for anything that does not look right.
  static Offer? parse(String s) {
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      final o = Offer(
        version: j['version'] as String, abi: j['abi'] as String, size: j['size'] as int, sha256: j['sha256'] as String, //
        notes: [for (final n in ((j['notes'] ?? const []) as List).take(20)) if ('$n'.trim().isNotEmpty) '$n'.trim().length > 200 ? '${'$n'.trim().substring(0, 200)}…' : '$n'.trim()],
      );
      final fine = RegExp(r'^\d{1,4}(\.\d{1,4}){1,3}$').hasMatch(o.version) && RegExp(r'^[0-9a-f]{64}$').hasMatch(o.sha256) && o.size > 0 && o.size <= 200 << 20;
      return fine ? o : null;
    } catch (_) {
      return null;
    }
  }
}

/// Whether [a] comes after [b], number by number.
bool isNewer(String a, String b) {
  final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}
