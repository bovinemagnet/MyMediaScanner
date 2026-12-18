// Checks the SQL aggregates behind Insights against the Dart computation
// they replaced, on randomised collections with awkward rows.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/borrower_repository_impl.dart';
import 'package:mymediascanner/data/repositories/insights_repository_impl.dart';
import 'package:mymediascanner/data/repositories/loan_repository_impl.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/entities/borrower.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/loan.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';

import '../../helpers/insights_seed.dart';

void main() {
  late AppDatabase db;
  late InsightsRepositoryImpl repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = InsightsRepositoryImpl(db);
  });

  tearDown(() => db.close());

  /// The previous path: read every row through the repositories, then
  /// aggregate in Dart.
  Future<InsightsData> reference(DateTime now) async {
    final items = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    final loans = LoanRepositoryImpl(
      loansDao: db.loansDao,
      syncLogDao: db.syncLogDao,
    );
    final borrowers = BorrowerRepositoryImpl(
      borrowersDao: db.borrowersDao,
      syncLogDao: db.syncLogDao,
    );
    final rips = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    return referenceInsights(
      now: now,
      items: await items.watchAll().first,
      activeLoans: await loans.watchActiveLoans().first,
      allLoans: await loans.watchAll().first,
      borrowers: await borrowers.watchAll().first,
      ripAlbums: await rips.watchAll().first,
      rippedItemIds: await rips.watchRippedMediaItemIds().first,
    );
  }

  for (final seed in [1, 2, 3, 4, 5]) {
    test('matches the Dart computation on random collection $seed', () async {
      final now = DateTime(2026, 3, 1, 0, 30);
      await _seedRandom(db, Random(seed), now);

      final expected = await reference(now);
      final actual = await repo.load(now: now);

      _expectSame(actual, expected);
    });
  }

  test(
    'rows with malformed genre JSON count no genres instead of failing',
    () async {
      await seedInsights(
        db,
        items: [
          _item('a', genres: ['Rock']),
          _item('b'),
          _item('c'),
        ],
        rawGenres: {'b': 'not json', 'c': '["Rock"'},
      );

      final result = await repo.load(now: DateTime(2026));

      expect(result.totalItems, 3);
      expect(result.byGenre, {'Rock': 1});
    },
  );

  test('watchChanges emits after a write to each table it reads', () async {
    final events = <void>[];
    final sub = repo.watchChanges().listen(events.add);
    addTearDown(sub.cancel);

    Future<void> expectEvent(Future<void> Function() write) async {
      final before = events.length;
      await write();
      await pumpEventQueue();
      expect(events.length, greaterThan(before));
    }

    await expectEvent(() => seedInsights(db, items: [_item('a')]));
    await expectEvent(
      () => seedInsights(
        db,
        borrowers: [const Borrower(id: 'b', name: 'B', updatedAt: 1)],
      ),
    );
    await expectEvent(
      () => seedInsights(
        db,
        loans: [
          const Loan(
            id: 'l',
            mediaItemId: 'a',
            borrowerId: 'b',
            lentAt: 1,
            updatedAt: 1,
          ),
        ],
      ),
    );
    await expectEvent(
      () => seedInsights(
        db,
        ripAlbums: [
          const RipAlbum(
            id: 'r',
            libraryPath: '/r',
            trackCount: 1,
            totalSizeBytes: 1,
            lastScannedAt: 1,
            updatedAt: 1,
          ),
        ],
      ),
    );
  });
}

MediaItem _item(String id, {List<String> genres = const []}) => MediaItem(
  id: id,
  barcode: '0$id',
  barcodeType: 'ean13',
  mediaType: MediaType.film,
  title: 'Item $id',
  genres: genres,
  dateAdded: 1,
  dateScanned: 1,
  updatedAt: 1,
);

