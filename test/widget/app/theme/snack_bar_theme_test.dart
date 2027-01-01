import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';

final _themes = <String, ThemeData>{
  'Classic light': AppTheme.light(),
  'Classic dark': AppTheme.dark(),
  'Popcorn light': AppTheme.popcornLight(),
  'Popcorn dark': AppTheme.popcornDark(),
  'Kinetic light': AppTheme.kineticLight(),
  'Kinetic dark': AppTheme.kineticDark(),
  'Vault light': AppTheme.vaultLight(),
  'Vault dark': AppTheme.vaultDark(),
  'Index light': AppTheme.indexLight(),
  'Index dark': AppTheme.indexDark(),
};

/// WCAG contrast ratio between two opaque colours, from 1 to 21.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance() + 0.05;
  final lb = b.computeLuminance() + 0.05;
  return la > lb ? la / lb : lb / la;
}

/// The contrast of [label] with the fill painted behind it, over [behind].
double _labelContrast(WidgetTester tester, String label, Color behind) {
  final text =
      tester.renderObject<RenderParagraph>(find.text(label)).text.style!;
  final fill = tester
      .widget<Material>(find
          .ancestor(of: find.text(label), matching: find.byType(Material))
          .first)
      .color!;
  return _contrast(text.color!, Color.alphaBlend(fill, behind));
}

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    testWidgets('$name: a message and its action are readable',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(theme: theme, home: const Scaffold()),
      );
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold))).showSnackBar(
        SnackBar(
          content: const Text('Tags updated'),
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
        ),
      );
      await tester.pumpAndSettle();

      final message = theme.snackBarTheme.backgroundColor!;
      expect(_labelContrast(tester, 'Tags updated', message),
          greaterThanOrEqualTo(4.5));
      expect(_labelContrast(tester, 'Undo', message),
          greaterThanOrEqualTo(4.5));
    });
  }
}
