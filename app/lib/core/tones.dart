import 'dart:math';
import 'dart:typed_data';

/// The sounds of a call. They are worked out here instead of being files, so
/// they are the same everywhere and weigh nothing.
enum Tones {
  /// While we wait for an answer. Two soft knocks, like the two bubbles of the mark.
  dial(3.2, [(0, 392, .5), (.2, 523.3, .5)], loop: true),

  /// Someone calls. Only in a browser: phones have a ringtone of their own.
  ring(2.6, [(0, 523.3, 1), (.13, 659.3, 1), (.26, 784, 1), (.45, 1046.5, 1), (.9, 784, .8), (1.03, 1046.5, .9)], loop: true),

  /// Someone else calls while we talk. Quiet, as it is right at the ear.
  wait(4, [(0, 880, .3), (.16, 880, .3)], loop: true),
  join(.55, [(0, 523.3, .5), (.11, 784, .55)]),
  left(.6, [(0, 587.3, .45), (.13, 440, .45)]),
  end(.8, [(0, 659.3, .5), (.13, 523.3, .5), (.26, 392, .5)]),
  busy(1.35, [(0, 440, .5), (.38, 440, .5), (.76, 440, .5)], flat: .22);

  const Tones(this.seconds, this.notes, {this.loop = false, this.flat = 0});
  final double seconds;

  /// When each begins, how high it is and how loud.
  final List<(double, double, double)> notes;
  final bool loop;

  /// How long a note is held, for those that are not struck.
  final double flat;

  static const rate = 22050;
  static final _made = <Tones, Uint8List>{};

  /// One channel of 16-bit samples.
  Uint8List get pcm => _made[this] ??= _make();

  Uint8List _make() {
    final n = (seconds * rate).round(), mix = Float64List(n);
    for (final (at, high, loud) in notes) {
      for (var i = (at * rate).round(), k = 0; i < n; i++, k++) {
        final t = k / rate, w = 2 * pi * high * t;
        // Struck like wood: the overtones die away before the note does.
        final v = flat > 0
            ? (t > flat ? 0 : sin(w) * min(1, min(t, flat - t) / .012))
            : (sin(w) * exp(-t * 7) + sin(w * 2) * .28 * exp(-t * 13) + sin(w * 4) * .1 * exp(-t * 26)) * min(1, t / .004);
        mix[i] += v * loud * .42;
      }
    }
    // Nothing may still sound at the very end, or a loop would click.
    final fade = min(400, n);
    final out = ByteData(n * 2);
    for (var i = 0; i < n; i++) {
      final v = mix[i] * min(1, (n - i) / fade);
      out.setInt16(i * 2, (v.clamp(-1, 1) * 32767).round(), Endian.little);
    }
    return out.buffer.asUint8List();
  }

  /// The same with the header that makes it a file.
  Uint8List get wav {
    final d = pcm, h = ByteData(44);
    void word(int at, String s) {
      for (final (i, c) in s.codeUnits.indexed) {
        h.setUint8(at + i, c);
      }
    }

    word(0, 'RIFF');
    h.setUint32(4, 36 + d.length, Endian.little);
    word(8, 'WAVEfmt ');
    h
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    word(36, 'data');
    h.setUint32(40, d.length, Endian.little);
    return Uint8List.fromList([...h.buffer.asUint8List(), ...d]);
  }
}
