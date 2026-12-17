import 'package:drift/drift.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/local/database/tables/rip_albums_table.dart';
import 'package:mymediascanner/data/local/database/tables/rip_tracks_table.dart';

part 'rip_library_dao.g.dart';

@DriftAccessor(tables: [RipAlbumsTable, RipTracksTable])
class RipLibraryDao extends DatabaseAccessor<AppDatabase>
    with _$RipLibraryDaoMixin {
  RipLibraryDao(super.db);

  /// Stream of all non-deleted rip albums.
  Stream<List<RipAlbumsTableData>> watchAll() {
    return (select(ripAlbumsTable)
          ..where((t) => t.deleted.equals(0))
          ..orderBy([(t) => OrderingTerm.asc(t.albumTitle)]))
        .watch();
  }

  /// Stream of a single rip album linked to a media item.
  Stream<RipAlbumsTableData?> watchByMediaItemId(String mediaItemId) {
    return (select(ripAlbumsTable)
          ..where((t) =>
              t.mediaItemId.equals(mediaItemId) & t.deleted.equals(0)))
        .watchSingleOrNull();
  }

  /// Get a rip album by its library path (for re-scan matching).
  Future<RipAlbumsTableData?> getByLibraryPath(String path) {
    return (select(ripAlbumsTable)
          ..where((t) => t.libraryPath.equals(path))
          ..limit(1))
        .getSingleOrNull();
  }

  /// Insert a new rip album.
  Future<void> insertAlbum(RipAlbumsTableCompanion companion) {
    return into(ripAlbumsTable).insert(companion);
  }

  /// Update an existing rip album.
  Future<void> updateAlbum(RipAlbumsTableCompanion companion) {
    return (update(ripAlbumsTable)
          ..where((t) => t.id.equals(companion.id.value)))
        .write(companion);
  }

  /// Soft-delete a rip album.
  Future<void> softDeleteAlbum(String id, int updatedAt) {
    return (update(ripAlbumsTable)..where((t) => t.id.equals(id))).write(
      RipAlbumsTableCompanion(
        deleted: const Value(1),
        updatedAt: Value(updatedAt),
      ),
    );
  }

  /// Get tracks for a non-deleted rip album.
  Future<List<RipTracksTableData>> getTracksForAlbum(String ripAlbumId) {
    return (select(ripTracksTable)
          ..where((t) => t.ripAlbumId.equals(ripAlbumId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.discNumber),
            (t) => OrderingTerm.asc(t.trackNumber),
          ]))
        .get();
  }

  /// Insert multiple tracks.
  Future<void> insertTracks(List<RipTracksTableCompanion> companions) {
    return batch((b) {
      b.insertAll(ripTracksTable, companions);
    });
  }

  /// Atomically insert a brand-new album row together with its tracks.
  /// Wrapping both writes in a single transaction prevents the
  /// previously-possible orphan: a process crash between the
  /// `insertAlbum` and `insertTracks` calls left an album visible in
  /// the UI that fell over the moment the user pressed Play.
  Future<void> insertAlbumWithTracks(
    RipAlbumsTableCompanion album,
    List<RipTracksTableCompanion> tracks,
  ) {
    return transaction(() async {
      await into(ripAlbumsTable).insert(album);
      if (tracks.isNotEmpty) {
        await batch((b) {
          b.insertAll(ripTracksTable, tracks);
        });
      }
    });
  }

  /// Atomically update an existing album row and reconcile its tracks
  /// with the freshly-scanned [tracks]. Used by re-scan, in a single
  /// transaction so a crash mid-rescan can't leave the album with a
  /// half-updated track list.
  ///
  /// Tracks keep their id across re-scans (#131): playlist entries
  /// reference `rip_tracks.id`, so replacing an unchanged track with a
  /// new id silently dropped it from every playlist. An incoming track
  /// matches an existing one with the same file path, disc and track
  /// number (CUE tracks share a file, so the path alone is not enough).
  /// A match keeps its id and quality-analysis columns and has only its
  /// scan-derived columns refreshed; an unmatched incoming track is
  /// inserted with its own id; an existing track with no match is gone
  /// from disk and is deleted.
  Future<void> updateAlbumAndReplaceTracks(
    RipAlbumsTableCompanion album,
    List<RipTracksTableCompanion> tracks,
  ) {
    String key(String path, int disc, int number) =>
        '$path\u0000$disc\u0000$number';

    return transaction(() async {
      final albumId = album.id.value;
      await (update(
        ripAlbumsTable,
      )..where((t) => t.id.equals(albumId))).write(album);

      final existingIdByKey = <String, String>{
        for (final t in await getTracksForAlbum(albumId))
          key(t.filePath, t.discNumber, t.trackNumber): t.id,
      };
      final inserts = <RipTracksTableCompanion>[];
      for (final t in tracks) {
        final existingId = existingIdByKey.remove(
          key(
            t.filePath.value,
            t.discNumber.present ? t.discNumber.value : 1,
            t.trackNumber.value,
          ),
        );
        if (existingId == null) {
          inserts.add(t);
          continue;
        }
        await (update(
          ripTracksTable,
        )..where((r) => r.id.equals(existingId))).write(
          RipTracksTableCompanion(
            title: t.title,
            durationMs: t.durationMs,
            fileSizeBytes: t.fileSizeBytes,
            updatedAt: t.updatedAt,
            startMs: t.startMs,
            endMs: t.endMs,
          ),
        );
      }

      final removedIds = existingIdByKey.values.toList();
      if (removedIds.isNotEmpty) {
        await (delete(
          ripTracksTable,
        )..where((r) => r.id.isIn(removedIds))).go();
      }
      if (inserts.isNotEmpty) {
        await batch((b) {
          b.insertAll(ripTracksTable, inserts);
        });
      }
    });
  }

  /// Hard-delete all tracks for a rip album (used on re-scan).
  Future<void> deleteTracksForAlbum(String ripAlbumId) {
    return (delete(ripTracksTable)
          ..where((t) => t.ripAlbumId.equals(ripAlbumId)))
        .go();
  }

  /// Stream of media item IDs that have linked rip albums.
  Stream<Set<String>> watchRippedMediaItemIds() {
    final query = selectOnly(ripAlbumsTable)
      ..addColumns([ripAlbumsTable.mediaItemId])
      ..where(ripAlbumsTable.deleted.equals(0) &
          ripAlbumsTable.mediaItemId.isNotNull());
    return query.watch().map((rows) =>
        rows.map((row) => row.read(ripAlbumsTable.mediaItemId)!).toSet());
  }

  /// Stream of all tracks belonging to non-deleted rip albums that are
  /// linked to a media item, grouped by the linked media item ID.
  ///
  /// A single joined query replacing the per-item album + tracks lookups
  /// (N+1) previously used to derive rip quality status for the whole
  /// collection.
  Stream<Map<String, List<RipTracksTableData>>> watchTracksByMediaItem() {
    final query = select(ripTracksTable).join([
      innerJoin(
        ripAlbumsTable,
        ripAlbumsTable.id.equalsExp(ripTracksTable.ripAlbumId),
        useColumns: false,
      ),
    ])
      ..addColumns([ripAlbumsTable.mediaItemId])
      ..where(ripAlbumsTable.deleted.equals(0) &
          ripAlbumsTable.mediaItemId.isNotNull())
      ..orderBy([
        OrderingTerm.asc(ripTracksTable.discNumber),
        OrderingTerm.asc(ripTracksTable.trackNumber),
      ]);
    return query.watch().map((rows) {
      final grouped = <String, List<RipTracksTableData>>{};
      for (final row in rows) {
        final mediaItemId = row.read(ripAlbumsTable.mediaItemId)!;
        grouped
            .putIfAbsent(mediaItemId, () => <RipTracksTableData>[])
            .add(row.readTable(ripTracksTable));
      }
      return grouped;
    });
  }

  /// Stream of every track belonging to a non-deleted rip album, grouped
  /// by rip album ID. One query for the whole library — feeds the derived
  /// album-health model on the rips screen.
  Stream<Map<String, List<RipTracksTableData>>> watchAllTracksByAlbum() {
    final query = select(ripTracksTable).join([
      innerJoin(
        ripAlbumsTable,
        ripAlbumsTable.id.equalsExp(ripTracksTable.ripAlbumId),
        useColumns: false,
      ),
    ])
      ..where(ripAlbumsTable.deleted.equals(0))
      // Callers play and queue albums from this, so keep disc/track order
      // (served by idx_rip_tracks_album).
      ..orderBy([
        OrderingTerm.asc(ripTracksTable.ripAlbumId),
        OrderingTerm.asc(ripTracksTable.discNumber),
        OrderingTerm.asc(ripTracksTable.trackNumber),
      ]);
    return query.watch().map((rows) {
      final grouped = <String, List<RipTracksTableData>>{};
      for (final row in rows) {
        final track = row.readTable(ripTracksTable);
        grouped.putIfAbsent(track.ripAlbumId, () => []).add(track);
      }
      return grouped;
    });
  }

  /// Link a rip album to a media item.
  Future<void> linkToMediaItem(String ripAlbumId, String mediaItemId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return (update(ripAlbumsTable)..where((t) => t.id.equals(ripAlbumId)))
        .write(RipAlbumsTableCompanion(
      mediaItemId: Value(mediaItemId),
      updatedAt: Value(now),
    ));
  }

  /// Unlink a rip album from a media item.
  Future<void> unlinkFromMediaItem(String ripAlbumId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return (update(ripAlbumsTable)..where((t) => t.id.equals(ripAlbumId)))
        .write(RipAlbumsTableCompanion(
      mediaItemId: const Value(null),
      updatedAt: Value(now),
    ));
  }

  /// Update quality-related columns for a single track.
  ///
  /// Each named argument is treated as "leave alone" when null. Drift's
  /// `Value(null)` would otherwise mean "set this column to NULL", which
  /// caused a partial update such as `updateTrackQuality(id,
  /// arStatus: 'not_checked')` to clobber a previously-recorded
  /// `peakLevel`, `clickCount`, `arCrcV1/V2` etc.
  Future<void> updateTrackQuality(
    String trackId, {
    String? arStatus,
    int? arConfidence,
    String? arCrcV1,
    String? arCrcV2,
    double? peakLevel,
    double? trackQuality,
    String? copyCrc,
    int? clickCount,
    int? popCount,
    int? clippingCount,
    int? dropoutCount,
    double? defectConfidence,
    String? ripLogSource,
    int? qualityCheckedAt,
  }) {
    return (update(ripTracksTable)..where((t) => t.id.equals(trackId))).write(
      RipTracksTableCompanion(
        accurateripStatus:
            arStatus != null ? Value(arStatus) : const Value.absent(),
        accurateripConfidence:
            arConfidence != null ? Value(arConfidence) : const Value.absent(),
        accurateripCrcV1:
            arCrcV1 != null ? Value(arCrcV1) : const Value.absent(),
        accurateripCrcV2:
            arCrcV2 != null ? Value(arCrcV2) : const Value.absent(),
        peakLevel: peakLevel != null ? Value(peakLevel) : const Value.absent(),
        trackQuality:
            trackQuality != null ? Value(trackQuality) : const Value.absent(),
        copyCrc: copyCrc != null ? Value(copyCrc) : const Value.absent(),
        clickCount:
            clickCount != null ? Value(clickCount) : const Value.absent(),
        popCount: popCount != null ? Value(popCount) : const Value.absent(),
        clippingCount: clippingCount != null
            ? Value(clippingCount)
            : const Value.absent(),
        dropoutCount: dropoutCount != null
            ? Value(dropoutCount)
            : const Value.absent(),
        defectConfidence: defectConfidence != null
            ? Value(defectConfidence)
            : const Value.absent(),
        ripLogSource:
            ripLogSource != null ? Value(ripLogSource) : const Value.absent(),
        qualityCheckedAt: qualityCheckedAt != null
            ? Value(qualityCheckedAt)
            : const Value.absent(),
      ),
    );
  }

  /// Update the GnuDB Disc ID on an album.
  Future<void> updateGnudbDiscId(String ripAlbumId, String? discId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return (update(ripAlbumsTable)..where((t) => t.id.equals(ripAlbumId)))
        .write(RipAlbumsTableCompanion(
      gnudbDiscId: Value(discId),
      updatedAt: Value(now),
    ));
  }

  /// Update the title of a single track.
  Future<void> updateTrackTitle(String trackId, String? title) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return (update(ripTracksTable)..where((t) => t.id.equals(trackId))).write(
      RipTracksTableCompanion(
        title: Value(title),
        updatedAt: Value(now),
      ),
    );
  }

  /// Get all non-deleted rip albums (for matching).
  Future<List<RipAlbumsTableData>> getAllNonDeleted() {
    return (select(ripAlbumsTable)..where((t) => t.deleted.equals(0))).get();
  }

  /// Returns IDs of non-deleted albums that have at least one track
  /// without a quality check.
  Future<List<String>> getUnanalysedAlbumIds() async {
    final query = customSelect(
      'SELECT DISTINCT ra.id FROM rip_albums ra '
      'INNER JOIN rip_tracks rt ON rt.rip_album_id = ra.id '
      'WHERE ra.deleted = 0 AND rt.quality_checked_at IS NULL',
    );
    final rows = await query.get();
    return rows.map((row) => row.read<String>('id')).toList();
  }
}
