// Unit tests for the cover decode-size helper.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/presentation/widgets/cover_decode_width.dart';

void main() {
  int? decode(double width, double height, double dpr) => coverDecodeWidthFor(
      width: width, height: height, devicePixelRatio: dpr);

  test('sizes against the longer side, in physical pixels', () {
    // A 36 × 54 list thumbnail at 2×: 108 px, rounded up to 128.
    expect(decode(36, 54, 2), 128);
    // A 76 px square rip thumbnail at 3×: 228 px, rounded up to 256.
    expect(decode(76, 76, 3), 256);
  });

  test('rounds up to a multiple of 64 so small resizes share a decode', () {
    expect(decode(190, 240, 2), 512);
    expect(decode(200, 250, 2), 512);
    expect(decode(200, 256, 2), 512);
    expect(decode(200, 257, 2), 576);
  });

  test('is full size for an unbounded or empty box', () {
    expect(decode(double.infinity, 100, 2), isNull);
    expect(decode(0, 0, 2), isNull);
  });
}
