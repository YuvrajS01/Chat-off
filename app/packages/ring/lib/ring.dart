import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Rings with Android's own look for calls. Taps on its buttons arrive through
/// flutter_local_notifications, as `answer`, `decline` and `say`.
class Ring {
  static const _ch = MethodChannel('tacitly/ring');
  static bool get _here => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// False when that was not possible. [letter] stands in for a missing
  /// [photo]. When [shown] on our own screen already, there is no banner. With [chat] it can be
  /// declined with one of [replies]. It rings with our [own] tune or that of the phone.
  static Future<bool> show({
    required int id, required String name, required String body, required bool video, required String payload, //
    Uint8List? photo, required String letter, required int back, required int front, String? note, String? chat, List<String> replies = const [], bool shown = false, bool own = true,
  }) async {
    if (!_here) return false;
    try {
      return await _ch.invokeMethod<bool>('show', {
            'id': id, 'name': name, 'body': body, 'video': video, 'payload': payload, 'photo': photo, //
            'letter': letter, 'back': back, 'front': front, 'note': note, 'chat': chat, 'replies': replies, 'shown': shown, 'own': own,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Whether a call may light up a locked phone. From version 14 on, Android
  /// may keep that from an app until its owner allows it.
  static Future<bool> mayLightUp() async => !_here || await _ch.invokeMethod<bool>('mayLightUp').catchError((_) => true) != false;

  /// Opens the place in Android's settings where that is allowed.
  static Future<bool> askLightUp() async => _here && await _ch.invokeMethod<bool>('askLightUp').catchError((_) => false) == true;

  static Future<void> stop() async {
    if (_here) await _ch.invokeMethod<void>('stop').catchError((_) {});
  }
}
