import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/filter_bar.dart';
import 'package:mymediascanner/presentation/screens/scanner/widgets/media_type_toggles.dart';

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

Finder _chip(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(RawChip));

/// The painted fill of the chip labelled [label], over the page behind it.
Color _fill(WidgetTester tester, String label, ThemeData theme) {
  final ink = tester.widget<Ink>(
    find.descendant(of: _chip(label), matching: find.byType(Ink)),
  );
  final colour = (ink.decoration! as ShapeDecoration).color!;
  return Color.alphaBlend(colour, theme.scaffoldBackgroundColor);
}

/// The painted text colour of [label].
Color _labelColour(WidgetTester tester, String label) =>
    tester.renderObject<RenderParagraph>(find.text(label)).text.style!.color!;

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget child) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(theme: theme, home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    group(name, () {
      testWidgets('the selected library filter stands out', (tester) async {
        await _pump(tester, theme, const FilterBar());

        // Nothing is filtered, so "All" is the selected chip.
        final selected = _fill(tester, 'All', theme);
        final unselected = _fill(tester, 'Film', theme);
        expect(_contrast(selected, unselected), greaterThanOrEqualTo(3));
        expect(
          _contrast(_labelColour(tester, 'All'), selected),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(_labelColour(tester, 'Film'), unselected),
          greaterThanOrEqualTo(4.5),
        );
      });

      testWidgets('a selected choice chip stands out', (tester) async {
        await _pump(
          tester,
          theme,
          Row(
            children: [
              ChoiceChip(
                label: const Text('On'),
                selected: true,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('Off'),
                selected: false,
                onSelected: (_) {},
              ),
            ],
          ),
        );

        final selected = _fill(tester, 'On', theme);
        expect(
          _contrast(selected, _fill(tester, 'Off', theme)),
          greaterThanOrEqualTo(3),
        );
        expect(
          _contrast(_labelColour(tester, 'On'), selected),
          greaterThanOrEqualTo(4.5),
        );
        // The tick is drawn straight on the fill.
        final tick = theme.chipTheme.checkmarkColor ??
            theme.colorScheme.onSecondaryContainer;
        expect(
          tester.renderObject(_chip('On')),
          paints
            ..something(
              (method, arguments) =>
                  method == #drawPath &&
                  (arguments[1] as Paint).color.toARGB32() == tick.toARGB32(),
            ),
        );
        expect(_contrast(tick, selected), greaterThanOrEqualTo(3));
      });

      testWidgets('the scan toggles stay readable', (tester) async {
        await _pump(tester, theme, const MediaTypeToggles());

        // Every type starts switched on.
        for (final label in ['CD', 'DVD/Blu-ray', 'TV', 'Book', 'Game']) {
          expect(
            _contrast(
              _labelColour(tester, label),
              _fill(tester, label, theme),
            ),
            greaterThanOrEqualTo(4.5),
            reason: label,
          );
        }
      });
    });
  }
}
