import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:mymediascanner/core/constants/app_constants.dart';
import 'package:mymediascanner/data/local/database/database_location.dart';
import 'package:mymediascanner/data/local/database/tables/media_items_table.dart';
import 'package:mymediascanner/data/local/database/tables/tags_table.dart';
import 'package:mymediascanner/data/local/database/tables/media_item_tags_table.dart';
import 'package:mymediascanner/data/local/database/tables/shelves_table.dart';
import 'package:mymediascanner/data/local/database/tables/shelf_items_table.dart';
import 'package:mymediascanner/data/local/database/tables/barcode_cache_table.dart';
import 'package:mymediascanner/data/local/database/tables/sync_log_table.dart';
import 'package:mymediascanner/data/local/database/tables/borrowers_table.dart';
import 'package:mymediascanner/data/local/database/tables/loans_table.dart';
import 'package:mymediascanner/data/local/database/tables/rip_albums_table.dart';
import 'package:mymediascanner/data/local/database/tables/rip_tracks_table.dart';
import 'package:mymediascanner/data/local/dao/media_items_dao.dart';
import 'package:mymediascanner/data/local/dao/tags_dao.dart';
import 'package:mymediascanner/data/local/dao/shelves_dao.dart';
import 'package:mymediascanner/data/local/dao/barcode_cache_dao.dart';
import 'package:mymediascanner/data/local/dao/sync_log_dao.dart';
import 'package:mymediascanner/data/local/dao/borrowers_dao.dart';
import 'package:mymediascanner/data/local/dao/loans_dao.dart';
import 'package:mymediascanner/data/local/dao/rip_library_dao.dart';
import 'package:mymediascanner/data/local/dao/batch_session_dao.dart';
import 'package:mymediascanner/data/local/database/tables/batch_sessions_table.dart';
import 'package:mymediascanner/data/local/database/tables/batch_queue_items_table.dart';
import 'package:mymediascanner/data/local/database/tables/playlists_table.dart';
import 'package:mymediascanner/data/local/database/tables/playlist_tracks_table.dart';
import 'package:mymediascanner/data/local/database/tables/locations_table.dart';
import 'package:mymediascanner/data/local/database/tables/series_table.dart';
import 'package:mymediascanner/data/local/dao/playlist_dao.dart';
import 'package:mymediascanner/data/local/dao/locations_dao.dart';
import 'package:mymediascanner/data/local/dao/series_dao.dart';
import 'package:mymediascanner/data/local/dao/tmdb_account_sync_dao.dart';
import 'package:mymediascanner/data/local/database/tables/tmdb_account_sync_items_table.dart';
import 'package:mymediascanner/data/local/dao/sync_conflicts_dao.dart';
import 'package:mymediascanner/data/local/database/tables/sync_conflicts_table.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    MediaItemsTable,
    TagsTable,
    MediaItemTagsTable,
    ShelvesTable,
    ShelfItemsTable,
    BarcodeCacheTable,
    SyncLogTable,
    BorrowersTable,
    LoansTable,
    RipAlbumsTable,
    RipTracksTable,
    BatchSessionsTable,
    BatchQueueItemsTable,
    PlaylistsTable,
    PlaylistTracksTable,
    LocationsTable,
    SeriesTable,
    // `TmdbAccountSyncItemsTable` is intentionally NOT replicated by
    // PostgreSQL sync — bridge state is per-device and re-derivable
    // by re-running the TMDB account import on a new device.
    TmdbAccountSyncItemsTable,
    SyncConflictsTable,
  ],
  daos: [
    MediaItemsDao,
    TagsDao,
    ShelvesDao,
    BarcodeCacheDao,
    SyncLogDao,
    BorrowersDao,
    LoansDao,
    RipLibraryDao,
    BatchSessionDao,
    PlaylistDao,
    LocationsDao,
    SeriesDao,
    TmdbAccountSyncDao,
    SyncConflictsDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
      : super(
          executor ??
              driftDatabase(
                name: AppConstants.databaseName,
                native: const DriftNativeOptions(
                  shareAcrossIsolates: true,
                  // Same file drift_flutter's default resolves to, but
                  // owned by DatabaseLocation so backup/restore use the
                  // identical path and a staged restore is applied
                  // before the file is opened.
                  databasePath: DatabaseLocation.openPath,
                ),
              ),
        );

  /// In-memory constructor for testing.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 27;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _createFts5Table(m);
          await _createIndexes();
        },
        onUpgrade: (m, from, to) async {
          // Run the whole upgrade atomically. Drift does not wrap
          // onUpgrade in a transaction, so an app killed mid-upgrade
          // used to leave the applied DDL committed while user_version
          // stayed at the old value — every subsequent open then re-ran
          // already-applied statements and failed with errors such as
          // `duplicate column name`, permanently blocking startup.
          // SQLite DDL is transactional, so rollback on crash is safe.
          await transaction(() => _runUpgrade(m, from));
        },
      );

  /// The step-by-step upgrade branches, run inside a transaction
  /// by `migration.onUpgrade`.
  Future<void> _runUpgrade(Migrator m, int from) async {
    if (from < 2) {
      await m.createTable(borrowersTable);
      await m.createTable(loansTable);
    }
    if (from < 3) {
      await m.addColumn(mediaItemsTable, mediaItemsTable.criticScore);
      await m.addColumn(mediaItemsTable, mediaItemsTable.criticSource);
    }
    if (from < 4) {
      await m.createTable(ripAlbumsTable);
      await m.createTable(ripTracksTable);
    }
    if (from < 6) {
      await _createFts5Table(m);
    }
    if (from < 7) {
      // The v1→v2 branch creates `loans` from the current Dart
      // definition, which already includes `due_at` — and a
      // half-applied earlier upgrade may have committed any of these
      // columns before crashing (observed in the wild at
      // user_version=6 with the v7–v10 branches already applied).
      // Guard on the live schema so re-runs are no-ops instead of
      // `duplicate column name` failures that block startup.
      await _addColumnIfMissing(m, loansTable, loansTable.dueAt);
      await m.createTable(batchSessionsTable);
      await m.createTable(batchQueueItemsTable);
      await _addColumnIfMissing(m, syncLogTable, syncLogTable.errorMessage);
      await _addColumnIfMissing(m, syncLogTable, syncLogTable.durationMs);
      await _addColumnIfMissing(m, syncLogTable, syncLogTable.direction);
      await _addColumnIfMissing(m, syncLogTable, syncLogTable.resolvedBy);
    }
    if (from < 8) {
      // Base indexes only: the tmdb_account_sync_items table (and its
      // indexes) don't exist until the v20 branch below runs.
      await _createBaseIndexes();
    }
    if (from < 9) {
      // The v1→v4 branch creates `rip_albums` at the current shape,
      // which already includes this column — see the v7 note above.
      await _addColumnIfMissing(
          m, ripAlbumsTable, ripAlbumsTable.cueFilePath);
    }
    if (from < 10) {
      await m.createTable(playlistsTable);
      await m.createTable(playlistTracksTable);
    }
    if (from < 12) {
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.ownershipStatus);
      await m.addColumn(mediaItemsTable, mediaItemsTable.condition);
      await m.addColumn(mediaItemsTable, mediaItemsTable.pricePaid);
      await m.addColumn(mediaItemsTable, mediaItemsTable.acquiredAt);
      await m.addColumn(mediaItemsTable, mediaItemsTable.retailer);
      // Backfill acquiredAt from dateAdded where null (column defaults
      // apply to new rows; existing rows keep NULL without this).
      await customStatement(
          'UPDATE media_items '
          'SET acquired_at = date_added WHERE acquired_at IS NULL');
    }
    if (from < 13) {
      await m.createTable(locationsTable);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.locationId);
    }
    if (from < 14) {
      await m.createTable(seriesTable);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.seriesId);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.seriesPosition);
    }
    if (from < 15) {
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.progressCurrent);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.progressTotal);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.progressUnit);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.startedAt);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.completedAt);
      await m.addColumn(
          mediaItemsTable, mediaItemsTable.consumed);
    }
    if (from < 17) {
      // Schema v16 added rip_albums.gnudb_disc_id to the table
      // definition (commit 9060213) but shipped without an
      // onUpgrade branch, so any user who upgraded from v15
      // sat at user_version=16 with the column missing. The app
      // is unpublished, so the agreed recovery is drop-and-
      // recreate the rip tables instead of carrying a one-off
      // addColumn migration. v17 retriggers this fix for the
      // window of installs that took the broken v16 build —
      // existing rip data is rebuilt by re-scanning the library.
      // rip_tracks must go first because of the FK to rip_albums.
      await customStatement('DROP TABLE IF EXISTS rip_tracks');
      await customStatement('DROP TABLE IF EXISTS rip_albums');
      await m.createTable(ripAlbumsTable);
      await m.createTable(ripTracksTable);
    }
    if (from < 18) {
      // Cluster-3 MED-3: the prior FTS5 triggers re-inserted into
      // media_items_fts on every UPDATE, including the soft-delete
      // UPDATE that sets deleted=1. Soft-deleted items therefore
      // kept matching full-text search even though every other
      // surface filters them out. Re-create the triggers with a
      // deleted=0 guard and rebuild the index from the
      // non-deleted rows so any already-soft-deleted items drop
      // out immediately.
      //
      // Production paths from v6+ already have the FTS table.
      // Some artificially-seeded migration tests start without it
      // (or even without the media_items table); skip cleanly in
      // those cases — a fresh schema setup will build it via
      // `onCreate` when it eventually opens at v18+.
      final ftsExists = await customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type='table' AND name='media_items_fts'",
      ).get();
      if (ftsExists.isNotEmpty) {
        await customStatement(
            'DROP TRIGGER IF EXISTS media_items_fts_insert');
        await customStatement(
            'DROP TRIGGER IF EXISTS media_items_fts_update');
        await customStatement(
            'DROP TRIGGER IF EXISTS media_items_fts_update_insert');
        await customStatement(
            'DROP TRIGGER IF EXISTS media_items_fts_delete');
        await _createFtsTriggers();
        await customStatement('DELETE FROM media_items_fts');
        await customStatement(
          'INSERT INTO media_items_fts(rowid, title, subtitle, '
          'description, publisher, genres) '
          'SELECT rowid, title, subtitle, description, publisher, '
          'genres FROM media_items WHERE deleted = 0',
        );
      }
    }
    if (from < 19) {
      // Cluster-7 MED-1: the v18 fix added a `deleted = 0` guard to
      // the insert and update triggers but missed the hard-delete
      // trigger. Hard-deleting a row that was never indexed (the
      // soft-deleted-then-wiped path that `resetLocalDatabase`
      // walks) issued an FTS5 `delete` against a rowid the index
      // had never seen, corrupting the contentless shadow tables.
      // Drop and recreate the delete trigger with the matching
      // guard. The other three already have it, so leave them
      // alone.
      final ftsExists = await customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type='table' AND name='media_items_fts'",
      ).get();
      if (ftsExists.isNotEmpty) {
        await customStatement(
            'DROP TRIGGER IF EXISTS media_items_fts_delete');
        await customStatement('''
          CREATE TRIGGER media_items_fts_delete
          AFTER DELETE ON media_items WHEN old.deleted = 0 BEGIN
            INSERT INTO media_items_fts(media_items_fts, rowid, title, subtitle, description, publisher, genres)
            VALUES ('delete', old.rowid, old.title, old.subtitle, old.description, old.publisher, old.genres);
          END
        ''');
      }
    }
    if (from < 20) {
      await m.createTable(tmdbAccountSyncItemsTable);
      await _createTmdbIndexes();
    }
    if (from < 21) {
      // audio_defect_detector 0.2.0 partitions defects into four
      // DefectType buckets (click/pop/clipping/dropout) and reports
      // an aggregate confidence per analysis. Existing rows keep
      // their clickCount; the new columns are nullable so a re-run
      // of "Analyse Quality" is what backfills them.
      //
      // The v17 branch above drops and recreates rip_tracks using
      // the *current* Dart definition, which now includes these
      // four columns. Upgrades from < 17 therefore arrive here
      // with the columns already present and addColumn would fail
      // with `duplicate column name`. Guard on the live schema so
      // the branch is a no-op when v17 already rebuilt the table
      // at the v21 shape.
      final tableInfo = await customSelect(
        'PRAGMA table_info(rip_tracks)',
      ).get();
      final existing = tableInfo
          .map((r) => r.read<String>('name'))
          .toSet();
      if (!existing.contains('pop_count')) {
        await m.addColumn(ripTracksTable, ripTracksTable.popCount);
      }
      if (!existing.contains('clipping_count')) {
        await m.addColumn(ripTracksTable, ripTracksTable.clippingCount);
      }
      if (!existing.contains('dropout_count')) {
        await m.addColumn(ripTracksTable, ripTracksTable.dropoutCount);
      }
      if (!existing.contains('defect_confidence')) {
        await m.addColumn(
            ripTracksTable, ripTracksTable.defectConfidence);
      }
    }
    if (from < 22) {
      // Phase 4: external marketplace lookup populates current_value
      // (REAL, null until first lookup) and stamps current_value_as_of
      // (epoch millis). Both nullable so existing rows continue to
      // work; the UI distinguishes "never looked up" from "looked up
      // and unavailable" via current_value_as_of presence.
      //
      // Synthetic migration tests can seed only a subset of tables
      // (e.g. just the rip tables for v17 regression coverage), so
      // guard on media_items being present — a fresh setup builds
      // the columns via the table definition in `onCreate`.
      final mediaItemsExists = await customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type='table' AND name='media_items'",
      ).get();
      if (mediaItemsExists.isNotEmpty) {
        await m.addColumn(
            mediaItemsTable, mediaItemsTable.currentValue);
        await m.addColumn(
            mediaItemsTable, mediaItemsTable.currentValueAsOf);
      }
    }
    if (from < 23) {
      // Join-table sync: media_item_tags and shelf_items gain
      // `updated_at` (LWW basis) and `deleted` (removal tombstone)
      // so tag assignments and shelf memberships replicate. They
      // previously had no sync representation at all.
      //
      // Guard on table existence — synthetic migration tests seed
      // only a subset of tables (see the v22 branch above).
      Future<bool> tableExists(String name) async {
        final rows = await customSelect(
          'SELECT name FROM sqlite_master '
          "WHERE type='table' AND name='$name'",
        ).get();
        return rows.isNotEmpty;
      }

      if (await tableExists('media_item_tags')) {
        await m.addColumn(
            mediaItemTagsTable, mediaItemTagsTable.updatedAt);
        await m.addColumn(
            mediaItemTagsTable, mediaItemTagsTable.deleted);
      }
      if (await tableExists('shelf_items')) {
        await m.addColumn(shelfItemsTable, shelfItemsTable.updatedAt);
        await m.addColumn(shelfItemsTable, shelfItemsTable.deleted);
      }
    }
    if (from < 24) {
      // Rip library artwork: path of the locally cached cover image.
      // Guarded because the v17 branch above recreates rip_albums from
      // the current Dart definition, which already includes the
      // column for upgrades that came through it.
      //
      // Guard on table existence — synthetic migration tests seed
      // only a subset of tables (see the v22 branch above).
      final ripAlbumsExists = await customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type='table' AND name='rip_albums'",
      ).get();
      if (ripAlbumsExists.isNotEmpty) {
        await _addColumnIfMissing(m, ripAlbumsTable, ripAlbumsTable.coverPath);
      }
    }
    if (from < 25) {
      // CUE track offsets inside a shared audio file (#131). Guarded:
      // the v17 branch recreates rip_tracks from the current Dart
      // definition, which already includes these columns.
      final ripTracksExists = await customSelect(
        'SELECT name FROM sqlite_master '
        "WHERE type='table' AND name='rip_tracks'",
      ).get();
      if (ripTracksExists.isNotEmpty) {
        await _addColumnIfMissing(m, ripTracksTable, ripTracksTable.startMs);
        await _addColumnIfMissing(m, ripTracksTable, ripTracksTable.endMs);
      }
    }
    if (from < 26) {
      // Persisted sync conflicts (#131), previously held only in memory.
      await m.createTable(syncConflictsTable);
    }
    if (from < 27) {
      await _createScalingIndexes();
    }
  }

  /// Creates the FTS5 virtual table and sync triggers for full-text search.
  Future<void> _createFts5Table(Migrator m) async {
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS media_items_fts USING fts5(
        title,
        subtitle,
        description,
        publisher,
        genres,
        content='media_items',
        content_rowid='rowid'
      )
    ''');

    await _createFtsTriggers();

    // Seed the index from existing non-deleted rows (for fresh installs
    // this is empty; for upgrades from versions that had a populated
    // table this back-fills without including soft-deleted items).
    await customStatement(
      'INSERT INTO media_items_fts(rowid, title, subtitle, description, '
      'publisher, genres) '
      'SELECT rowid, title, subtitle, description, publisher, genres '
      'FROM media_items WHERE deleted = 0',
    );
  }

  /// (Re)creates the FTS5 sync triggers with a `deleted = 0` guard so
  /// soft-deleted media items don't surface from full-text search.
  ///
  /// Split into separate insert/delete branches because SQLite's FTS5
  /// `WHEN` clauses on triggers can't conditionally execute one of two
  /// statements within a single trigger body.
  Future<void> _createFtsTriggers() async {
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS media_items_fts_insert
      AFTER INSERT ON media_items WHEN new.deleted = 0 BEGIN
        INSERT INTO media_items_fts(rowid, title, subtitle, description, publisher, genres)
        VALUES (new.rowid, new.title, new.subtitle, new.description, new.publisher, new.genres);
      END
    ''');

    // The delete-side of an UPDATE only runs when the OLD row was
    // actually in the index (i.e. wasn't already soft-deleted) — issuing
    // a 'delete' command for a row that was never indexed corrupts the
    // FTS5 contentless lookup table and prevents a subsequent un-delete
    // from re-indexing the row. Re-insert runs WHEN the NEW row is
    // un-deleted, which covers both regular edits and un-deletes.
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS media_items_fts_update
      AFTER UPDATE ON media_items WHEN old.deleted = 0 BEGIN
        INSERT INTO media_items_fts(media_items_fts, rowid, title, subtitle, description, publisher, genres)
        VALUES ('delete', old.rowid, old.title, old.subtitle, old.description, old.publisher, old.genres);
      END
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS media_items_fts_update_insert
      AFTER UPDATE ON media_items WHEN new.deleted = 0 BEGIN
        INSERT INTO media_items_fts(rowid, title, subtitle, description, publisher, genres)
        VALUES (new.rowid, new.title, new.subtitle, new.description, new.publisher, new.genres);
      END
    ''');

    // Hard-delete trigger mirrors the update-side guard: skip rows that
    // were never indexed (deleted=1 on insert, or already-soft-deleted
    // when a hard wipe walks the table). Issuing an FTS5 `delete` for a
    // rowid the index has never seen corrupts the contentless shadow
    // tables and breaks subsequent inserts/searches.
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS media_items_fts_delete
      AFTER DELETE ON media_items WHEN old.deleted = 0 BEGIN
        INSERT INTO media_items_fts(media_items_fts, rowid, title, subtitle, description, publisher, genres)
        VALUES ('delete', old.rowid, old.title, old.subtitle, old.description, old.publisher, old.genres);
      END
    ''');
  }

  /// Hard-delete every row of synced user data, in a single transaction
  /// so a partial wipe cannot leave the database with orphaned children.
  ///
  /// Used by `SyncRepositoryImpl.resetLocalDatabase` to honour the
  /// "Replace local data with remote" affordance. Tables that are
  /// strictly local (rip library scans, batch sessions, the barcode
  /// metadata cache) are left alone — they aren't synced, so there's
  /// nothing on the server to repopulate them with, and rebuilding by
  /// re-scanning is the right path.
  ///
  /// Children before parents to play nice with FK enforcement if it
  /// ever gets enabled. `sync_log` is cleared too so any pending pushes
  /// for now-deleted rows don't fire on the next sync.
  Future<void> wipeSyncedUserData() async {
    await transaction(() async {
      // Join tables first.
      await delete(mediaItemTagsTable).go();
      await delete(shelfItemsTable).go();
      // Children of borrowers/media_items/shelves/etc.
      await delete(loansTable).go();
      // Top-level synced entities.
      await delete(mediaItemsTable).go();
      await delete(tagsTable).go();
      await delete(shelvesTable).go();
      await delete(borrowersTable).go();
      await delete(locationsTable).go();
      await delete(seriesTable).go();
      // Audit log — pending pushes for the rows we just deleted would
      // fail anyway, and the user explicitly asked to discard them.
      await delete(syncLogTable).go();
    });
  }

  /// Creates indexes on commonly queried columns to improve performance.
  /// Adds [column] to [table] unless the live schema already has it.
  ///
  /// Branches that add columns to tables created by an *earlier* branch
  /// in the same chain (those are created from the current Dart
  /// definition, later columns included), or that re-run against a
  /// half-applied upgrade, would otherwise fail with
  /// `duplicate column name` and block the app from ever opening.
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, dynamic> table,
    GeneratedColumn column,
  ) async {
    final rows = await customSelect(
      "SELECT name FROM pragma_table_info('${table.actualTableName}')",
    ).get();
    final existing = rows.map((r) => r.read<String>('name')).toSet();
    if (!existing.contains(column.name)) {
      await m.addColumn(table, column);
    }
  }

  Future<void> _createIndexes() async {
    await _createBaseIndexes();
    await _createTmdbIndexes();
    await _createScalingIndexes();
  }

  /// Indexes on tables that have existed since schema v7 or earlier —
  /// safe to (re)create from the v8 upgrade branch onwards.
  Future<void> _createBaseIndexes() async {
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_media_items_deleted '
        'ON media_items (deleted)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_media_items_type_date '
        'ON media_items (media_type, date_added)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_media_items_updated '
        'ON media_items (updated_at)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_media_items_barcode '
        'ON media_items (barcode)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_sync_log_synced '
        'ON sync_log (synced)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_loans_borrower '
        'ON loans (borrower_id)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_loans_active '
        'ON loans (returned_at)');
  }

  /// Indexes for large libraries (schema v27): per-album track lookups
  /// on the rips screen, rip-to-item links, and the collection's
  /// ownership-status query. Each is skipped when its table is absent,
  /// as in the stub schemas the migration tests upgrade from.
  Future<void> _createScalingIndexes() async {
    const indexes = {
      'media_items': 'CREATE INDEX IF NOT EXISTS idx_media_items_status '
          'ON media_items (ownership_status, deleted, date_added)',
      'rip_albums': 'CREATE INDEX IF NOT EXISTS idx_rip_albums_media_item '
          'ON rip_albums (media_item_id)',
      'rip_tracks': 'CREATE INDEX IF NOT EXISTS idx_rip_tracks_album '
          'ON rip_tracks (rip_album_id, disc_number, track_number)',
    };
    for (final MapEntry(key: table, value: sql) in indexes.entries) {
      final exists = await customSelect(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        variables: [Variable.withString(table)],
      ).get();
      if (exists.isNotEmpty) await customStatement(sql);
    }
  }

  /// Indexes on `tmdb_account_sync_items`, which only exists from
  /// schema v20 — created by `onCreate` and the v20 upgrade branch.
  Future<void> _createTmdbIndexes() async {
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_tmdb_bridge_media_item_id '
        'ON tmdb_account_sync_items(media_item_id)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_tmdb_bridge_barcode '
        'ON tmdb_account_sync_items(barcode)');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_tmdb_bridge_dirty '
        'ON tmdb_account_sync_items(local_dirty, remote_dirty)');
  }
}
