import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/collection_rip_status_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/filter_bar.dart';

void main() {
  group('FilterBar', () {
    testWidgets('renders All chip and media type chips', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FilterBar(),
            ),
          ),
        ),
      );

      expect(find.text('All'), findsOneWidget);
      // Should render chips for Film, TV, Music, Book, Game (not Unknown)
      for (final type in MediaType.values
          .where((t) => t != MediaType.unknown)) {
        expect(find.text(type.label), findsOneWidget);
      }
      expect(find.text('Unknown'), findsNothing);
    });

    testWidgets('renders Lent out and Ripped filter chips', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FilterBar(),
            ),
          ),
        ),
      );

      expect(find.text('Lent out'), findsOneWidget);
      expect(find.text('Ripped'), findsOneWidget);
    });

    testWidgets('tapping a media type chip updates the filter',
        (tester) async {
      late WidgetRef capturedRef;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return const FilterBar();
                },
              ),
            ),
          ),
        ),
      );

      // Initially no media type is selected
      expect(
        capturedRef.read(collectionFilterProvider).mediaType,
        isNull,
      );

      // Tap the Film chip
      await tester.tap(find.text('Film'));
      await tester.pumpAndSettle();

      expect(
        capturedRef.read(collectionFilterProvider).mediaType,
        MediaType.film,
      );
    });

    testWidgets('shows how many tags are selected', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(collectionFilterProvider.notifier)
        ..toggleTag('Horror')
        ..toggleTag('Signed');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: FilterBar())),
        ),
      );

      expect(find.text('tag×2'), findsOneWidget);
    });

    testWidgets('tapping All chip clears media type filter', (tester) async {
      late WidgetRef capturedRef;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return const FilterBar();
                },
              ),
            ),
          ),
        ),
      );

      // First select Film
      await tester.tap(find.text('Film'));
      await tester.pumpAndSettle();
      expect(
        capturedRef.read(collectionFilterProvider).mediaType,
        MediaType.film,
      );

      // Then tap All to clear
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(
        capturedRef.read(collectionFilterProvider).mediaType,
        isNull,
      );
    });

    group('rip status chip', () {
      late ProviderContainer container;

      Future<void> pump(WidgetTester tester) async {
        // Wide enough for the whole row, so the chip is on screen.
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        container = ProviderContainer();
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: FilterBar())),
          ),
        );
      }

      RipStatusFilter current() =>
          container.read(collectionFilterProvider).ripStatusFilter;

      testWidgets('offers every rip status when tapped', (tester) async {
        await pump(tester);

        for (final (chip, option, expected) in [
          ('Rip: All', 'Has Rip', RipStatusFilter.hasRip),
          ('Has Rip', 'Not Ripped', RipStatusFilter.noRip),
          ('Not Ripped', 'Verified', RipStatusFilter.verified),
          ('Verified', 'Quality Issues', RipStatusFilter.qualityIssues),
          ('Quality Issues', 'Rip: All', RipStatusFilter.all),
        ]) {
          await tester.tap(find.widgetWithText(FilterChip, chip));
          await tester.pumpAndSettle();
          await tester.tap(find.text(option));
          await tester.pumpAndSettle();

          expect(current(), expected);
          // The menu has closed and the chip names the choice.
          expect(find.text(option), findsOneWidget);
          expect(find.widgetWithText(FilterChip, option), findsOneWidget);
        }
      });

      testWidgets('opens and chooses from the keyboard', (tester) async {
        await pump(tester);

        Focus.of(tester.element(find.text('Rip: All'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Has Rip'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(current(), RipStatusFilter.hasRip);
      });
    });
  });
}