void _expectSame(InsightsData a, InsightsData e) {
  expect(a.totalItems, e.totalItems, reason: 'totalItems');
  expect(a.byMediaType, e.byMediaType, reason: 'byMediaType');
  expect(
    a.byYear.entries.map((x) => (x.key, x.value)).toList(),
    e.byYear.entries.map((x) => (x.key, x.value)).toList(),
    reason: 'byYear',
  );
  expect(
    a.byGenre.entries.map((x) => (x.key, x.value)).toList(),
    e.byGenre.entries.map((x) => (x.key, x.value)).toList(),
    reason: 'byGenre',
  );
  if (e.averageRating == null) {
    expect(a.averageRating, isNull, reason: 'averageRating');
  } else {
    expect(
      a.averageRating,
      closeTo(e.averageRating!, 1e-9),
      reason: 'averageRating',
    );
  }
  expect(a.ratedCount, e.ratedCount, reason: 'ratedCount');
  expect(a.monthlyGrowth, e.monthlyGrowth, reason: 'monthlyGrowth');
  expect(a.activeLoansCount, e.activeLoansCount, reason: 'activeLoansCount');
  expect(a.overdueCount, e.overdueCount, reason: 'overdueCount');
  expect(a.totalLoansAllTime, e.totalLoansAllTime, reason: 'totalLoansAllTime');
  expect(
    a.topBorrowers.entries.map((x) => (x.key, x.value)).toList(),
    e.topBorrowers.entries.map((x) => (x.key, x.value)).toList(),
    reason: 'topBorrowers',
  );
  expect(
    a.mostBorrowedItems.entries.map((x) => (x.key, x.value)).toList(),
    e.mostBorrowedItems.entries.map((x) => (x.key, x.value)).toList(),
    reason: 'mostBorrowedItems',
  );
  expect(a.totalRipAlbums, e.totalRipAlbums, reason: 'totalRipAlbums');
  expect(a.matchedRipAlbums, e.matchedRipAlbums, reason: 'matchedRipAlbums');
  expect(
    a.unmatchedRipAlbums,
    e.unmatchedRipAlbums,
    reason: 'unmatchedRipAlbums',
  );
  expect(a.totalRipSizeBytes, e.totalRipSizeBytes, reason: 'totalRipSizeBytes');
  expect(
    a.musicItemsWithRips,
    e.musicItemsWithRips,
    reason: 'musicItemsWithRips',
  );
  expect(a.totalMusicItems, e.totalMusicItems, reason: 'totalMusicItems');
  if (e.totalValue == null) {
    expect(a.totalValue, isNull, reason: 'totalValue');
  } else {
    expect(a.totalValue, closeTo(e.totalValue!, 1e-6), reason: 'totalValue');
  }
  expect(
    a.topValueItems.map((t) => (t.id, t.title, t.mediaType)).toList(),
    e.topValueItems.map((t) => (t.id, t.title, t.mediaType)).toList(),
    reason: 'topValueItems',
  );
  for (var i = 0; i < e.topValueItems.length; i++) {
    expect(
      a.topValueItems[i].pricePaid,
      closeTo(e.topValueItems[i].pricePaid, 1e-9),
    );
  }
  expect(
    a.valueByMediaType.keys.toSet(),
    e.valueByMediaType.keys.toSet(),
    reason: 'valueByMediaType',
  );
  for (final k in e.valueByMediaType.keys) {
    expect(a.valueByMediaType[k], closeTo(e.valueByMediaType[k]!, 1e-6));
  }
  expect(
    a.valueByAcquisitionMonth.keys.toSet(),
    e.valueByAcquisitionMonth.keys.toSet(),
    reason: 'valueByAcquisitionMonth',
  );
  for (final k in e.valueByAcquisitionMonth.keys) {
    expect(
      a.valueByAcquisitionMonth[k],
      closeTo(e.valueByAcquisitionMonth[k]!, 1e-6),
    );
  }
}

