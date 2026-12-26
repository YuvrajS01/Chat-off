import 'dart:typed_data';

/// Removes location, camera and editing details from a JPEG, keeping only the
/// rotation needed to show it the right way up. Other formats pass through.
Uint8List stripPhotoMetadata(Uint8List d) {
  if (d.length < 4 || d[0] != 0xff || d[1] != 0xd8) return d;
  final keep = BytesBuilder(copy: false);
  int? turn;
  var i = 2;
  while (i + 4 <= d.length) {
    if (d[i] != 0xff) return d; // not a structure we understand
    final m = d[i + 1];
    if (m == 0xff) {
      i++;
      continue;
    }
    if (m == 0xda) break; // image data starts here
    final n = (d[i + 2] << 8) | d[i + 3];
    if (n < 2 || i + 2 + n > d.length) return d;
    final seg = Uint8List.sublistView(d, i, i + 2 + n);
    if (m == 0xe1) turn ??= _orientation(seg);
    // Keep JFIF, colour profiles and Adobe's colour flag; drop other app data.
    final app = m >= 0xe0 && m <= 0xef;
    if (!(app && m != 0xe0 && m != 0xe2 && m != 0xee) && m != 0xfe) keep.add(seg);
    i += 2 + n;
  }
  return Uint8List.fromList([
    0xff, 0xd8,
    if (turn != null && turn > 1 && turn <= 8) ...[
      0xff, 0xe1, 0, 34, 0x45, 0x78, 0x69, 0x66, 0, 0, // Exif
      0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, turn, 0, 0, 0, 0, 0, 0,
    ],
    ...keep.takeBytes(),
    ...Uint8List.sublistView(d, i),
  ]);
}

int? _orientation(Uint8List s) {
  if (s.length < 18 || s[4] != 0x45 || s[5] != 0x78) return null;
  final b = ByteData.sublistView(s, 10);
  final e = b.getUint8(0) == 0x49 ? Endian.little : Endian.big;
  final o = b.getUint32(4, e);
  if (o + 2 > b.lengthInBytes) return null;
  final n = b.getUint16(o, e);
  for (var k = 0; k < n; k++) {
    final p = o + 2 + k * 12;
    if (p + 12 > b.lengthInBytes) return null;
    if (b.getUint16(p, e) == 0x0112) return b.getUint16(p + 8, e);
  }
  return null;
}
