/// Accent text can be read in every theme, and is not taken for an error or for
/// ordinary text.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';

import '../helpers/app_themes.dart';
import '../helpers/contrast.dart';

void main() {
  for (final MapEntry(key: name, value: theme) in appThemes.entries) {
    testWidgets('accent text in $name', (tester) async {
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
      final surfaces = {
        'page': colors.surface,
        'lowest': colors.surfaceContainerLowest,
        'low': colors.surfaceContainerLow,
        'container': colors.surfaceContainer,
        'high': colors.surfaceContainerHigh,
        'highest': colors.surfaceContainerHighest,
        'label': Color.alphaBlend(
          colors.primary.withValues(alpha: 0.15),
          colors.surfaceContainerHigh,
        ),
      };
      expect(
        {
          for (final MapEntry(:key, :value) in surfaces.entries)
            if (contrast(accent, value) < 4.5) key: contrast(accent, value),
        },
        isEmpty,
      );
      expect(_distance(accent, error), greaterThan(40), reason: 'like an error');
      expect(
        _distance(accent, colors.onSurface),
        greaterThan(75),
        reason: 'like ordinary text',
      );
    });

    testWidgets('accents of Material widgets in $name', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: DefaultTabController(
          length: 1,
          child: Scaffold(
            body: ListView(children: [
              const TextField(
                autofocus: true,
                decoration: InputDecoration(labelText: 'Field'),
              ),
              const TabBar(tabs: [Tab(text: 'Tab')]),
              const ListTile(selected: true, title: Text('Row')),
              const ExpansionTile(
                initiallyExpanded: true,
                title: Text('Section'),
              ),
              TextButton(onPressed: () {}, child: const Text('Button')),
              ElevatedButton(onPressed: () {}, child: const Text('Raised')),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: const Text('Chip'),
                onPressed: () {},
              ),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        {
          for (final part in ['Tab', 'Row', 'Section', 'Button', 'Raised'])
            part: paintedContrast(tester, find.text(part)),
          'Field': contrast(
            tester
                .renderObject<RenderParagraph>(find.text('Field'))
                .text
                .style!
                .color!,
            theme.colorScheme.surfaceContainerHighest,
          ),
        }..removeWhere((_, measured) => measured >= 4.5),
        isEmpty,
      );
      expect(
        {
          for (final icon in [Icons.expand_more, Icons.add])
            '$icon': paintedContrast(tester, find.byIcon(icon)),
        }..removeWhere((_, measured) => measured >= 3),
        isEmpty,
      );
    });

    testWidgets('today in the date picker in $name', (tester) async {
      Future<double> today({required DateTime selected}) async {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: DatePickerDialog(
            key: ValueKey(selected),
            initialDate: selected,
            currentDate: DateTime(2027, 1, 20),
            firstDate: DateTime(2027),
            lastDate: DateTime(2027, 12, 31),
          ),
        ));
        await tester.pumpAndSettle();
        return paintedContrast(tester, find.text('20'));
      }

      expect(
        await today(selected: DateTime(2027, 1, 5)),
        greaterThanOrEqualTo(4.5),
      );
      // On the accent itself, like any other selected day.
      final selected = await today(selected: DateTime(2027, 1, 20));
      expect(
        selected,
        closeTo(
          contrast(theme.colorScheme.onPrimary, theme.colorScheme.primary),
          0.1,
        ),
      );
    });
  }
}

/// How far apart two colours are, out of 441 for black and white.
double _distance(Color a, Color b) =>
    255 *
    math.sqrt(math.pow(a.r - b.r, 2) +
        math.pow(a.g - b.g, 2) +
        math.pow(a.b - b.b, 2));