/// A collection with the rows that make aggregates disagree: deleted and
/// wishlist rows, mixed-case and unknown media types, unknown ownership
/// values, nulls, duplicate titles and borrower names, non-string genre
/// entries, timestamps either side of month boundaries, and loans and
/// rips pointing at deleted or missing rows.
Future<void> _seedRandom(AppDatabase db, Random r, DateTime now) async {
  T pick<T>(List<T> xs) => xs[r.nextInt(xs.length)];
  final nowMs = now.millisecondsSinceEpoch;

  // Within two minutes either side of a local month boundary in 2024–2026.
  int boundaryMs() {
    final start = DateTime(2024 + r.nextInt(3), 1 + r.nextInt(12));
    return start.millisecondsSinceEpoch + (r.nextInt(240000) - 120000);
  }

  const titles = ['Alpha', 'Beta', 'Gamma', 'Delta', 'Alpha', 'Omega'];
  const genres = ['Rock', 'Jazz', 'Drama', 'Sci-Fi', 'Pop', 'Horror'];
  final items = <MediaItem>[];
  final rawTypes = <String, String>{};
  final rawGenres = <String, String>{};
  final rawOwnership = <String, String>{};
  for (var i = 0; i < 300; i++) {
    final id = 'i$i';
    final priced = r.nextDouble() < 0.5;
    items.add(
      MediaItem(
        id: id,
        barcode: '$i',
        barcodeType: 'ean13',
        mediaType: pick(MediaType.values),
        title: '${pick(titles)} ${r.nextInt(20)}',
        year: r.nextDouble() < 0.2 ? null : 1990 + r.nextInt(15),
        genres: [for (var g = r.nextInt(4); g > 0; g--) pick(genres)],
        userRating: r.nextDouble() < 0.4 ? null : (1 + r.nextInt(10)) / 2,
        pricePaid: priced ? (r.nextInt(5000) / 100) : null,
        acquiredAt: r.nextBool() ? null : boundaryMs(),
        dateAdded: boundaryMs(),
        dateScanned: 1,
        updatedAt: 1,
        deleted: r.nextDouble() < 0.1,
        ownershipStatus: pick(OwnershipStatus.values),
      ),
    );
    final odd = r.nextInt(20);
    if (odd == 0) rawTypes[id] = 'MUSIC';
    if (odd == 1) rawTypes[id] = 'vinyl';
    if (odd == 2) rawGenres[id] = '["Rock", 3, null, {"a": 1}]';
    if (odd == 3) rawGenres[id] = '"Rock"';
    if (odd == 4) rawGenres[id] = '{"a": "Rock"}';
    if (odd == 5) rawOwnership[id] = 'borrowed';
    if (odd == 6) rawTypes[id] = 'Film';
  }

  final borrowers = [
    for (var b = 0; b < 8; b++)
      Borrower(
        id: 'b$b',
        name: pick(['Alice', 'Bob', 'Carol', 'Alice']),
        updatedAt: 1,
        deleted: b == 7,
      ),
  ];

  final itemIds = [...items.map((i) => i.id), 'ghost'];
  final day = const Duration(days: 1).inMilliseconds;
  final loans = [
    for (var l = 0; l < 80; l++)
      Loan(
        id: 'l$l',
        mediaItemId: pick(itemIds),
        borrowerId: pick(['b0', 'b1', 'b2', 'b3', 'b7', 'ghost']),
        // Around the 30-day overdue line, to the millisecond.
        lentAt: l % 4 == 0
            ? nowMs - 31 * day + (r.nextInt(3) - 1)
            : nowMs - r.nextInt(60) * day - r.nextInt(day),
        returnedAt: r.nextBool() ? null : nowMs,
        updatedAt: 1,
        deleted: r.nextDouble() < 0.1,
      ),
  ];

  final rips = [
    for (var a = 0; a < 60; a++)
      RipAlbum(
        id: 'r$a',
        libraryPath: '/r$a',
        trackCount: 10,
        totalSizeBytes: r.nextInt(1 << 30),
        mediaItemId: r.nextBool() ? null : pick(itemIds),
        lastScannedAt: 1,
        updatedAt: 1,
        deleted: r.nextDouble() < 0.1,
      ),
  ];

  await seedInsights(
    db,
    items: items,
    loans: loans,
    borrowers: borrowers,
    ripAlbums: rips,
    rawMediaTypes: rawTypes,
    rawGenres: rawGenres,
    rawOwnership: rawOwnership,
  );
}

