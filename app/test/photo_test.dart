import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tacitly/core/photo.dart';

void main() {
  test('strips location but keeps rotation and pixels', () {
    List<int> seg(int m, List<int> d) => [0xff, m, (d.length + 2) >> 8, (d.length + 2) & 255, ...d];
    // Little-endian Exif: orientation 6, plus a stand-in for GPS text.
    final exif = [
      ...'Exif'.codeUnits, 0, 0, 0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0,
      0x12, 1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0, ...'GPS-HERE'.codeUnits, //
    ];
    final scan = [0xff, 0xda, 0, 2, 1, 2, 3, 0xff, 0xd9];
    final jpg = Uint8List.fromList([0xff, 0xd8, ...seg(0xe0, [1]), ...seg(0xe1, exif), ...seg(0xed, 'IPTC'.codeUnits), ...seg(0xfe, 'note'.codeUnits), ...seg(0xdb, [9]), ...scan]);
    final out = stripPhotoMetadata(jpg);
    final s = String.fromCharCodes(out);
    for (final w in ['GPS-HERE', 'IPTC', 'note']) {
      expect(s.contains(w), isFalse, reason: w);
    }
    expect(out.sublist(out.length - scan.length), scan);
    expect(out[2 + 2 + 2 + 6 + 8 + 2 + 8 + 1], 6, reason: 'orientation');
    expect(stripPhotoMetadata(out), out, reason: 'stable');
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1]);
    expect(stripPhotoMetadata(png), png);
  });
}
