/// Accent labels can be read in every theme, and are not taken for errors.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';

import '../helpers/app_themes.dart';
import '../helpers/contrast.dart';

void main() {
  for (final MapEntry(key: name, value: theme) in appThemes.entries) {
    testWidgets('accent labels in $name', (tester) async {
      late Color accent, error;
      await tester.pumpWidget(Theme(
        data: theme,
        child: Builder(builder: (context) {
          accent = accentTextColour(context);
          error = statusTextColour(context, theme.colorScheme.error);
          return const SizedBox();
        }),
      ));

      final colors = theme.colorScheme;
      final label = Color.alphaBlend(
        colors.primary.withValues(alpha: 0.15),
        colors.surfaceContainerHigh,
      );
      expect(contrast(accent, label), greaterThanOrEqualTo(4.5));
      expect(_distance(accent, error), greaterThan(40));
    });
  }
}

/// How far apart two colours are, out of 441 for black and white.
double _distance(Color a, Color b) =>
    255 *
    math.sqrt(math.pow(a.r - b.r, 2) +
        math.pow(a.g - b.g, 2) +
        math.pow(a.b - b.b, 2));