/// The Dart computation Insights used before the aggregates moved into
/// SQL, kept as the specification. Top-N ties, which it left to an
/// unstable sort, break by key ascending (by title, then id, for the
/// most valuable items).
InsightsData referenceInsights({
  required DateTime now,
  required List<MediaItem> items,
  required List<Loan> activeLoans,
  required List<Loan> allLoans,
  required List<Borrower> borrowers,
  required List<RipAlbum> ripAlbums,
  required Set<String> rippedItemIds,
  int overdueThreshold = 30,
}) {
  int byCountThenKey<K extends Comparable<Object>>(
    MapEntry<K, int> a,
    MapEntry<K, int> b,
  ) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key);

  final activeItems = items.where((item) => !item.deleted).toList();

  final byMediaType = <MediaType, int>{};
  for (final item in activeItems) {
    byMediaType[item.mediaType] = (byMediaType[item.mediaType] ?? 0) + 1;
  }
  final yearCounts = <int, int>{};
  for (final item in activeItems) {
    if (item.year != null) {
      yearCounts[item.year!] = (yearCounts[item.year!] ?? 0) + 1;
    }
  }
  final byYear = Map.fromEntries(
    (yearCounts.entries.toList()..sort(byCountThenKey)).take(10),
  );
  final genreCounts = <String, int>{};
  for (final item in activeItems) {
    for (final genre in item.genres) {
      genreCounts[genre] = (genreCounts[genre] ?? 0) + 1;
    }
  }
  final byGenre = Map.fromEntries(
    (genreCounts.entries.toList()..sort(byCountThenKey)).take(10),
  );
  final ratedItems = activeItems
      .where((item) => item.userRating != null)
      .toList();
  final averageRating = ratedItems.isNotEmpty
      ? ratedItems.fold<double>(0, (sum, item) => sum + item.userRating!) /
            ratedItems.length
      : null;

  String month(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  final monthlyGrowth = <String, int>{};
  for (final item in activeItems) {
    final key = month(item.dateAdded);
    monthlyGrowth[key] = (monthlyGrowth[key] ?? 0) + 1;
  }

  final overdueCount = activeLoans.where((loan) {
    final lentDate = DateTime.fromMillisecondsSinceEpoch(loan.lentAt);
    return now.difference(lentDate).inDays > overdueThreshold;
  }).length;
  final borrowerMap = {for (final b in borrowers) b.id: b.name};
  final borrowerCounts = <String, int>{};
  for (final loan in activeLoans) {
    final name = borrowerMap[loan.borrowerId] ?? 'Unknown';
    borrowerCounts[name] = (borrowerCounts[name] ?? 0) + 1;
  }
  final topBorrowers = Map.fromEntries(
    (borrowerCounts.entries.toList()..sort(byCountThenKey)).take(5),
  );
  final itemTitleMap = {for (final item in activeItems) item.id: item.title};
  final itemLoanCounts = <String, int>{};
  for (final loan in allLoans) {
    final title = itemTitleMap[loan.mediaItemId] ?? 'Unknown';
    itemLoanCounts[title] = (itemLoanCounts[title] ?? 0) + 1;
  }
  final mostBorrowedItems = Map.fromEntries(
    (itemLoanCounts.entries.toList()..sort(byCountThenKey)).take(5),
  );

  final activeRips = ripAlbums.where((r) => !r.deleted).toList();
  final matched = activeRips.where((r) => r.mediaItemId != null).length;
  final musicItems = activeItems
      .where((i) => i.mediaType == MediaType.music)
      .toList();

  final priced = activeItems
      .where(
        (i) =>
            i.ownershipStatus == OwnershipStatus.owned && i.pricePaid != null,
      )
      .toList();
  final topValueItems =
      ([...priced]..sort((a, b) {
            final byPrice = b.pricePaid!.compareTo(a.pricePaid!);
            if (byPrice != 0) return byPrice;
            final byTitle = a.title.compareTo(b.title);
            return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
          }))
          .take(5)
          .map<TopValueItem>(
            (i) => (
              id: i.id,
              title: i.title,
              mediaType: i.mediaType,
              pricePaid: i.pricePaid!,
            ),
          )
          .toList();
  final valueByMediaType = <MediaType, double>{};
  final valueByAcquisitionMonth = <String, double>{};
  for (final item in priced) {
    valueByMediaType[item.mediaType] =
        (valueByMediaType[item.mediaType] ?? 0) + item.pricePaid!;
    final key = month(item.acquiredAt ?? item.dateAdded);
    valueByAcquisitionMonth[key] =
        (valueByAcquisitionMonth[key] ?? 0) + item.pricePaid!;
  }

  return InsightsData(
    totalItems: activeItems.length,
    byMediaType: byMediaType,
    byYear: byYear,
    byGenre: byGenre,
    averageRating: averageRating,
    ratedCount: ratedItems.length,
    monthlyGrowth: monthlyGrowth,
    activeLoansCount: activeLoans.length,
    overdueCount: overdueCount,
    totalLoansAllTime: allLoans.length,
    topBorrowers: topBorrowers,
    mostBorrowedItems: mostBorrowedItems,
    totalRipAlbums: activeRips.length,
    matchedRipAlbums: matched,
    unmatchedRipAlbums: activeRips.length - matched,
    totalRipSizeBytes: activeRips.fold<int>(
      0,
      (sum, r) => sum + r.totalSizeBytes,
    ),
    musicItemsWithRips: musicItems
        .where((i) => rippedItemIds.contains(i.id))
        .length,
    totalMusicItems: musicItems.length,
    totalValue: priced.isEmpty
        ? null
        : priced.fold<double>(0, (sum, i) => sum + i.pricePaid!),
    topValueItems: topValueItems,
    valueByMediaType: valueByMediaType,
    valueByAcquisitionMonth: valueByAcquisitionMonth,
  );
}
