import 'dart:math';

double photoHeight(
  double wanted, {
  required double atLeast,
  required double atMost,
}) => min(atMost, max(atLeast, wanted));
