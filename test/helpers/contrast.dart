/// Measures how readable text is as painted.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// WCAG contrast ratio between two opaque colours, from 1 to 21. Text needs
/// at least 4.5.
double contrast(Color a, Color b) {
  final la = a.computeLuminance() + 0.05;
  final lb = b.computeLuminance() + 0.05;
  return la > lb ? la / lb : lb / la;
}

/// The contrast of [text] with what is painted behind it, going back through
/// translucent fills to the first opaque one.
double paintedContrast(WidgetTester tester, Finder text) {
  final fills = <Color>[];
  tester.element(text).visitAncestorElements((element) {
    final fill = switch (element.widget) {
      Material(:final color) => color,
      ColoredBox(:final color) => color,
      DecoratedBox(decoration: BoxDecoration(:final color)) => color,
      _ => null,
    };
    if (fill != null) fills.add(fill);
    return fill == null || fill.a < 1;
  });
  final behind = fills.reversed
      .reduce((below, above) => Color.alphaBlend(above, below));
  final colour =
      tester.renderObject<RenderParagraph>(text).text.style!.color!;
  return contrast(Color.alphaBlend(colour, behind), behind);
}
