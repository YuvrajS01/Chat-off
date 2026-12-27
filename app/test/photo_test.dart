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
    final out = stripPhotoMetadata(Uint8List.fromList([...jpg, ...'ftypmp42 GPS-HERE'.codeUnits]))!;
    final s = String.fromCharCodes(out);
    for (final w in ['GPS-HERE', 'IPTC', 'note']) {
      expect(s.contains(w), isFalse, reason: w);
    }
    expect(out.sublist(out.length - scan.length), scan);
    expect(out[2 + 2 + 2 + 6 + 8 + 2 + 8 + 1], 6, reason: 'orientation');
    expect(stripPhotoMetadata(out), out, reason: 'stable');
    // Several scans, as in progressive pictures, are all kept.
    final more = Uint8List.fromList([...jpg.sublist(0, jpg.length - 2), ...seg(0xc4, [7]), ...scan]);
    expect(stripPhotoMetadata(more)!.length, out.length + scan.length - 2 + 5);
    expect(stripPhotoMetadata(Uint8List.fromList('....ftypheic GPS'.codeUnits)), isNull, reason: 'unknown formats are redrawn');
  });

  test('png and webp lose their text and camera details', () {
    List<int> be(int n) => [n >> 24, n >> 16 & 255, n >> 8 & 255, n & 255];
    List<int> png(String k, String v) => [...be(v.length), ...k.codeUnits, ...v.codeUnits, 0, 0, 0, 0];
    final p = stripPhotoMetadata(Uint8List.fromList([0x89, ...'PNG\r\n\x1a\n'.codeUnits, ...png('IHDR', 'head'), ...png('eXIf', 'GPS'), ...png('tEXt', 'GPS'), ...png('IDAT', 'pix'), ...png('IEND', ''), ...'GPS'.codeUnits]))!;
    final ps = String.fromCharCodes(p);
    expect([ps.contains('GPS'), ps.contains('head'), ps.contains('pix')], [false, true, true]);

    List<int> le(int n) => be(n).reversed.toList();
    List<int> riff(String k, List<int> v) => [...k.codeUnits, ...le(v.length), ...v, if (v.length.isOdd) 0];
    final parts = ['WEBP'.codeUnits, riff('VP8X', [0x0c, 0, 0, 0, 1, 0, 0, 1, 0, 0]), riff('VP8 ', [1, 2, 3]), riff('EXIF', 'GPS'.codeUnits), riff('XMP ', 'GPS'.codeUnits)].expand((x) => x).toList();
    final w = stripPhotoMetadata(Uint8List.fromList([...'RIFF'.codeUnits, ...le(parts.length), ...parts]))!;
    expect(String.fromCharCodes(w).contains('GPS'), isFalse);
    expect([w[20], ByteData.sublistView(w).getUint32(4, Endian.little)], [0, w.length - 8]);
  });

  test('reads the size without opening the picture', () {
    final png = Uint8List(40)..setAll(0, [0x89, 0x50, 0x4e, 0x47]);
    ByteData.sublistView(png)
      ..setUint32(16, 30000)
      ..setUint32(20, 20000);
    expect(photoPixels(png), 600000000);
    final jpg = Uint8List(60)..setAll(0, [0xff, 0xd8, 0xff, 0xe0, 0, 4, 1, 1, 0xff, 0xc2, 0, 11, 8, 0x0f, 0xa0, 0x17, 0x70]);
    expect(photoPixels(jpg), 4000 * 6000);
    expect(photoPixels(Uint8List(3)), 0);
    // A mark that has no length makes some readers skip ahead and others not.
    final small = [0xff, 0xc0, 0, 17, 8, 0, 16, 0, 16, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1];
    for (final odd in [0x01, 0xd0, 0xd7, 0xd8, 0xd9, 0xda]) {
      expect(photoPixels(Uint8List.fromList([0xff, 0xd8, 0xff, odd, 0, 4, 1, 1, ...small, ...List.filled(20, 0)])), 0, reason: '$odd');
    }
    expect(photoPixels(Uint8List.fromList([0xff, 0xd8, 0xff, 0xff, ...small, ...List.filled(20, 0)])), 256);
  });

  test('reads the size of every kind of webp', () {
    Uint8List webp(String kind, List<int> head) => Uint8List(40)
      ..setAll(0, 'RIFF'.codeUnits)
      ..setAll(8, 'WEBP$kind'.codeUnits)
      ..setAll(20, head);
    // 16383 a side, each hidden in a handful of bytes.
    expect(photoPixels(webp('VP8L', [0x2f, 0xfe, 0xbf, 0xff, 0x0f])), 16383 * 16383);
    expect(photoPixels(webp('VP8 ', [0, 0, 0, 0x9d, 1, 0x2a, 0xff, 0x3f, 0xff, 0x3f])), 16383 * 16383);
    expect(photoPixels(Uint8List(40)..setAll(0, 'BM'.codeUnits)), 0);
  });
}
