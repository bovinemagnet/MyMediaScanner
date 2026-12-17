import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/local/dao/rip_library_dao.dart';

void main() {
  late AppDatabase db;
  late RipLibraryDao dao;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dao = db.ripLibraryDao;
  });

  tearDown(() => db.close());

  /// Helper to insert a media item (required by foreign key).
  Future<void> insertMediaItem(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.mediaItemsTable).insert(MediaItemsTableCompanion(
          id: Value(id),
          barcode: Value('barcode-$id'),
          barcodeType: const Value('ean13'),
          mediaType: const Value('music'),
          title: Value('Item $id'),
          dateAdded: Value(now),
          dateScanned: Value(now),
          updatedAt: Value(now),
        ));
  }

  group('RipLibraryDao', () {
    test('insert album and query by mediaItemId', () async {
      await insertMediaItem('item-1');

      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/Album'),
        artist: const Value('Test Artist'),
        albumTitle: const Value('Test Album'),
        trackCount: const Value(10),
        totalSizeBytes: const Value(500000000),
        mediaItemId: const Value('item-1'),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      final result = await dao.watchByMediaItemId('item-1').first;
      expect(result, isNotNull);
      expect(result!.id, 'rip-1');
      expect(result.artist, 'Test Artist');
      expect(result.albumTitle, 'Test Album');
      expect(result.trackCount, 10);
      expect(result.mediaItemId, 'item-1');
    });

    test('insert album and tracks, then query tracks', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/Album'),
        trackCount: const Value(2),
        totalSizeBytes: const Value(100000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      await dao.insertTracks([
        RipTracksTableCompanion(
          id: const Value('track-1'),
          ripAlbumId: const Value('rip-1'),
          trackNumber: const Value(1),
          title: const Value('Track One'),
          filePath: const Value('/music/track1.flac'),
          fileSizeBytes: const Value(50000000),
          updatedAt: Value(now),
        ),
        RipTracksTableCompanion(
          id: const Value('track-2'),
          ripAlbumId: const Value('rip-1'),
          trackNumber: const Value(2),
          title: const Value('Track Two'),
          filePath: const Value('/music/track2.flac'),
          fileSizeBytes: const Value(50000000),
          updatedAt: Value(now),
        ),
      ]);

      final tracks = await dao.getTracksForAlbum('rip-1');
      expect(tracks.length, 2);
      expect(tracks[0].title, 'Track One');
      expect(tracks[1].title, 'Track Two');
    });

    test('updateAlbum persists new artist and album title', () async {
      await insertMediaItem('item-1');
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-edit'),
        libraryPath: const Value('Old Artist/Old Album'),
        artist: const Value('Old Artist'),
        albumTitle: const Value('Old Album'),
        barcode: const Value('00001'),
        trackCount: const Value(10),
        discCount: const Value(1),
        totalSizeBytes: const Value(100),
        mediaItemId: const Value('item-1'),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      // Mirrors what RipLibraryRepositoryImpl.updateAlbum builds.
      await dao.updateAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-edit'),
        libraryPath: const Value('Old Artist/Old Album'),
        artist: const Value('New Artist'),
        albumTitle: const Value('New Album'),
        barcode: const Value('00001'),
        trackCount: const Value(10),
        discCount: const Value(1),
        totalSizeBytes: const Value(100),
        mediaItemId: const Value('item-1'),
        cueFilePath: const Value(null),
        gnudbDiscId: const Value(null),
        lastScannedAt: Value(now),
        updatedAt: Value(now + 1000),
      ));

      final result =
          await (db.select(db.ripAlbumsTable)
                ..where((t) => t.id.equals('rip-edit')))
              .getSingleOrNull();
      expect(result, isNotNull);
      expect(result!.artist, 'New Artist');
      expect(result.albumTitle, 'New Album');
      expect(result.updatedAt, now + 1000);
    });

    test('updateAlbum clears artist and album title when set to null',
        () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-clear'),
        libraryPath: const Value('Artist/Album'),
        artist: const Value('Some Artist'),
        albumTitle: const Value('Some Album'),
        trackCount: const Value(3),
        totalSizeBytes: const Value(50),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      await dao.updateAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-clear'),
        libraryPath: const Value('Artist/Album'),
        artist: const Value(null),
        albumTitle: const Value(null),
        barcode: const Value(null),
        trackCount: const Value(3),
        discCount: const Value(1),
        totalSizeBytes: const Value(50),
        mediaItemId: const Value(null),
        cueFilePath: const Value(null),
        gnudbDiscId: const Value(null),
        lastScannedAt: Value(now),
        updatedAt: Value(now + 500),
      ));

      final result =
          await (db.select(db.ripAlbumsTable)
                ..where((t) => t.id.equals('rip-clear')))
              .getSingleOrNull();
      expect(result, isNotNull);
      expect(result!.artist, isNull);
      expect(result.albumTitle, isNull);
    });

    test('updateAlbum works when the album has no linked media item',
        () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-orphan'),
        libraryPath: const Value('Artist/Orphan'),
        artist: const Value('Orphan'),
        albumTitle: const Value('Orphan Album'),
        trackCount: const Value(1),
        totalSizeBytes: const Value(10),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
        // No mediaItemId — common case for freshly scanned rips.
      ));

      await dao.updateAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-orphan'),
        libraryPath: const Value('Artist/Orphan'),
        artist: const Value('Edited'),
        albumTitle: const Value('Edited Album'),
        barcode: const Value(null),
        trackCount: const Value(1),
        discCount: const Value(1),
        totalSizeBytes: const Value(10),
        mediaItemId: const Value(null),
        cueFilePath: const Value(null),
        gnudbDiscId: const Value(null),
        lastScannedAt: Value(now),
        updatedAt: Value(now + 250),
      ));

      final result =
          await (db.select(db.ripAlbumsTable)
                ..where((t) => t.id.equals('rip-orphan')))
              .getSingleOrNull();
      expect(result, isNotNull);
      expect(result!.artist, 'Edited');
      expect(result.albumTitle, 'Edited Album');
    });

    test('updateTrackTitle persists a new title and clears it for null',
        () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-trk'),
        libraryPath: const Value('Artist/Track Album'),
        trackCount: const Value(1),
        totalSizeBytes: const Value(10),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));
      await dao.insertTracks([
        RipTracksTableCompanion(
          id: const Value('trk-1'),
          ripAlbumId: const Value('rip-trk'),
          trackNumber: const Value(1),
          title: const Value('Old Track Title'),
          filePath: const Value('/music/trk.flac'),
          fileSizeBytes: const Value(10),
          updatedAt: Value(now),
        ),
      ]);

      await dao.updateTrackTitle('trk-1', 'New Track Title');
      var row = await (db.select(db.ripTracksTable)
            ..where((t) => t.id.equals('trk-1')))
          .getSingleOrNull();
      expect(row?.title, 'New Track Title');

      await dao.updateTrackTitle('trk-1', null);
      row = await (db.select(db.ripTracksTable)
            ..where((t) => t.id.equals('trk-1')))
          .getSingleOrNull();
      expect(row?.title, isNull);
    });

    test('soft-delete album filters it from watchAll', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/Album'),
        trackCount: const Value(5),
        totalSizeBytes: const Value(250000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      // Before soft delete
      var albums = await dao.watchAll().first;
      expect(albums.length, 1);

      // After soft delete
      await dao.softDeleteAlbum('rip-1', now + 1000);
      albums = await dao.watchAll().first;
      expect(albums, isEmpty);
    });

    test('track hard-delete on re-scan', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/Album'),
        trackCount: const Value(1),
        totalSizeBytes: const Value(50000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      await dao.insertTracks([
        RipTracksTableCompanion(
          id: const Value('track-old'),
          ripAlbumId: const Value('rip-1'),
          trackNumber: const Value(1),
          title: const Value('Old Track'),
          filePath: const Value('/music/old.flac'),
          fileSizeBytes: const Value(50000000),
          updatedAt: Value(now),
        ),
      ]);

      // Verify old track exists
      var tracks = await dao.getTracksForAlbum('rip-1');
      expect(tracks.length, 1);
      expect(tracks.first.id, 'track-old');

      // Hard-delete old tracks and insert new ones (re-scan)
      await dao.deleteTracksForAlbum('rip-1');
      await dao.insertTracks([
        RipTracksTableCompanion(
          id: const Value('track-new'),
          ripAlbumId: const Value('rip-1'),
          trackNumber: const Value(1),
          title: const Value('New Track'),
          filePath: const Value('/music/new.flac'),
          fileSizeBytes: const Value(50000000),
          updatedAt: Value(now + 1000),
        ),
      ]);

      tracks = await dao.getTracksForAlbum('rip-1');
      expect(tracks.length, 1);
      expect(tracks.first.id, 'track-new');
      expect(tracks.first.title, 'New Track');
    });

    test('watchRippedMediaItemIds returns linked item IDs', () async {
      await insertMediaItem('item-1');
      await insertMediaItem('item-2');

      final now = DateTime.now().millisecondsSinceEpoch;

      // Album linked to item-1
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist1/Album1'),
        trackCount: const Value(5),
        totalSizeBytes: const Value(250000000),
        mediaItemId: const Value('item-1'),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      // Album not linked
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-2'),
        libraryPath: const Value('Artist2/Album2'),
        trackCount: const Value(8),
        totalSizeBytes: const Value(400000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      final ids = await dao.watchRippedMediaItemIds().first;
      expect(ids, contains('item-1'));
      expect(ids, isNot(contains('item-2')));
      expect(ids.length, 1);
    });

    test('linkToMediaItem and unlinkFromMediaItem', () async {
      await insertMediaItem('item-1');

      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/Album'),
        trackCount: const Value(5),
        totalSizeBytes: const Value(250000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      // Link
      await dao.linkToMediaItem('rip-1', 'item-1');
      var result = await dao.watchByMediaItemId('item-1').first;
      expect(result, isNotNull);
      expect(result!.mediaItemId, 'item-1');

      // Unlink
      await dao.unlinkFromMediaItem('rip-1');
      result = await dao.watchByMediaItemId('item-1').first;
      expect(result, isNull);
    });

    test('getByLibraryPath returns album matching path', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Pink Floyd/DSOTM'),
        trackCount: const Value(10),
        totalSizeBytes: const Value(500000000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      final result = await dao.getByLibraryPath('Pink Floyd/DSOTM');
      expect(result, isNotNull);
      expect(result!.id, 'rip-1');

      final noResult = await dao.getByLibraryPath('Nonexistent/Path');
      expect(noResult, isNull);
    });

    group('getUnanalysedAlbumIds', () {
      test('returns albums with at least one unchecked track', () async {
        final now = DateTime.now().millisecondsSinceEpoch;

        // Album with one unchecked track
        await dao.insertAlbum(RipAlbumsTableCompanion(
          id: const Value('rip-1'),
          libraryPath: const Value('Artist/Album1'),
          trackCount: const Value(1),
          totalSizeBytes: const Value(50000000),
          lastScannedAt: Value(now),
          updatedAt: Value(now),
        ));
        await dao.insertTracks([
          RipTracksTableCompanion(
            id: const Value('track-1'),
            ripAlbumId: const Value('rip-1'),
            trackNumber: const Value(1),
            filePath: const Value('/music/track1.flac'),
            fileSizeBytes: const Value(50000000),
            updatedAt: Value(now),
            // qualityCheckedAt not set — null
          ),
        ]);

        final ids = await dao.getUnanalysedAlbumIds();
        expect(ids, contains('rip-1'));
        expect(ids.length, 1);
      });

      test('excludes albums where all tracks are quality-checked', () async {
        final now = DateTime.now().millisecondsSinceEpoch;

        await dao.insertAlbum(RipAlbumsTableCompanion(
          id: const Value('rip-1'),
          libraryPath: const Value('Artist/Album1'),
          trackCount: const Value(1),
          totalSizeBytes: const Value(50000000),
          lastScannedAt: Value(now),
          updatedAt: Value(now),
        ));
        await dao.insertTracks([
          RipTracksTableCompanion(
            id: const Value('track-1'),
            ripAlbumId: const Value('rip-1'),
            trackNumber: const Value(1),
            filePath: const Value('/music/track1.flac'),
            fileSizeBytes: const Value(50000000),
            updatedAt: Value(now),
          ),
        ]);

        // Mark the track as quality-checked
        await dao.updateTrackQuality('track-1', qualityCheckedAt: now);

        final ids = await dao.getUnanalysedAlbumIds();
        expect(ids, isEmpty);
      });

      test('excludes soft-deleted albums', () async {
        final now = DateTime.now().millisecondsSinceEpoch;

        await dao.insertAlbum(RipAlbumsTableCompanion(
          id: const Value('rip-1'),
          libraryPath: const Value('Artist/Album1'),
          trackCount: const Value(1),
          totalSizeBytes: const Value(50000000),
          lastScannedAt: Value(now),
          updatedAt: Value(now),
        ));
        await dao.insertTracks([
          RipTracksTableCompanion(
            id: const Value('track-1'),
            ripAlbumId: const Value('rip-1'),
            trackNumber: const Value(1),
            filePath: const Value('/music/track1.flac'),
            fileSizeBytes: const Value(50000000),
            updatedAt: Value(now),
          ),
        ]);

        // Soft-delete the album
        await dao.softDeleteAlbum('rip-1', now + 1000);

        final ids = await dao.getUnanalysedAlbumIds();
        expect(ids, isEmpty);
      });

      test('returns only albums with at least one unchecked track when mixed',
          () async {
        final now = DateTime.now().millisecondsSinceEpoch;

        // Album with one unchecked track
        await dao.insertAlbum(RipAlbumsTableCompanion(
          id: const Value('rip-unanalysed'),
          libraryPath: const Value('Artist/Unanalysed'),
          trackCount: const Value(1),
          totalSizeBytes: const Value(50000000),
          lastScannedAt: Value(now),
          updatedAt: Value(now),
        ));
        await dao.insertTracks([
          RipTracksTableCompanion(
            id: const Value('track-unchecked'),
            ripAlbumId: const Value('rip-unanalysed'),
            trackNumber: const Value(1),
            filePath: const Value('/music/unchecked.flac'),
            fileSizeBytes: const Value(50000000),
            updatedAt: Value(now),
          ),
        ]);

        // Album fully analysed
        await dao.insertAlbum(RipAlbumsTableCompanion(
          id: const Value('rip-analysed'),
          libraryPath: const Value('Artist/Analysed'),
          trackCount: const Value(1),
          totalSizeBytes: const Value(50000000),
          lastScannedAt: Value(now),
          updatedAt: Value(now),
        ));
        await dao.insertTracks([
          RipTracksTableCompanion(
            id: const Value('track-checked'),
            ripAlbumId: const Value('rip-analysed'),
            trackNumber: const Value(1),
            filePath: const Value('/music/checked.flac'),
            fileSizeBytes: const Value(50000000),
            updatedAt: Value(now),
          ),
        ]);
        await dao.updateTrackQuality('track-checked', qualityCheckedAt: now);

        final ids = await dao.getUnanalysedAlbumIds();
        expect(ids, contains('rip-unanalysed'));
        expect(ids, isNot(contains('rip-analysed')));
        expect(ids.length, 1);
      });
    });

    group('watchTracksByMediaItem', () {
      /// Seeds three linked albums plus one unlinked and one soft-deleted
      /// album, mirroring the per-item path the quality cache used to take.
      Future<void> seedFixture() async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await insertMediaItem('item-1');
        await insertMediaItem('item-2');
        await insertMediaItem('item-3');

        Future<void> insertAlbum(String id, String? mediaItemId) =>
            dao.insertAlbum(RipAlbumsTableCompanion(
              id: Value(id),
              libraryPath: Value('Artist/$id'),
              trackCount: const Value(2),
              totalSizeBytes: const Value(1000),
              mediaItemId: Value(mediaItemId),
              lastScannedAt: Value(now),
              updatedAt: Value(now),
            ));

        await insertAlbum('rip-1', 'item-1');
        await insertAlbum('rip-2', 'item-2');
        await insertAlbum('rip-3', 'item-3');
        await insertAlbum('rip-unlinked', null);

        RipTracksTableCompanion track(
          String id,
          String albumId,
          int trackNumber,
        ) =>
            RipTracksTableCompanion(
              id: Value(id),
              ripAlbumId: Value(albumId),
              trackNumber: Value(trackNumber),
              filePath: Value('/music/$id.flac'),
              fileSizeBytes: const Value(100),
              updatedAt: Value(now),
            );

        await dao.insertTracks([
          track('t1a', 'rip-1', 1),
          track('t1b', 'rip-1', 2),
          track('t2a', 'rip-2', 1),
          track('t3a', 'rip-3', 1),
          track('tu', 'rip-unlinked', 1),
        ]);
      }

      test('groups tracks by linked media item id', () async {
        await seedFixture();

        final grouped = await dao.watchTracksByMediaItem().first;

        expect(grouped.keys, unorderedEquals(['item-1', 'item-2', 'item-3']));
        expect(grouped['item-1']!.map((t) => t.id), ['t1a', 't1b']);
        expect(grouped['item-2']!.map((t) => t.id), ['t2a']);
        expect(grouped['item-3']!.map((t) => t.id), ['t3a']);
      });

      test('excludes tracks of unlinked albums', () async {
        await seedFixture();

        final grouped = await dao.watchTracksByMediaItem().first;

        final allIds =
            grouped.values.expand((tracks) => tracks.map((t) => t.id));
        expect(allIds, isNot(contains('tu')));
      });

      test('excludes soft-deleted albums', () async {
        await seedFixture();
        final now = DateTime.now().millisecondsSinceEpoch;
        await dao.softDeleteAlbum('rip-2', now + 1000);

        final grouped = await dao.watchTracksByMediaItem().first;

        expect(grouped.keys, unorderedEquals(['item-1', 'item-3']));
      });

      test('matches the per-item album + tracks path', () async {
        await seedFixture();
        final now = DateTime.now().millisecondsSinceEpoch;
        // Give the tracks distinguishable quality data.
        await dao.updateTrackQuality('t1a',
            arStatus: 'verified', qualityCheckedAt: now);
        await dao.updateTrackQuality('t2a',
            arStatus: 'mismatch', clickCount: 3, qualityCheckedAt: now);

        final grouped = await dao.watchTracksByMediaItem().first;

        // Old N+1 path: per item, watchByMediaItemId then getTracksForAlbum.
        for (final itemId in ['item-1', 'item-2', 'item-3']) {
          final album = await dao.watchByMediaItemId(itemId).first;
          final perItemTracks = await dao.getTracksForAlbum(album!.id);
          expect(grouped[itemId], perItemTracks,
              reason: 'bulk query should match per-item path for $itemId');
        }
      });
    });

    group('updateTrackQuality preserves unspecified columns', () {
      test(
        'partial update of qualityCheckedAt does not clobber existing log-derived metrics',
        () async {
          // Regression test for the bug where every named arg was wrapped
          // unconditionally in `Value(arg)` — passing `null` then meant
          // "set to NULL" rather than "leave alone", so a follow-up
          // partial update wiped previously-recorded peakLevel/clickCount/
          // CRCs. The fix uses `Value.absent()` for null args.
          final now = DateTime.now().millisecondsSinceEpoch;

          await dao.insertAlbum(RipAlbumsTableCompanion(
            id: const Value('rip-1'),
            libraryPath: const Value('Artist/Album1'),
            trackCount: const Value(1),
            totalSizeBytes: const Value(50000000),
            lastScannedAt: Value(now),
            updatedAt: Value(now),
          ));
          await dao.insertTracks([
            RipTracksTableCompanion(
              id: const Value('track-1'),
              ripAlbumId: const Value('rip-1'),
              trackNumber: const Value(1),
              filePath: const Value('/music/track1.flac'),
              fileSizeBytes: const Value(50000000),
              updatedAt: Value(now),
            ),
          ]);

          // First call: log parser fills in quality metrics.
          await dao.updateTrackQuality(
            'track-1',
            peakLevel: -0.123,
            trackQuality: 99.7,
            copyCrc: 'CAFEBABE',
            ripLogSource: 'EAC',
            arCrcV1: 'DEADBEEF',
            arCrcV2: 'BEEFDEAD',
          );

          // Second call: AccurateRip path can't run, so only arStatus and
          // qualityCheckedAt get set. The log-derived metrics from the
          // first call must survive.
          await dao.updateTrackQuality(
            'track-1',
            arStatus: 'not_checked',
            qualityCheckedAt: now,
          );

          final tracks = await dao.getTracksForAlbum('rip-1');
          final track = tracks.single;

          expect(track.peakLevel, closeTo(-0.123, 1e-9));
          expect(track.trackQuality, closeTo(99.7, 1e-9));
          expect(track.copyCrc, 'CAFEBABE');
          expect(track.ripLogSource, 'EAC');
          expect(track.accurateripCrcV1, 'DEADBEEF');
          expect(track.accurateripCrcV2, 'BEEFDEAD');
          expect(track.accurateripStatus, 'not_checked');
          expect(track.qualityCheckedAt, now);
        },
      );

      test(
        'partitioned defect counts and aggregate confidence round-trip and survive partial updates',
        () async {
          // Regression coverage for the audio_defect_detector 0.2.0 swap:
          // updateTrackQuality must persist all four DefectType counts +
          // defectConfidence, and a follow-on partial update that only
          // touches AR fields must not clobber them.
          final now = DateTime.now().millisecondsSinceEpoch;

          await dao.insertAlbum(RipAlbumsTableCompanion(
            id: const Value('rip-defects'),
            libraryPath: const Value('Artist/Defects'),
            trackCount: const Value(1),
            totalSizeBytes: const Value(50000000),
            lastScannedAt: Value(now),
            updatedAt: Value(now),
          ));
          await dao.insertTracks([
            RipTracksTableCompanion(
              id: const Value('track-1'),
              ripAlbumId: const Value('rip-defects'),
              trackNumber: const Value(1),
              filePath: const Value('/music/track1.flac'),
              fileSizeBytes: const Value(50000000),
              updatedAt: Value(now),
            ),
          ]);

          // First call: detector partition fills in every count plus
          // aggregate confidence.
          await dao.updateTrackQuality(
            'track-1',
            arStatus: 'not_found',
            clickCount: 4,
            popCount: 2,
            clippingCount: 1,
            dropoutCount: 0,
            defectConfidence: 0.62,
            qualityCheckedAt: now,
          );

          var tracks = await dao.getTracksForAlbum('rip-defects');
          expect(tracks.single.clickCount, 4);
          expect(tracks.single.popCount, 2);
          expect(tracks.single.clippingCount, 1);
          expect(tracks.single.dropoutCount, 0);
          expect(tracks.single.defectConfidence, closeTo(0.62, 1e-9));

          // Second call: a later AR-only update must leave defect data
          // alone (Value.absent() vs. Value(null) regression).
          await dao.updateTrackQuality(
            'track-1',
            arStatus: 'mismatch',
            arCrcV1: 'AAAA1111',
            arCrcV2: 'BBBB2222',
          );

          tracks = await dao.getTracksForAlbum('rip-defects');
          final track = tracks.single;
          expect(track.accurateripStatus, 'mismatch');
          expect(track.clickCount, 4);
          expect(track.popCount, 2);
          expect(track.clippingCount, 1);
          expect(track.dropoutCount, 0);
          expect(track.defectConfidence, closeTo(0.62, 1e-9));
        },
      );
    });

    // #131: re-scan used to delete every track and insert replacements
    // with fresh ids, which orphaned playlist entries (or cascaded them
    // away with foreign keys on) even for an unchanged album.
    group('updateAlbumAndReplaceTracks keeps stable track ids', () {
      late int now;

      RipAlbumsTableCompanion album() => RipAlbumsTableCompanion(
            id: const Value('rip-1'),
            libraryPath: const Value('Artist/Album'),
            trackCount: const Value(2),
            totalSizeBytes: const Value(100),
            lastScannedAt: Value(now),
            updatedAt: Value(now),
          );

      RipTracksTableCompanion track(
        String id,
        int number,
        String path, {
        String? title,
        int size = 50,
        int disc = 1,
      }) =>
          RipTracksTableCompanion(
            id: Value(id),
            ripAlbumId: const Value('rip-1'),
            discNumber: Value(disc),
            trackNumber: Value(number),
            title: Value(title),
            filePath: Value(path),
            fileSizeBytes: Value(size),
            updatedAt: Value(now),
          );

      setUp(() async {
        now = DateTime.now().millisecondsSinceEpoch;
        await dao.insertAlbumWithTracks(album(), [
          track('t1', 1, '/m/01.flac', title: 'One'),
          track('t2', 2, '/m/02.flac', title: 'Two'),
        ]);
      });

      test('an unchanged rescan keeps ids and playlist membership', () async {
        await db.playlistDao.insertPlaylist(PlaylistsTableCompanion(
          id: const Value('p1'),
          name: const Value('Mix'),
          createdAt: Value(now),
          updatedAt: Value(now),
        ));
        await db.playlistDao.insertPlaylistTracks([
          PlaylistTracksTableCompanion(
            id: const Value('pt1'),
            playlistId: const Value('p1'),
            ripTrackId: const Value('t2'),
            sortOrder: const Value(0),
            addedAt: Value(now),
          ),
        ]);

        // The scanner allocates fresh ids for every track it finds.
        await dao.updateAlbumAndReplaceTracks(album(), [
          track('new-1', 1, '/m/01.flac', title: 'One'),
          track('new-2', 2, '/m/02.flac', title: 'Two'),
        ]);

        final ids = (await dao.getTracksForAlbum('rip-1')).map((t) => t.id);
        expect(ids, unorderedEquals(['t1', 't2']));
        final inPlaylist = await db.playlistDao.getRipTracksForPlaylist('p1');
        expect(inPlaylist.map((t) => t.id), ['t2']);
      });

      test('a rescan keeps quality analysis and refreshes scan fields',
          () async {
        await dao.updateTrackQuality('t1',
            arStatus: 'verified', peakLevel: 0.9, clickCount: 3);

        await dao.updateAlbumAndReplaceTracks(album(), [
          track('new-1', 1, '/m/01.flac', title: 'One (Remaster)'),
          track('new-2', 2, '/m/02.flac', title: 'Two'),
        ]);

        final t1 = (await dao.getTracksForAlbum('rip-1'))
            .singleWhere((t) => t.id == 't1');
        expect(t1.title, 'One (Remaster)');
        expect(t1.accurateripStatus, 'verified');
        expect(t1.peakLevel, 0.9);
        expect(t1.clickCount, 3);
      });

      test('new tracks are inserted and missing tracks removed', () async {
        await dao.updateAlbumAndReplaceTracks(album(), [
          track('new-1', 1, '/m/01.flac', title: 'One'),
          track('new-3', 3, '/m/03.flac', title: 'Three'),
        ]);

        final ids = (await dao.getTracksForAlbum('rip-1')).map((t) => t.id);
        expect(ids, unorderedEquals(['t1', 'new-3']));
      });

      test('CUE tracks sharing one file are matched by disc and number',
          () async {
        await dao.updateAlbumAndReplaceTracks(album(), [
          track('c1', 1, '/m/image.flac'),
          track('c2', 2, '/m/image.flac'),
        ]);
        final first = {
          for (final t in await dao.getTracksForAlbum('rip-1'))
            t.trackNumber: t.id,
        };

        await dao.updateAlbumAndReplaceTracks(album(), [
          track('c1-again', 1, '/m/image.flac'),
          track('c2-again', 2, '/m/image.flac'),
        ]);
        final second = {
          for (final t in await dao.getTracksForAlbum('rip-1'))
            t.trackNumber: t.id,
        };

        expect(second, first);
      });
    });
  });

  group('watchAllTracksByAlbum', () {
    // The rips table plays and queues albums from this stream, so each
    // album's tracks must come back in disc and track order, whatever
    // order they were stored in.
    test('returns each album in disc then track order', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await dao.insertAlbum(RipAlbumsTableCompanion(
        id: const Value('rip-1'),
        libraryPath: const Value('Artist/rip-1'),
        trackCount: const Value(4),
        totalSizeBytes: const Value(1000),
        lastScannedAt: Value(now),
        updatedAt: Value(now),
      ));

      RipTracksTableCompanion track(String id, int disc, int number) =>
          RipTracksTableCompanion(
            id: Value(id),
            ripAlbumId: const Value('rip-1'),
            discNumber: Value(disc),
            trackNumber: Value(number),
            filePath: Value('/music/$id.flac'),
            fileSizeBytes: const Value(100),
            updatedAt: Value(now),
          );

      await dao.insertTracks([
        track('d2t1', 2, 1),
        track('d1t2', 1, 2),
        track('d2t2', 2, 2),
        track('d1t1', 1, 1),
      ]);

      final grouped = await dao.watchAllTracksByAlbum().first;

      expect(grouped['rip-1']!.map((t) => t.id),
          ['d1t1', 'd1t2', 'd2t1', 'd2t2']);
    });
  });
}
