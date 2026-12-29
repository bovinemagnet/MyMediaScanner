// Widget tests for the Insights & Analytics screen.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/statistics_screen.dart';

const _sampleInsights = InsightsData(
  totalItems: 42,
  byMediaType: {MediaType.film: 20, MediaType.music: 15, MediaType.book: 7},
  byYear: {2024: 10, 2025: 20, 2026: 12},
  byGenre: {'Action': 8, 'Drama': 6, 'Rock': 5},
  averageRating: 3.8,
  ratedCount: 30,
  monthlyGrowth: {'2026-01': 5, '2026-02': 12, '2026-03': 8},
  activeLoansCount: 3,
  overdueCount: 1,
  totalLoansAllTime: 10,
  topBorrowers: {'Alice': 2, 'Bob': 1},
  mostBorrowedItems: {'Film A': 3, 'Book B': 2},
  totalRipAlbums: 8,
  matchedRipAlbums: 6,
  unmatchedRipAlbums: 2,
  totalRipSizeBytes: 5000000000,
  musicItemsWithRips: 10,
  totalMusicItems: 15,
);

final _sampleItems = <MediaItem>[
  MediaItem(
    id: 'i1',
    barcode: '123',
    barcodeType: 'ean13',
    mediaType: MediaType.film,
    title: 'Test Film',
    dateAdded: DateTime.now().millisecondsSinceEpoch,
    dateScanned: DateTime.now().millisecondsSinceEpoch,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
    userRating: 4.5,
  ),
];

class _FakeInsightsNotifier extends DebouncedInsightsNotifier {
  _FakeInsightsNotifier(this._data);
  final InsightsData _data;

  @override
  Future<InsightsData> build() async => _data;
}

Widget _buildTestScreen({InsightsData? insights}) {
  final data = insights ?? _sampleInsights;
  return ProviderScope(
    overrides: [
      insightsProvider.overrideWith(() => _FakeInsightsNotifier(data)),
      // The library, filtered down to nothing.
      collectionProvider.overrideWith((ref) => Stream.value(const [])),
      ownedItemsProvider.overrideWith((ref) => Stream.value(_sampleItems)),
    ],
    child: const MaterialApp(
      home: StatisticsScreen(),
    ),
  );
}

