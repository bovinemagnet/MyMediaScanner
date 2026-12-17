import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/usecases/match_rips_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_duplicates_usecase.dart';

/// Times the library-wide matching jobs, the duplicate finder and rip
/// matching, on a large synthetic library, and reports the longest time
/// the calling isolate went without running a 16 ms timer: on the UI
/// isolate, that is how long the app stops drawing.
///
/// Run with `flutter test benchmark/`; compare runs on the same machine.
///
/// Author: Paul Snow
/// Since: 0.0.0
const _mediaItems = 20000;
const _ripAlbums = 2000;

const _words = [
  'Blue', 'Night', 'River', 'Silver', 'Heart', 'Storm', 'Garden', 'Echo',
  'Shadow', 'Fire', 'Ocean', 'Glass', 'Paper', 'Iron', 'Velvet', 'Golden',
  'Midnight', 'Summer', 'Winter', 'Highway', 'Dream', 'Electric', 'Wild',
  'Quiet', 'Broken', 'Northern', 'Lights', 'City', 'Machine', 'Kingdom',
  'Harbour', 'Empire', 'Signal', 'Forest', 'Thunder', 'Crystal', 'Desert',
];

void main() {
  late AppDatabase db;
  late MediaItemRepositoryImpl items;
  late RipLibraryRepositoryImpl rips;

  setUpAll(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    items = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    rips = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    await _seed(db);
  });

  tearDownAll(() => db.close());

  /// Runs [body] and returns its duration and the longest timer stall.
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

  test('matching jobs', () async {
    // Both jobs start by reading every item on the calling isolate; this
    // is the floor for their stall.
    final read = await measure(() => items.watchAll().first);
    var groups = 0;
    final dupes = await measure(() async {
      groups = (await ScanDuplicatesUseCase(repository: items).execute())
          .length;
    });
    var matched = 0;
    final matching = await measure(() async {
      matched = await MatchRipsUseCase(
        ripRepository: rips,
        mediaItemRepository: items,
      ).execute();
    });

    // ignore: avoid_print
    print('\n$_mediaItems media items, $_ripAlbums unlinked rip albums\n');
    // ignore: avoid_print
    print('${read.ms.toString().padLeft(7)} ms total  '
        '${read.stallMs.toString().padLeft(7)} ms longest stall  '
        'reading every item (reference)');
    // ignore: avoid_print
    print('${dupes.ms.toString().padLeft(7)} ms total  '
        '${dupes.stallMs.toString().padLeft(7)} ms longest stall  '
        'duplicate finder ($groups groups)');
    // ignore: avoid_print
    print('${matching.ms.toString().padLeft(7)} ms total  '
        '${matching.stallMs.toString().padLeft(7)} ms longest stall  '
        'rip matching ($matched matched)');
  }, timeout: const Timeout(Duration(minutes: 30)));
}

/// 20,000 owned items across five media types and 1960–2025, with a few
/// hundred planted duplicates, and 2,000 unlinked rip albums of which half
/// name a music item.
Future<void> _seed(AppDatabase db) async {
  const types = ['film', 'tv', 'music', 'book', 'game'];
  final random = Random(42);
  String title() => List.generate(
      2 + random.nextInt(3), (_) => _words[random.nextInt(_words.length)])
      .join(' ');
  final now = DateTime(2026).millisecondsSinceEpoch;

  final titles = List.generate(_mediaItems, (_) => title());
  // Plant near-duplicates: every 50th item copies an earlier title with a
  // small edit, same type and year.
  for (var i = 50; i < _mediaItems; i += 50) {
    titles[i] = '${titles[i - 25]}!';
  }
  int yearOf(int i) => i % 50 == 0 && i > 0 ? 1960 + (i - 25) % 66 : 1960 + i % 66;
  String typeOf(int i) =>
      types[(i % 50 == 0 && i > 0 ? i - 25 : i) % types.length];

  await db.batch((b) {
    b.insertAll(db.mediaItemsTable, [
      for (var i = 0; i < _mediaItems; i++)
        MediaItemsTableCompanion.insert(
          id: 'item-$i',
          barcode: (5000000000000 + i).toString(),
          barcodeType: 'ean13',
          mediaType: typeOf(i),
          title: titles[i],
          year: Value(yearOf(i)),
          extraMetadata: Value(jsonEncode({
            'artists': ['Artist ${i % 700}'],
          })),
          dateAdded: now - i * 1000,
          dateScanned: now - i * 1000,
          updatedAt: now,
        ),
    ]);
    b.insertAll(db.ripAlbumsTable, [
      for (var a = 0; a < _ripAlbums; a++)
        RipAlbumsTableCompanion.insert(
          id: 'album-$a',
          libraryPath: '/music/album-$a',
          // Half name a music item (index 5k + 2 is music), half don't.
          albumTitle: Value(a.isEven ? titles[a * 5 + 2] : 'Unknown $a'),
          artist:
              Value(a.isEven ? 'Artist ${(a * 5 + 2) % 700}' : 'Nobody'),
          trackCount: 12,
          totalSizeBytes: 400000000,
          lastScannedAt: now,
          updatedAt: now,
        ),
    ]);
  });
}
