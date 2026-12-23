import 'package:buff_lisa/widgets/custom_feed/presentation/photo_height.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (wanted, atLeast, atMost, height) in [
    (400.0, 280.0, 500.0, 400.0),
    (100.0, 280.0, 500.0, 280.0),
    (900.0, 280.0, 500.0, 500.0),
    (690.0, 280.0, 393 * 0.54, 393 * 0.54),
  ]) {
    test('a photo of $wanted between $atLeast and $atMost is $height high', () {
      expect(photoHeight(wanted, atLeast: atLeast, atMost: atMost), height);
    });
  }
}
