import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';

/// Times the queries behind the collection and rips screens on a large,
/// synthetic library, and prints SQLite's query plan for each.
///
/// Not part of `flutter test` (which only runs `test/`). Run with:
///
/// ```
/// flutter test benchmark/
/// ```
///
/// Timings vary by machine; compare runs on the same machine only.
///
/// Author: Paul Snow
/// Since: 0.0.0
const _mediaItems = 20000;
const _ripAlbums = 2000;
const _tracksPerAlbum = 12;
const _runs = 5;

void main() {
  late AppDatabase db;

  setUpAll(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await _seed(db);
  });

  tearDownAll(() => db.close());

  test('collection and rips query timings', () async {
    final repo = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    final albumIds = List.generate(_ripAlbums, _albumId);

    final results = <String, int>{
      'DAO watchByStatus(owned) first emission': await _median(
          () => db.mediaItemsDao.watchByStatus(OwnershipStatus.owned).first),
      'Repository watchByStatus(owned) incl. JSON mapping': await _median(
          () => repo.watchByStatus(OwnershipStatus.owned).first),
      'getTracksForAlbum x $_ripAlbums (rips table, per album)': await _median(
          () async {
        for (final id in albumIds) {
          await db.ripLibraryDao.getTracksForAlbum(id);
        }
      }),
      'watchAllTracksByAlbum first emission (one query)': await _median(
          () => db.ripLibraryDao.watchAllTracksByAlbum().first),
      'watchRippedMediaItemIds first emission': await _median(
          () => db.ripLibraryDao.watchRippedMediaItemIds().first),
    };

    // ignore: avoid_print
    print('\n$_mediaItems media items, $_ripAlbums rip albums, '
        '${_ripAlbums * _tracksPerAlbum} tracks; median of $_runs runs\n');
    for (final e in results.entries) {
      // ignore: avoid_print
      print('${e.value.toString().padLeft(7)} ms  ${e.key}');
    }

    for (final sql in [
      "SELECT * FROM media_items WHERE ownership_status = 'owned' "
          'AND deleted = 0 ORDER BY date_added DESC',
      "SELECT * FROM rip_tracks WHERE rip_album_id = 'album-1' "
          'ORDER BY disc_number, track_number',
      "SELECT * FROM rip_albums WHERE media_item_id = 'item-1'",
    ]) {
      final plan = await db.customSelect('EXPLAIN QUERY PLAN $sql').get();
      // ignore: avoid_print
      print('\nPLAN $sql\n  '
          '${plan.map((r) => r.data['detail']).join('\n  ')}');
    }

    expect(
      (await db.mediaItemsDao.watchByStatus(OwnershipStatus.owned).first)
          .length,
      _mediaItems * 9 ~/ 10,
    );
    expect(await db.ripLibraryDao.getTracksForAlbum(albumIds.first),
        hasLength(_tracksPerAlbum));
  }, timeout: const Timeout(Duration(minutes: 10)));
}

String _albumId(int i) => 'album-$i';

Future<int> _median(Future<void> Function() body) async {
  await body(); // warm-up
  final times = <int>[];
  for (var i = 0; i < _runs; i++) {
    final sw = Stopwatch()..start();
    await body();
    times.add(sw.elapsedMilliseconds);
  }
  times.sort();
  return times[_runs ~/ 2];
}

/// 20,000 items (90% owned, 10% wishlist) with realistic JSON payloads,
/// and 2,000 rip albums of 12 tracks, half of them linked to an item.
Future<void> _seed(AppDatabase db) async {
  const types = ['film', 'tv', 'music', 'book', 'game'];
  final extra = jsonEncode({
    'tracks': List.generate(12, (t) => {'n': t + 1, 'title': 'Track $t'}),
    'label': 'Some Label',
    'catalogue': 'CAT-0001',
  });
  final now = DateTime(2026).millisecondsSinceEpoch;

  await db.batch((b) {
    b.insertAll(db.mediaItemsTable, [
      for (var i = 0; i < _mediaItems; i++)
        MediaItemsTableCompanion.insert(
          id: 'item-$i',
          barcode: (5000000000000 + i).toString(),
          barcodeType: 'ean13',
          mediaType: types[i % types.length],
          title: 'Title $i',
          genres: const Value('["Rock","Jazz"]'),
          extraMetadata: Value(extra),
          dateAdded: now - i * 1000,
          dateScanned: now - i * 1000,
          updatedAt: now,
          ownershipStatus: Value(i % 10 == 0
              ? OwnershipStatus.wishlist.dbValue
              : OwnershipStatus.owned.dbValue),
        ),
    ]);
    b.insertAll(db.ripAlbumsTable, [
      for (var a = 0; a < _ripAlbums; a++)
        RipAlbumsTableCompanion.insert(
          id: _albumId(a),
          libraryPath: '/music/album-$a',
          trackCount: _tracksPerAlbum,
          totalSizeBytes: 400000000,
          mediaItemId: Value(a.isEven ? 'item-${a * 3}' : null),
          lastScannedAt: now,
          updatedAt: now,
        ),
    ]);
    b.insertAll(db.ripTracksTable, [
      for (var a = 0; a < _ripAlbums; a++)
        for (var t = 1; t <= _tracksPerAlbum; t++)
          RipTracksTableCompanion.insert(
            id: 'track-$a-$t',
            ripAlbumId: _albumId(a),
            trackNumber: t,
            filePath: '/music/album-$a/$t.flac',
            fileSizeBytes: 30000000,
            updatedAt: now,
            accurateripStatus: Value(t.isEven ? 'verified' : null),
          ),
    ]);
  });
}
