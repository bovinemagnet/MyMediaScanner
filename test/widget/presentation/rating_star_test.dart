/// Rating stars stand out in every theme, and filled ones from empty ones.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/presentation/widgets/rating_star.dart';

import '../../helpers/app_themes.dart';
import '../../helpers/contrast.dart';

void main() {
  for (final MapEntry(key: name, value: theme) in appThemes.entries) {
    testWidgets('in $name', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: const Row(children: [
            RatingStar(key: Key('filled')),
            RatingStar(key: Key('empty'), filled: false),
          ]),
        ),
      ));

      Finder icons(String key) => find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(Icon),
          );

      // The last one is painted on top, and in light themes is the outline.
      expect(paintedContrast(tester, icons('filled').last),
          greaterThanOrEqualTo(3));
      expect(paintedContrast(tester, icons('empty')), greaterThanOrEqualTo(3));
      expect(find.byIcon(Icons.star), findsOneWidget);
    });
  }
}
