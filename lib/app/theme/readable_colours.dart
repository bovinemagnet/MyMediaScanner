// Author: Paul Snow

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme_extensions.dart';

/// The WCAG minimum contrast for small text.
const _smallText = 4.5;

/// [status] made dark or light enough to read as small text, keeping its hue.
/// Also right for icons and dots, which need less.
///
/// The colours that mark a status suit large areas, but most are too faint
/// for text in at least one theme. Measured on a label tinted with [status] at
/// 15% over `surfaceContainerHigh`, the hardest background these are shown on.
Color statusTextColour(BuildContext context, Color status) {
  final colors = Theme.of(context).colorScheme;
  return _readable(
    status,
    against: Color.alphaBlend(
      status.withValues(alpha: 0.15),
      colors.surfaceContainerHigh,
    ),
    lighten: colors.brightness == Brightness.dark,
  );
}

/// The theme's accent for text and icons, on any of its surfaces or on a label
/// tinted with the accent.
Color accentTextColour(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<AppDesignExtension>()?.accentText ??
      theme.colorScheme.primary;
}

/// Black or white, whichever is easier to read on [fill]. For labels and charts
/// filled with a colour that tells them apart, and so must not change.
Color textColourOn(Color fill) =>
    _contrast(Colors.black, fill) > _contrast(Colors.white, fill)
        ? Colors.black
        : Colors.white;

/// [colour] with just enough of its lightness changed to stand out from
/// [against].
Color _readable(Color colour, {required Color against, required bool lighten}) {
  final step = lighten ? 0.02 : -0.02;

  var result = HSLColor.fromColor(colour);
  while (_contrast(result.toColor(), against) < _smallText &&
      result.lightness > 0 &&
      result.lightness < 1) {
    result = result.withLightness((result.lightness + step).clamp(0.0, 1.0));
  }
  return result.toColor();
}

/// The WCAG contrast ratio of two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
