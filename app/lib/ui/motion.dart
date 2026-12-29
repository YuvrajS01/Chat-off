import 'dart:math';

import 'package:flutter/widgets.dart';

/// How things move here. All of it is worked out as springs: they set off
/// gently, are quick in the middle and come to rest without a visible stop.

/// Something that only shows up or goes away.
const swift = Duration(milliseconds: 180);

/// Something that changes its place or its size.
const steady = Duration(milliseconds: 340);

/// Menus and sheets, which are `springy`.
const easy = Duration(milliseconds: 440);

/// Something that bounces, and needs the time to.
const bouncy = Duration(milliseconds: 520);

/// Comes to rest exactly where it should. For pages and all that is large.
const Curve glide = _Glide();

/// Goes a few pixels too far and settles. For menus, notes and messages.
const Curve springy = _Bounce(.7, 12);

/// Bounces like a ball of rubber. For buttons, icons and other small things.
const Curve lively = _Bounce(.45, 13);

/// For what is let go of, and may be caught again on its way.
final release = SpringDescription.withDampingRatio(mass: 1, stiffness: 340, ratio: .55);

Duration timeOf(BuildContext c, Duration d) => MediaQuery.disableAnimationsOf(c) ? Duration.zero : d;

class _Glide extends Curve {
  const _Glide();
  static double _at(double t) => 1 - (1 + 9 * t) * exp(-9 * t);
  @override
  double transformInternal(double t) => _at(t) / _at(1);
}

class _Bounce extends Curve {
  const _Bounce(this.ratio, this.speed);

  /// How soon it calms down, and how quick it is.
  final double ratio, speed;
  @override
  double transformInternal(double t) {
    final turn = speed * sqrt(1 - ratio * ratio);
    return 1 - exp(-ratio * speed * t) * (cos(turn * t) + ratio * speed / turn * sin(turn * t)) * (1 - t * t * t);
  }
}
