import 'dart:math';

import 'package:flutter/widgets.dart';

/// How things move here. All of it is worked out as springs: they set off
/// gently, are quick in the middle and come to rest without a visible stop.

/// Something that only shows up or goes away.
const swift = Duration(milliseconds: 180);

/// Something that changes its place or its size.
const steady = Duration(milliseconds: 340);

/// Comes to rest exactly where it should.
const Curve glide = _Glide();

/// Goes a touch too far and settles. For small things only.
const Curve lively = _Lively();

/// For what is let go of, and may be caught again on its way.
final release = SpringDescription.withDampingRatio(mass: 1, stiffness: 380, ratio: .95);

Duration timeOf(BuildContext c, Duration d) => MediaQuery.disableAnimationsOf(c) ? Duration.zero : d;

class _Glide extends Curve {
  const _Glide();
  static double _at(double t) => 1 - (1 + 9 * t) * exp(-9 * t);
  @override
  double transformInternal(double t) => _at(t) / _at(1);
}

class _Lively extends Curve {
  const _Lively();
  static const _ratio = .72, _speed = 10.0;
  static final _turn = _speed * sqrt(1 - _ratio * _ratio);
  @override
  double transformInternal(double t) => 1 - exp(-_ratio * _speed * t) * (cos(_turn * t) + _ratio * _speed / _turn * sin(_turn * t)) * (1 - t * t * t);
}
