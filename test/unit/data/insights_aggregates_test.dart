// Unit tests for the insights aggregates, run against an in-memory database.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/insights_repository_impl.dart';
import 'package:mymediascanner/domain/entities/borrower.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/loan.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';

import '../../helpers/insights_seed.dart';

void main() {
  group('InsightsRepositoryImpl', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() => db.close());

    /// Stores the rows, then aggregates them as of now.
    Future<InsightsData> insightsFor({
      required List<MediaItem> items,
      required List<Loan> loans,
      required List<Borrower> borrowers,
      required List<RipAlbum> ripAlbums,
      int overdueDays = 30,
    }) async {
      await seedInsights(db,
          items: items,
          loans: loans,
          borrowers: borrowers,
          ripAlbums: ripAlbums);
      return InsightsRepositoryImpl(db)
          .load(now: DateTime.now(), overdueDays: overdueDays);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final thirtyOneDaysAgo =
        DateTime.now().subtract(const Duration(days: 31)).millisecondsSinceEpoch;
    final tenDaysAgo =
        DateTime.now().subtract(const Duration(days: 10)).millisecondsSinceEpoch;

    MediaItem makeItem({
      required String id,
      MediaType mediaType = MediaType.film,
      int? dateAdded,
      int? year,
      List<String> genres = const [],
      double? userRating,
      double? pricePaid,
      int? acquiredAt,
      OwnershipStatus ownershipStatus = OwnershipStatus.owned,
    }) {
      return MediaItem(
        id: id,
        barcode: '123$id',
        barcodeType: 'ean13',
        mediaType: mediaType,
        title: 'Item $id',
        dateAdded: dateAdded ?? now,
        dateScanned: now,
        updatedAt: now,
        year: year,
        genres: genres,
        userRating: userRating,
        pricePaid: pricePaid,
        acquiredAt: acquiredAt,
        ownershipStatus: ownershipStatus,
      );
    }

    test('monthly growth groups items by yyyy-MM', () async {
      final jan = DateTime(2026, 1, 15).millisecondsSinceEpoch;
      final feb = DateTime(2026, 2, 10).millisecondsSinceEpoch;
      final items = [
        makeItem(id: '1', dateAdded: jan),
        makeItem(id: '2', dateAdded: jan),
        makeItem(id: '3', dateAdded: feb),
      ];

      final result = await insightsFor(
        items: items,
        loans: [],
        borrowers: [],
        ripAlbums: [],
      );

      expect(result.monthlyGrowth['2026-01'], 2);
      expect(result.monthlyGrowth['2026-02'], 1);
    });

    test('overdue loan detection with custom threshold', () async {
      final overdueLoan = Loan(
        id: 'l1',
        mediaItemId: 'i1',
        borrowerId: 'b1',
        lentAt: thirtyOneDaysAgo,
        updatedAt: now,
      );
      final recentLoan = Loan(
        id: 'l2',
        mediaItemId: 'i2',
        borrowerId: 'b1',
        lentAt: tenDaysAgo,
        updatedAt: now,
      );

      final result = await insightsFor(
        items: [makeItem(id: 'i1'), makeItem(id: 'i2')],
        loans: [overdueLoan, recentLoan],
        borrowers: [
          Borrower(id: 'b1', name: 'Alice', updatedAt: now),
        ],
        ripAlbums: [],
        overdueDays: 30,
      );

      expect(result.overdueCount, 1);
      expect(result.activeLoansCount, 2);
    });

    test('top borrowers ranked by active loan count', () async {
      final loans = [
        Loan(
            id: 'l1',
            mediaItemId: 'i1',
            borrowerId: 'b1',
            lentAt: now,
            updatedAt: now),
        Loan(
            id: 'l2',
            mediaItemId: 'i2',
            borrowerId: 'b1',
            lentAt: now,
            updatedAt: now),
        Loan(
            id: 'l3',
            mediaItemId: 'i3',
            borrowerId: 'b2',
            lentAt: now,
            updatedAt: now),
      ];
      final borrowers = [
        Borrower(id: 'b1', name: 'Alice', updatedAt: now),
        Borrower(id: 'b2', name: 'Bob', updatedAt: now),
      ];

      final result = await insightsFor(
        items: [
          makeItem(id: 'i1'),
          makeItem(id: 'i2'),
          makeItem(id: 'i3'),
        ],
        loans: loans,
        borrowers: borrowers,
        ripAlbums: [],
      );

      expect(result.topBorrowers.keys.first, 'Alice');
      expect(result.topBorrowers['Alice'], 2);
      expect(result.topBorrowers['Bob'], 1);
    });

    test('most borrowed items ranked by total loan count', () async {
      final activeLoan = Loan(
          id: 'l1',
          mediaItemId: 'i1',
          borrowerId: 'b1',
          lentAt: now,
          updatedAt: now);
      final returnedLoan = Loan(
          id: 'l2',
          mediaItemId: 'i1',
          borrowerId: 'b1',
          lentAt: thirtyOneDaysAgo,
          returnedAt: tenDaysAgo,
          updatedAt: now);
      final otherLoan = Loan(
          id: 'l3',
          mediaItemId: 'i2',
          borrowerId: 'b1',
          lentAt: now,
          updatedAt: now);

      final result = await insightsFor(
        items: [makeItem(id: 'i1'), makeItem(id: 'i2')],
        loans: [activeLoan, returnedLoan, otherLoan],
        borrowers: [Borrower(id: 'b1', name: 'Alice', updatedAt: now)],
        ripAlbums: [],
      );

      expect(result.mostBorrowedItems.keys.first, 'Item i1');
      expect(result.mostBorrowedItems['Item i1'], 2);
      expect(result.mostBorrowedItems['Item i2'], 1);
    });

    test('rip coverage counts matched vs unmatched', () async {
      final rips = [
        RipAlbum(
          id: 'r1',
          libraryPath: '/music/album1',
          trackCount: 10,
          totalSizeBytes: 500000000,
          mediaItemId: 'i1',
          lastScannedAt: now,
          updatedAt: now,
        ),
        RipAlbum(
          id: 'r2',
          libraryPath: '/music/album2',
          trackCount: 8,
          totalSizeBytes: 300000000,
          mediaItemId: null,
          lastScannedAt: now,
          updatedAt: now,
        ),
      ];

      final result = await insightsFor(
        items: [
          makeItem(id: 'i1', mediaType: MediaType.music),
          makeItem(id: 'i2', mediaType: MediaType.music),
        ],
        loans: [],
        borrowers: [],
        ripAlbums: rips,
      );

      expect(result.totalRipAlbums, 2);
      expect(result.matchedRipAlbums, 1);
      expect(result.unmatchedRipAlbums, 1);
      expect(result.totalRipSizeBytes, 800000000);
      expect(result.musicItemsWithRips, 1);
      expect(result.totalMusicItems, 2);
    });

    test('empty collection edge case', () async {
      final result = await insightsFor(
        items: [],
        loans: [],
        borrowers: [],
        ripAlbums: [],
      );

      expect(result.totalItems, 0);
      expect(result.byMediaType, isEmpty);
      expect(result.monthlyGrowth, isEmpty);
      expect(result.activeLoansCount, 0);
      expect(result.overdueCount, 0);
      expect(result.totalLoansAllTime, 0);
      expect(result.topBorrowers, isEmpty);
      expect(result.mostBorrowedItems, isEmpty);
      expect(result.totalRipAlbums, 0);
      expect(result.matchedRipAlbums, 0);
      expect(result.unmatchedRipAlbums, 0);
      expect(result.musicItemsWithRips, 0);
      expect(result.totalMusicItems, 0);
      expect(result.averageRating, isNull);
    });

    test('deleted items are excluded from statistics', () async {
      final items = [
        makeItem(id: 'i1'),
        MediaItem(
          id: 'i2',
          barcode: '456',
          barcodeType: 'ean13',
          mediaType: MediaType.film,
          title: 'Deleted Item',
          dateAdded: now,
          dateScanned: now,
          updatedAt: now,
          deleted: true,
        ),
      ];

      final result = await insightsFor(
        items: items,
        loans: [],
        borrowers: [],
        ripAlbums: [],
      );

      expect(result.totalItems, 1);
    });

    group('totalValue', () {
      test('sums pricePaid over owned items, ignoring nulls', () async {
        final items = [
          makeItem(id: 'i1', pricePaid: 10.5),
          makeItem(id: 'i2', pricePaid: 4.25),
          makeItem(id: 'i3'), // null pricePaid
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.totalValue, closeTo(14.75, 1e-9));
      });

      test('excludes wishlist items from total value', () async {
        final items = [
          makeItem(id: 'i1', pricePaid: 10.0),
          makeItem(
              id: 'i2',
              pricePaid: 99.0,
              ownershipStatus: OwnershipStatus.wishlist),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.totalValue, 10.0);
      });

      test('returns null when no owned item has a price', () async {
        final items = [
          makeItem(id: 'i1'),
          makeItem(id: 'i2'),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.totalValue, isNull);
      });
    });

    group('valuation breakdowns', () {
      test('topValueItems lists owned items by pricePaid descending', () async {
        final items = [
          makeItem(id: 'a', pricePaid: 5.0),
          makeItem(id: 'b', pricePaid: 50.0),
          makeItem(id: 'c', pricePaid: 25.0),
          makeItem(id: 'd'),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.topValueItems.map((e) => e.id).toList(),
            equals(['b', 'c', 'a']));
        expect(result.topValueItems.first.pricePaid, 50.0);
        expect(result.topValueItems.first.title, 'Item b');
      });

      test('topValueItems caps at five entries', () async {
        final items = List.generate(
          8,
          (i) => makeItem(id: 'i$i', pricePaid: (i + 1).toDouble()),
        );

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.topValueItems.length, 5);
        expect(result.topValueItems.first.pricePaid, 8.0);
      });

      test('topValueItems excludes wishlist items', () async {
        final items = [
          makeItem(id: 'owned', pricePaid: 10.0),
          makeItem(
            id: 'wish',
            pricePaid: 100.0,
            ownershipStatus: OwnershipStatus.wishlist,
          ),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.topValueItems.map((e) => e.id), equals(['owned']));
      });

      test('valueByMediaType sums pricePaid per type', () async {
        final items = [
          makeItem(id: 'f1', mediaType: MediaType.film, pricePaid: 10.0),
          makeItem(id: 'f2', mediaType: MediaType.film, pricePaid: 5.0),
          makeItem(id: 'm1', mediaType: MediaType.music, pricePaid: 20.0),
          makeItem(id: 'b1', mediaType: MediaType.book),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.valueByMediaType[MediaType.film], 15.0);
        expect(result.valueByMediaType[MediaType.music], 20.0);
        expect(result.valueByMediaType.containsKey(MediaType.book), isFalse);
      });

      test(
          'valueByAcquisitionMonth groups by acquiredAt (yyyy-MM), '
          'falling back to dateAdded when null', () async {
        final jan = DateTime(2026, 1, 15).millisecondsSinceEpoch;
        final feb = DateTime(2026, 2, 10).millisecondsSinceEpoch;
        final items = [
          makeItem(id: 'a', dateAdded: jan, pricePaid: 10.0, acquiredAt: jan),
          makeItem(id: 'b', dateAdded: jan, pricePaid: 5.0, acquiredAt: feb),
          makeItem(id: 'c', dateAdded: feb, pricePaid: 7.0),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.valueByAcquisitionMonth['2026-01'], 10.0);
        expect(result.valueByAcquisitionMonth['2026-02'], closeTo(12.0, 1e-9));
      });

      test('valuation breakdowns are empty when no owned item has a price',
          () async {
        final items = [
          makeItem(id: 'a'),
          makeItem(id: 'b'),
        ];

        final result = await insightsFor(
          items: items,
          loans: [],
          borrowers: [],
          ripAlbums: [],
        );

        expect(result.topValueItems, isEmpty);
        expect(result.valueByMediaType, isEmpty);
        expect(result.valueByAcquisitionMonth, isEmpty);
      });
    });

    test('deleted rip albums are excluded', () async {
      final rips = [
        RipAlbum(
          id: 'r1',
          libraryPath: '/music/album1',
          trackCount: 10,
          totalSizeBytes: 500000000,
          mediaItemId: null,
          lastScannedAt: now,
          updatedAt: now,
        ),
        RipAlbum(
          id: 'r2',
          libraryPath: '/music/album2',
          trackCount: 8,
          totalSizeBytes: 300000000,
          mediaItemId: null,
          lastScannedAt: now,
          updatedAt: now,
          deleted: true,
        ),
      ];

      final result = await insightsFor(
        items: [],
        loans: [],
        borrowers: [],
        ripAlbums: rips,
      );

      expect(result.totalRipAlbums, 1);
      expect(result.totalRipSizeBytes, 500000000);
    });
  });
}
