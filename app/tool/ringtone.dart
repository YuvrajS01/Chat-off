import 'dart:io';

import 'package:tacitly/core/tones.dart';

/// Writes the ringtone to where Android can play it while the app is closed.
///   dart run tool/ringtone.dart
void main() => File('packages/ring/android/src/main/res/raw/tacitly_ring.wav')
  ..createSync(recursive: true)
  ..writeAsBytesSync(Tones.ring.wav);
