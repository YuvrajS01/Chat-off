import 'dart:math';
import 'dart:typed_data';

import 'aside.dart';

/// The sounds of a call. They are worked out here instead of being files, so
/// they are the same everywhere and weigh nothing.
enum Tones {
  // Three notes run through all of them, one for each part of the name:
  // G, C and E. Up is hello, down is goodbye.

  /// While their phone is being looked for. A quiet pulse, not a promise.
  seek(2.4, [(0, 392, .2), (.18, 392, .13)], loop: true),

  /// Their phone rings. A question asked three times, a little differently,
  /// with room to breathe after each.
  dial(12, [
    (0, 392, .5), (.18, 523.3, .55), (.36, 659.3, .6), (.36, 261.6, .2), (1.08, 587.3, .34), (1.26, 523.3, .3), //
    (4, 440, .5), (4.18, 523.3, .55), (4.36, 698.5, .6), (4.36, 349.2, .2), (5.08, 659.3, .34), (5.26, 587.3, .3),
    (8, 392, .5), (8.18, 493.9, .55), (8.36, 587.3, .6), (8.36, 293.7, .2), (9.08, 659.3, .34), (9.26, 587.3, .3),
  ], loop: true),

  /// Someone calls. A small song: it sets out, wanders off and comes home,
  /// then rests before it starts over. Phones play it from a file, see
  /// tool/ringtone.dart.
  ring(13.6, [
    (0, 784, .8), (.16, 1046.5, .85), (.32, 1318.5, .9), (.64, 1046.5, .7), (0, 261.6, .5), (.64, 392, .4), //
    (1.6, 784, .8), (1.76, 1046.5, .85), (1.92, 1568, .9), (2.24, 1318.5, .75), (1.6, 349.2, .5), (2.24, 392, .4),
    (3.2, 880, .8), (3.36, 1046.5, .85), (3.52, 1318.5, .9), (3.84, 1174.7, .75), (4.16, 1046.5, .65), (3.2, 220, .5), (3.84, 329.6, .4),
    (4.8, 784, .8), (4.96, 987.8, .85), (5.12, 1174.7, .9), (5.6, 987.8, .65), (4.8, 196, .5), (5.44, 293.7, .4),
    (6.4, 1046.5, .8), (6.56, 1318.5, .85), (6.72, 1568, .9), (7.04, 1318.5, .7), (6.4, 261.6, .5), (7.04, 392, .4),
    (8, 880, .8), (8.16, 1046.5, .85), (8.32, 1396.9, .9), (8.64, 1318.5, .75), (8.96, 1046.5, .65), (8, 174.6, .5), (8.64, 349.2, .4),
    (9.6, 1174.7, .8), (9.76, 1318.5, .8), (9.92, 1174.7, .8), (10.24, 987.8, .7), (9.6, 196, .5), (10.24, 392, .4),
    (11.2, 1046.5, .75), (11.2, 659.3, .25), (11.2, 261.6, .35), (11.52, 784, .55), (11.84, 1046.5, .5),
  ], loop: true),

  /// Someone else calls while we talk. Quiet, as it is right at the ear.
  wait(4, [(0, 784, .28), (.16, 1046.5, .28)], loop: true),
  join(1.1, [(0, 392, .4), (.09, 523.3, .45), (.18, 659.3, .5)]),
  left(.8, [(0, 523.3, .4), (.13, 392, .4)]),
  end(1.2, [(0, 659.3, .42), (.13, 523.3, .42), (.26, 392, .42)]),
  busy(1.35, [(0, 440, .5), (.38, 440, .5), (.76, 440, .5)], flat: .22);

  const Tones(this.seconds, this.notes, {this.loop = false, this.flat = 0});
  final double seconds;

  /// When each begins, how high it is and how loud.
  final List<(double, double, double)> notes;
  final bool loop;

  /// How long a note is held, for those that are not struck.
  final double flat;

  static const rate = 22050;
  static final _made = <Tones, Future<Uint8List>>{};

  /// One channel of 16-bit samples. A long one takes a while to work out, so it
  /// helps to ask for it before it is needed.
  Future<Uint8List> get pcm => _made[this] ??= hasThreads ? apart(_of, index) : _make();
  static Future<Uint8List> _of(int i) => values[i]._make();

  Future<Uint8List> _make() async {
    final n = (seconds * rate).round(), mix = Float64List(n);
    for (final (at, high, loud) in notes) {
      // Lets the page draw in between, where there is only one thread.
      if (!hasThreads) await Future<void>.delayed(Duration.zero);
      // After this long there is nothing left of it to hear.
      final last = min(n, ((at + 2.5) * rate).round());
      for (var i = (at * rate).round(), k = 0; i < last; i++, k++) {
        final t = k / rate, w = 2 * pi * high * t;
        // Struck like a bar of wood over a hollow: the bright part dies away
        // first, and two that are not quite in tune make it warm.
        final v = flat > 0
            ? (t > flat ? 0 : sin(w) * min(1, min(t, flat - t) / .012))
            : ((sin(w) + sin(w * 1.003)) * .5 * exp(-t * 4.6) + sin(w * 2) * .16 * exp(-t * 9) + sin(w * 4) * .14 * exp(-t * 24)) * min(1, t / .005);
        mix[i] += v * loud * (flat > 0 ? .42 : .62);
      }
    }
    // A small room around it.
    if (flat == 0) {
      for (final (late, loud) in const [(.31, .1), (.19, .16), (.083, .2)]) {
        final d = (late * rate).round();
        for (var i = n - 1; i >= d; i--) {
          mix[i] += mix[i - d] * loud;
        }
      }
    }
    // Nothing may still sound at the very end, or a loop would click.
    final fade = min(flat > 0 ? 400 : 2400, n);
    final out = ByteData(n * 2);
    for (var i = 0; i < n; i++) {
      final v = mix[i] * min(1, (n - i) / fade);
      out.setInt16(i * 2, (v.clamp(-1, 1) * 32767).round(), Endian.little);
    }
    return out.buffer.asUint8List();
  }

  /// The same with the header that makes it a file.
  Future<Uint8List> get wav async {
    final d = await pcm, h = ByteData(44);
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
    return (BytesBuilder(copy: false)..add(h.buffer.asUint8List())..add(d)).takeBytes();
  }
}
