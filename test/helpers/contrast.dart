/// Measures how readable text is as painted.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// WCAG contrast ratio between two opaque colours, from 1 to 21. Text needs
/// at least 4.5; icons and other marks need 3.
double contrast(Color a, Color b) {
  final la = a.computeLuminance() + 0.05;
  final lb = b.computeLuminance() + 0.05;
  return la > lb ? la / lb : lb / la;
}

Color? _decorationFill(Decoration? decoration) => switch (decoration) {
      BoxDecoration(:final color) => color,
      ShapeDecoration(:final color) => color,
      _ => null,
    };

Color? _fillOf(Widget widget) => switch (widget) {
      Material(:final color) => color,
      ColoredBox(:final color) => color,
      DecoratedBox(:final decoration) => _decorationFill(decoration),
      // What a Chip paints its background with.
      Ink(:final decoration) => _decorationFill(decoration),
      _ => null,
    };

/// What is painted behind [element], going back through translucent fills to
/// the first opaque one.
Color paintedBehind(Element element) {
  final fills = <Color>[];
  element.visitAncestorElements((ancestor) {
    final fill = _fillOf(ancestor.widget);
    if (fill != null) fills.add(fill);
    return fill == null || fill.a < 1;
  });
  return fills.reversed.reduce((below, above) => Color.alphaBlend(above, below));
}

/// The contrast of [text], or of the glyph of an [Icon], with what is painted
/// behind it.
double paintedContrast(WidgetTester tester, Finder text) {
  final paragraph = text.evaluate().single.widget is Icon
      ? find.descendant(of: text, matching: find.byType(RichText))
      : text;
  final behind = paintedBehind(tester.element(paragraph));
  final colour =
      tester.renderObject<RenderParagraph>(paragraph).text.style!.color!;
  return contrast(Color.alphaBlend(colour, behind), behind);
}

/// The contrast of a filled shape, such as a status dot, with what is painted
/// behind it.
double fillContrast(WidgetTester tester, Finder shape) {
  final element = tester.element(shape);
  final behind = paintedBehind(element);
  return contrast(Color.alphaBlend(_fillOf(element.widget)!, behind), behind);
}
