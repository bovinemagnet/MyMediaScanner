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

/// The contrast of [text] with the opaque [Material] it is painted on.
double paintedContrast(WidgetTester tester, Finder text) {
  final colour =
      tester.renderObject<RenderParagraph>(text).text.style!.color!;
  final material = tester.widget<Material>(
      find.ancestor(of: text, matching: find.byType(Material)).first);
  return contrast(colour, material.color!);
}
