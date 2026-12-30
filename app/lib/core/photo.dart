import 'dart:typed_data';

/// Removes location, camera and editing details from a picture, keeping only
/// the rotation needed to show a JPEG the right way up.
///
/// Null when the format is not one we know how to clean. The caller must then
/// redraw the picture, because sending it as it is could give away a location.
Uint8List? stripPhotoMetadata(Uint8List d) {
  bool at(int i, String s) => i + s.length <= d.length && String.fromCharCodes(d, i, i + s.length) == s;
  if (d.length > 4 && d[0] == 0xff && d[1] == 0xd8) return _jpeg(d);
  if (d.length > 8 && d[0] == 0x89 && at(1, 'PNG\r\n')) return _png(d);
  if (at(0, 'RIFF') && at(8, 'WEBP')) return _webp(d);
  if (at(0, 'GIF8')) return d; // Has no place for camera details.
  return null;
}

/// What kind of picture this is, by its first bytes and not by what it is said
/// to be. Null when it is none we know.
String? pictureKind(Uint8List d) {
  bool at(int i, String s) => i + s.length <= d.length && String.fromCharCodes(d, i, i + s.length) == s;
  if (d.length < 12) return null;
  if (d[0] == 0xff && d[1] == 0xd8) return 'image/jpeg';
  if (d[0] == 0x89 && at(1, 'PNG')) return 'image/png';
  if (at(0, 'GIF8')) return 'image/gif';
  return at(0, 'RIFF') && at(8, 'WEBP') ? 'image/webp' : null;
}

/// How many pixels a picture says it has, read from its header without opening
/// it. Zero when that is not clear.
int photoPixels(Uint8List d) {
  final b = ByteData.sublistView(d);
  if (d.length < 30) return 0;
  if (d[0] == 0x89) return b.getUint32(16) * b.getUint32(20);
  if (d[0] == 0x47) return b.getUint16(6, Endian.little) * b.getUint16(8, Endian.little);
  if (d[0] == 0x52) {
    return switch (String.fromCharCodes(d, 12, 16)) {
      'VP8X' => ((d[24] | d[25] << 8 | d[26] << 16) + 1) * ((d[27] | d[28] << 8 | d[29] << 16) + 1),
      'VP8 ' => (b.getUint16(26, Endian.little) & 0x3fff) * (b.getUint16(28, Endian.little) & 0x3fff),
      'VP8L' => ((b.getUint32(21, Endian.little) & 0x3fff) + 1) * ((b.getUint32(21, Endian.little) >> 14 & 0x3fff) + 1),
      _ => 0,
    };
  }
  if (d[0] != 0xff) return 0;
  for (var i = 2; i + 9 < d.length && d[i] == 0xff;) {
    final m = d[i + 1];
    if (m == 0xff) {
      i++;
      continue;
    }
    // Marks without a length, or pixels before a size. No camera writes these
    // here, but they could make a decoder read another size than we do.
    if (m < 0xc0 || m >= 0xd0 && m <= 0xda || b.getUint16(i + 2) < 2) return 0;
    if (m >= 0xc0 && m <= 0xcf && m != 0xc4 && m != 0xc8 && m != 0xcc) return b.getUint16(i + 5) * b.getUint16(i + 7);
    i += 2 + b.getUint16(i + 2);
  }
  return 0;
}

Uint8List? _jpeg(Uint8List d) {
  final keep = BytesBuilder(copy: false);
  int? turn;
  var i = 2;
  while (true) {
    if (i + 2 > d.length || d[i] != 0xff) return null;
    final m = d[i + 1];
    if (m == 0xff) {
      i++;
      continue;
    }
    if (m == 0xd9) break; // The end. Phones hide whole videos after it.
    if (i + 4 > d.length) return null;
    final n = (d[i + 2] << 8) | d[i + 3];
    var end = i + 2 + n;
    if (n < 2 || end > d.length) return null;
    if (m == 0xda) {
      // Pixels follow, up to the next marker that is not a restart or an escape.
      while (end + 1 < d.length && !(d[end] == 0xff && d[end + 1] != 0 && (d[end + 1] < 0xd0 || d[end + 1] > 0xd7))) {
        end++;
      }
      if (end + 1 >= d.length) end = d.length; // Cut short, but most of it shows.
    }
    final seg = Uint8List.sublistView(d, i, end);
    if (m == 0xe1) turn ??= _orientation(seg);
    // Keep JFIF, colour profiles and Adobe's colour flag; drop other app data.
    final app = m >= 0xe0 && m <= 0xef;
    final profile = m == 0xe2 && seg.length > 16 && String.fromCharCodes(seg, 4, 15) == 'ICC_PROFILE';
    if (!(app && m != 0xe0 && !profile && m != 0xee) && m != 0xfe) keep.add(seg);
    i = end;
    if (i == d.length) break;
  }
  return Uint8List.fromList([
    0xff, 0xd8,
    if (turn != null && turn > 1 && turn <= 8) ...[
      0xff, 0xe1, 0, 34, 0x45, 0x78, 0x69, 0x66, 0, 0, // Exif
      0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, turn, 0, 0, 0, 0, 0, 0,
    ],
    ...keep.takeBytes(),
    0xff, 0xd9,
  ]);
}

/// Pixels, colours and animation. Text, dates and Exif are not on the list.
const _pngKeep = {
  'IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS', 'gAMA', 'cHRM', 'sRGB', 'iCCP', 'cICP', 'sBIT', 'bKGD', 'pHYs', 'acTL', 'fcTL', 'fdAT', //
};

Uint8List? _png(Uint8List d) {
  final b = ByteData.sublistView(d), out = BytesBuilder(copy: false)..add(Uint8List.sublistView(d, 0, 8));
  for (var i = 8; i + 12 <= d.length;) {
    final end = i + 12 + b.getUint32(i), kind = String.fromCharCodes(d, i + 4, i + 8);
    if (end > d.length) return null;
    if (_pngKeep.contains(kind)) out.add(Uint8List.sublistView(d, i, end));
    if (kind == 'IEND') return out.takeBytes();
    i = end;
  }
  return null;
}

Uint8List? _webp(Uint8List d) {
  final b = ByteData.sublistView(d), out = BytesBuilder()..add(Uint8List.sublistView(d, 0, 12));
  final stop = 8 + b.getUint32(4, Endian.little);
  if (stop > d.length) return null;
  for (var i = 12; i + 8 <= stop;) {
    final n = b.getUint32(i + 4, Endian.little), end = i + 8 + n + (n & 1), kind = String.fromCharCodes(d, i, i + 4);
    if (end > stop) return null;
    if (kind != 'EXIF' && kind != 'XMP ') {
      final c = Uint8List.fromList(Uint8List.sublistView(d, i, end));
      if (kind == 'VP8X' && c.length > 8) c[8] &= ~0x0c; // No longer promises either.
      out.add(c);
    }
    i = end;
  }
  final r = out.takeBytes();
  ByteData.sublistView(r).setUint32(4, r.length - 8, Endian.little);
  return r;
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
