import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';

/// Times the Insights screen's provider on a large synthetic library: one
/// full load, and a run of single-item saves made while the screen is
/// open, with the longest time the calling isolate went without running a
/// 16 ms timer (on the UI isolate, how long the app stops drawing).
///
/// Uses a file database on a background isolate, as the app does. Run
/// with `flutter test benchmark/`; compare runs on the same machine.
///
/// Author: Paul Snow
/// Since: 0.0.0
const _mediaItems = 20000;
const _ripAlbums = 2000;
const _loans = 300;
const _saves = 200;

void main() {
  late Directory dir;
  late AppDatabase db;
  late MediaItemRepositoryImpl items;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('insights_bench');
    db = AppDatabase.forTesting(
      NativeDatabase.createInBackground(File('${dir.path}/bench.db')),
    );
    items = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    await _seed(db);
  });

  tearDownAll(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<({int ms, int stallMs})> measure(Future<void> Function() body) async {
    var last = DateTime.now();
    var stall = Duration.zero;
    final timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = DateTime.now();
      final gap = now.difference(last);
      if (gap > stall) stall = gap;
      last = now;
    });
    final sw = Stopwatch()..start();
    await body();
    sw.stop();
    timer.cancel();
    final tail = DateTime.now().difference(last);
    if (tail > stall) stall = tail;
    return (ms: sw.elapsedMilliseconds, stallMs: stall.inMilliseconds);
  }

  ProviderContainer open() => ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      mediaItemRepositoryProvider.overrideWithValue(items),
    ],
  );

  test('insights', () async {
    // A cold load is one full refresh.
    final loads = <({int ms, int stallMs})>[];
    for (var run = 0; run < 3; run++) {
      final container = open();
      container.listen(insightsProvider, (_, _) {});
      loads.add(await measure(() => container.read(insightsProvider.future)));
      container.dispose();
    }

    // Single-item saves, each its own commit, while Insights is open.
    final container = open();
    addTearDown(container.dispose);
    container.listen(insightsProvider, (_, _) {});
    final before = (await container.read(insightsProvider.future)).totalItems;
    final now = DateTime(2026).millisecondsSinceEpoch;
    final saves = await measure(() async {
      for (var i = 0; i < _saves; i++) {
        await items.save(
          MediaItem(
            id: 'new-$i',
            barcode: '9$i',
            barcodeType: 'ean13',
            mediaType: MediaType.book,
            title: 'New $i',
            dateAdded: now,
            dateScanned: now,
            updatedAt: now,
          ),
        );
      }
    });
    // Let the last refresh land, and check it saw every save.
    var after = before;
    for (var wait = 0; wait < 100 && after != before + _saves; wait++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      after = container.read(insightsProvider).value?.totalItems ?? before;
    }
    expect(after, before + _saves);

    String line(({int ms, int stallMs}) m, String label) =>
        '${m.ms.toString().padLeft(7)} ms total  '
        '${m.stallMs.toString().padLeft(7)} ms longest stall  $label';
    // ignore: avoid_print
    print(
      '\n$_mediaItems media items, $_ripAlbums rip albums, '
      '$_loans loans\n',
    );
    for (final (i, m) in loads.indexed) {
      // ignore: avoid_print
      print(line(m, 'load ${i + 1}'));
    }
    // ignore: avoid_print
    print(line(saves, '$_saves single-item saves with Insights open'));
  }, timeout: const Timeout(Duration(minutes: 30)));
}

Future<void> _seed(AppDatabase db) async {
  const types = ['film', 'tv', 'music', 'book', 'game'];
  const genres = [
    'Rock',
    'Jazz',
    'Drama',
    'Comedy',
    'Sci-Fi',
    'Fantasy',
    'Horror',
    'Pop',
    'Classical',
    'Thriller',
    'History',
    'Biography',
    'Puzzle',
  ];
  final random = Random(42);
  final now = DateTime(2026).millisecondsSinceEpoch;
  const day = Duration.millisecondsPerDay;

  await db.batch((b) {
    b.insertAll(db.mediaItemsTable, [
      for (var i = 0; i < _mediaItems; i++)
        MediaItemsTableCompanion.insert(
          id: 'item-$i',
          barcode: (5000000000000 + i).toString(),
          barcodeType: 'ean13',
          mediaType: types[i % types.length],
          title: 'Title $i',
          year: Value(1960 + i % 66),
          genres: Value(
            jsonEncode([
              for (var g = random.nextInt(4); g > 0; g--)
                genres[random.nextInt(genres.length)],
            ]),
          ),
          extraMetadata: Value(
            jsonEncode({
              'artists': ['Artist ${i % 700}'],
            }),
          ),
          userRating: Value(i % 3 == 0 ? null : (1 + i % 10) / 2),
          pricePaid: Value(i % 2 == 0 ? (i % 5000) / 100 : null),
          acquiredAt: Value(i % 4 == 0 ? now - (i % 1500) * day : null),
          ownershipStatus: Value(i % 10 == 0 ? 'wishlist' : 'owned'),
          dateAdded: now - (i % 1500) * day,
          dateScanned: now - i * 1000,
          updatedAt: now,
        ),
    ]);
    b.insertAll(db.ripAlbumsTable, [
      for (var a = 0; a < _ripAlbums; a++)
        RipAlbumsTableCompanion.insert(
          id: 'album-$a',
          libraryPath: '/music/album-$a',
          trackCount: 12,
          totalSizeBytes: 300000000 + a,
          mediaItemId: Value(a.isEven ? 'item-${a * 5 + 2}' : null),
          lastScannedAt: now,
          updatedAt: now,
        ),
    ]);
    b.insertAll(db.borrowersTable, [
      for (var p = 0; p < 20; p++)
        BorrowersTableCompanion.insert(
          id: 'b$p',
          name: 'Borrower $p',
          updatedAt: now,
        ),
    ]);
    b.insertAll(db.loansTable, [
      for (var l = 0; l < _loans; l++)
        LoansTableCompanion.insert(
          id: 'loan-$l',
          mediaItemId: 'item-${l * 37}',
          borrowerId: 'b${l % 20}',
          lentAt: now - (l % 90) * day,
          returnedAt: Value(l % 3 == 0 ? now : null),
          updatedAt: now,
        ),
    ]);
  });
}
