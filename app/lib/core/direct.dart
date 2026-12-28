import 'dart:typed_data';

/// Carries files straight from one phone to another, without the internet. What
/// goes over it is locked already, so it only has to arrive in one piece.
abstract class Direct {
  /// Our addresses in networks other phones may share, such as a home router or
  /// somebody's hotspot.
  Future<List<String>> addresses();

  /// Hands [data] to whoever brings the returned key, for a few minutes.
  Future<({int port, String key})> offer(String id, Uint8List data);

  /// Null when nobody answers there.
  Future<Uint8List?> take(String host, int port, String key, {required int max});

  /// Whether this phone can make a small Wi-Fi network of its own.
  bool get canHost;

  /// Makes one and says how to get in. Null when it does not work.
  Future<({String name, String pass, String host})?> host();
  Future<bool> join(String name, String pass);
  Future<void> leave();
}

/// Whether two IPv4 addresses are likely in the same small network.
bool sameNet(String a, String b) => a != b && a.contains('.') && a.substring(0, a.lastIndexOf('.')) == b.substring(0, b.contains('.') ? b.lastIndexOf('.') : 0);

final _v4 = RegExp(r'^(10|172\.(1[6-9]|2\d|3[01])|192\.168)(\.\d{1,3}){2,3}$');

/// Only private addresses. A message must not make us connect to any computer
/// in the world and so give our own address away.
bool isLocal(Object? s) => s is String && _v4.hasMatch(s) && s.split('.').length == 4 && s.split('.').every((p) => int.parse(p) < 256);