void main() {
  group('StatisticsScreen', () {
    testWidgets('renders with mock InsightsData', (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      // Hero stats visible
      expect(find.text('42'), findsOneWidget);
      expect(find.text('COLLECTION GROWTH'), findsOneWidget);
    });

    testWidgets('top rated items ignore the library filters', (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Top Rated'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Test Film'), findsOneWidget);
    });

    testWidgets('lending section visible when loans exist', (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      // Scroll down to find the lending section
      await tester.scrollUntilVisible(
        find.text('LENDING'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('LENDING'), findsOneWidget);
    });

    testWidgets('rip section hidden when no rip data', (tester) async {
      const noRipInsights = InsightsData(
        totalItems: 5,
        byMediaType: {MediaType.film: 5},
        byYear: {2026: 5},
        byGenre: {'Action': 5},
        averageRating: 4.0,
        ratedCount: 5,
        monthlyGrowth: {'2026-01': 5},
        activeLoansCount: 0,
        overdueCount: 0,
        totalLoansAllTime: 0,
        topBorrowers: {},
        mostBorrowedItems: {},
        totalRipAlbums: 0,
        matchedRipAlbums: 0,
        unmatchedRipAlbums: 0,
        totalRipSizeBytes: 0,
        musicItemsWithRips: 0,
        totalMusicItems: 0,
      );

      await tester.pumpWidget(_buildTestScreen(insights: noRipInsights));
      await tester.pumpAndSettle();

      expect(find.text('RIP COVERAGE'), findsNothing);
    });

    testWidgets('export buttons present', (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      // Scroll down to find the export section
      await tester.scrollUntilVisible(
        find.text('EXPORT'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('EXPORT'), findsOneWidget);
      expect(find.text('Export CSV'), findsOneWidget);
      expect(find.text('Export JSON'), findsOneWidget);
    });

    testWidgets('time period selector visible', (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      expect(find.text('TIME PERIOD'), findsOneWidget);
      expect(find.text('12 months'), findsOneWidget);
    });

    testWidgets('collection value tile renders value when present',
        (tester) async {
      final insights = _sampleInsights.copyWith(totalValue: 123.45);
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('collection-value-tile')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('COLLECTION VALUE'), findsOneWidget);
      // Currency formatting depends on locale; just ensure something like
      // "123.45" appears in the tile's text.
      expect(find.textContaining('123.45'), findsOneWidget);
    });

    testWidgets('collection value tile shows em dash when null',
        (tester) async {
      final insights = _sampleInsights.copyWith(totalValue: null);
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('collection-value-tile')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('—'), findsOneWidget);
    });

    testWidgets('top value items card lists each entry by title',
        (tester) async {
      final insights = _sampleInsights.copyWith(
        totalValue: 60.0,
        topValueItems: const [
          (
            id: 'a',
            title: 'Pricey Vinyl',
            mediaType: MediaType.music,
            pricePaid: 50.0
          ),
          (
            id: 'b',
            title: 'Cheap Book',
            mediaType: MediaType.book,
            pricePaid: 10.0
          ),
        ],
      );
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('top-value-items-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('TOP VALUE ITEMS'), findsOneWidget);
      expect(find.text('Pricey Vinyl'), findsOneWidget);
      expect(find.text('Cheap Book'), findsOneWidget);
    });

    testWidgets('top value items card hidden when list empty',
        (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('top-value-items-card')), findsNothing);
      expect(find.text('TOP VALUE ITEMS'), findsNothing);
    });

    testWidgets('value-by-type card shows breakdown header when populated',
        (tester) async {
      final insights = _sampleInsights.copyWith(
        totalValue: 30.0,
        topValueItems: const [
          (
            id: 'f1',
            title: 'F',
            mediaType: MediaType.film,
            pricePaid: 20.0
          ),
        ],
        valueByMediaType: const {
          MediaType.film: 20.0,
          MediaType.music: 10.0,
        },
      );
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('value-by-type-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('VALUE BY MEDIA TYPE'), findsOneWidget);
    });

    testWidgets('valuation report actions appear when priced items exist',
        (tester) async {
      final insights = _sampleInsights.copyWith(
        totalValue: 60.0,
        topValueItems: const [
          (
            id: 'a',
            title: 'Pricey Vinyl',
            mediaType: MediaType.music,
            pricePaid: 50.0
          ),
        ],
        valueByMediaType: const {MediaType.music: 50.0},
        valueByAcquisitionMonth: const {'2026-01': 50.0},
      );
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('valuation-report-actions')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('VALUATION REPORT'), findsOneWidget);
      expect(find.text('Export CSV'), findsWidgets);
      expect(find.text('Export HTML'), findsOneWidget);
    });

    testWidgets('valuation report actions hidden when no priced items',
        (tester) async {
      await tester.pumpWidget(_buildTestScreen());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('valuation-report-actions')), findsNothing);
      expect(find.text('VALUATION REPORT'), findsNothing);
    });

    testWidgets('acquisition timeline card renders when data exists',
        (tester) async {
      final insights = _sampleInsights.copyWith(
        totalValue: 30.0,
        topValueItems: const [
          (
            id: 'f1',
            title: 'F',
            mediaType: MediaType.film,
            pricePaid: 20.0
          ),
        ],
        valueByAcquisitionMonth: const {
          '2026-01': 10.0,
          '2026-02': 20.0,
        },
      );
      await tester.pumpWidget(_buildTestScreen(insights: insights));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('acquisition-timeline-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('VALUE OVER TIME'), findsOneWidget);
    });
  });
}
