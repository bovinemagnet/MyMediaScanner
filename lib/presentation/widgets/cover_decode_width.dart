// Decode size for cover thumbnails.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';

/// The width, in physical pixels, to decode a cover drawn with
/// [BoxFit.cover] into a box of [width] × [height] logical pixels, for use
/// as `cacheWidth` or `memCacheWidth`.
///
/// Without it a thumbnail keeps the whole source image in memory: a
/// 1000 × 1500 poster is about 6 MB decoded, whatever size it is drawn at.
///
/// Sized against the box's longer side, so a square cover in a portrait
/// box, or a portrait cover in a square box, still fills it sharply. Rounded
/// up to a multiple of 64 so resizing a grid does not decode and cache a
/// fresh copy for every width. Null, meaning full size, when the box is
/// unbounded.
int? coverDecodeWidth(
  BuildContext context, {
  required double width,
  required double height,
}) =>
    coverDecodeWidthFor(
      width: width,
      height: height,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );

/// [coverDecodeWidth] with an explicit [devicePixelRatio].
int? coverDecodeWidthFor({
  required double width,
  required double height,
  required double devicePixelRatio,
}) {
  final side = width > height ? width : height;
  if (!side.isFinite || side <= 0) return null;
  const step = 64;
  final pixels = (side * devicePixelRatio).ceil();
  return ((pixels + step - 1) ~/ step) * step;
}
