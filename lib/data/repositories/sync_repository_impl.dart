import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:mymediascanner/core/utils/debug_log.dart';
import 'package:mymediascanner/data/local/dao/media_items_dao.dart';
import 'package:mymediascanner/data/local/dao/sync_conflicts_dao.dart';
import 'package:mymediascanner/data/local/dao/sync_log_dao.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/json_key_case.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/remote/sync/sync_strategy.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/sync_conflict.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class SyncRepositoryImpl implements ISyncRepository {
  SyncRepositoryImpl({
    required this._mediaItemsDao,
    required this._syncLogDao,
    required this._syncClient,
  });

  final MediaItemsDao _mediaItemsDao;
  final SyncLogDao _syncLogDao;
  final PostgresSyncClient _syncClient;
  static const _uuid = Uuid();
  final _statusController = StreamController<SyncStatus>.broadcast();
  final _progressController = StreamController<SyncProgress>.broadcast();

  /// Unresolved conflicts live in SQLite, not memory (#131): the pull
  /// cursor moves past a conflicted row, so a restart would otherwise
  /// lose the conflict and unblock a push that overwrites the other
  /// device's edit.
  SyncConflictsDao get _conflictsDao =>
      _mediaItemsDao.attachedDatabase.syncConflictsDao;

  /// When the last pull completed (client clock), for display only.
  static const _lastSyncedAtKey = 'sync_last_synced_at';

  /// Server transaction-id horizon from the last completed pull; the
  /// next pull fetches rows with `change_txid >= cursor` (#131).
  static const _pullCursorKey = 'sync_pull_cursor_txid';

  /// Forgets how far the server has been downloaded, so that the next pull
  /// fetches everything. The cursor means nothing on another server, where
  /// it would skip rows.
  static Future<void> clearPullProgress() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastSyncedAtKey);
    await prefs.remove(_pullCursorKey);
  }

  /// 30 days in milliseconds for automatic purge.
  static const _purgeThresholdMs = 30 * 24 * 60 * 60 * 1000;

  @override
  Future<void> pushChanges() => _push();

  Future<void> _push({bool isRetry = false}) async {
    await _emitStatus(isSyncing: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final pullCursor = prefs.getInt(_pullCursorKey);
      var needsPull = false;
      final pending = await _syncLogDao.getPending();
      final total = pending.length;

      // Track which media-item IDs were successfully pushed this cycle so
      // we can stamp `synced_at` on only those local rows afterwards.
      // Only `media_items` carries a `synced_at` column, so log entries
      // for other entity types must not feed this set — a tag/shelf/etc.
      // id that happened to collide with a media item id would otherwise
      // stamp an unpushed media item as synced.
      final pushedMediaItemIds = <String>{};
      Object? firstFailure;

      // Entities with unresolved conflicts must not be pushed — the
      // upload could overwrite the other device's edit before the user
      // has chosen a resolution. They stay pending and push after
      // resolveConflicts refreshes their payload.
      final conflictedIds =
          await _conflictsDao.conflictedEntityIds('media_item');

      // Every payload is a full snapshot of its row, so only the latest
      // one for each row is sent, on behalf of all of its entries (#143).
      final rows = <(String, String), _QueuedRow>{};
      var handled = 0;
      for (final log in pending) {
        if (log.entityType == 'media_item' &&
            conflictedIds.contains(log.entityId)) {
          handled++;
          continue;
        }
        try {
          final decoded = jsonDecode(log.payloadJson);
          if (decoded is! Map<String, dynamic>) {
            // Structurally invalid (an array, a scalar, or null) but not
            // a JSON syntax error, so jsonDecode above didn't throw.
            throw FormatException('Invalid payload: expected a JSON object, '
                'got ${decoded.runtimeType}');
          }
          if (!PostgresSyncClient.entityTypesInUploadOrder
              .contains(log.entityType)) {
            throw FormatException('Unknown entity type: ${log.entityType}');
          }
          (rows[(log.entityType, log.entityId)] ??=
              _QueuedRow(log.entityType, log.entityId))
            ..payload = decoded
            ..logIds.add(log.id);
        } on Exception catch (e) {
          handled++;
          await _syncLogDao.updateLogResult(
            log.id,
            direction: 'push',
            errorMessage: e.toString(),
          );
          firstFailure ??= e;
        }
      }

      final batches = _uploadBatches(rows.values);
      for (var i = 0; i < batches.length; i++) {
        final batch = batches[i];
        final entityType = batch.first.entityType;
        final entries =
            batch.fold(0, (count, row) => count + row.logIds.length);
        _progressController.add(SyncProgress(
          phase: SyncPhase.push,
          current: handled + entries,
          total: total,
          currentEntityType: entityType,
        ));

        final stopwatch = Stopwatch()..start();
        try {
          final refused = await _syncClient.upsertRecords(
            PostgresSyncClient.tableForEntityType(entityType),
            [for (final row in batch) row.payload],
            sinceTxid: pullCursor,
          );
          stopwatch.stop();
          // Another device has written a newer version of a refused row
          // since our last pull (#143): pull again below to settle it.
          final written =
              batch.where((row) => !refused.contains(row.payload)).toList();
          if (written.length < batch.length) needsPull = true;
          // Network IO sits outside the transaction so the SQLite write
          // lock isn't held for the round-trip. Once the upsert is
          // confirmed, atomically mark the log entries synced and stamp
          // their result metadata so a crash between can't leave a row
          // pushed remotely while the local log says pending.
          await _syncLogDao.transaction(() async {
            for (final logId in written.expand((row) => row.logIds)) {
              await _syncLogDao.markSynced(logId);
              await _syncLogDao.updateLogResult(
                logId,
                durationMs: stopwatch.elapsedMilliseconds,
                direction: 'push',
                resolvedBy: 'auto',
              );
            }
          });
          if (entityType == 'media_item') {
            pushedMediaItemIds.addAll(written.map((row) => row.entityId));
          }
        } on Exception catch (e) {
          stopwatch.stop();
          // The server takes all of a batch or none of it, so send each
          // row by itself: only the bad ones then fail. A lost connection
          // would fail them all, one timeout after another.
          if (batch.length > 1 && !PostgresSyncClient.isConnectionFailure(e)) {
            batches.insertAll(i + 1, [
              for (final row in batch) [row],
            ]);
            continue;
          }
          for (final logId in batch.expand((row) => row.logIds)) {
            await _syncLogDao.updateLogResult(
              logId,
              durationMs: stopwatch.elapsedMilliseconds,
              direction: 'push',
              errorMessage: e.toString(),
            );
          }
          // Keep the first error but continue pushing the remaining
          // batches — otherwise a single transient failure silently
          // leaves the rest invisible to `getFailedEntries`.
          firstFailure ??= e;
        }
        handled += entries;
      }

      // Stamp `synced_at` only on the media-item rows we actually pushed,
      // in a single bulk UPDATE rather than one statement per row.
      await _mediaItemsDao.markSyncedAll(
        pushedMediaItemIds.toList(),
        DateTime.now().millisecondsSinceEpoch,
      );

      // The pull fetches every refused row, as it changed after the
      // cursor, and either applies it and retires our entry or records a
      // conflict. It also moves the cursor past the row, so a resolved
      // conflict is not raised again. Then push whatever is left, once:
      // anything refused again waits for the next sync.
      if (needsPull && !isRetry) {
        await pullChanges();
        await _push(isRetry: true);
        return;
      }

      _progressController.add(SyncProgress.idle);
      // Push runs after pull in a sync cycle, so this is the cycle's
      // final status emission — it must carry the still-pending
      // conflict count rather than resetting it to zero.
      await _emitStatus(
        isSyncing: false,
        conflictCount: await _conflictsDao.count(),
      );
      if (firstFailure != null) {
        // Surface the failure to the caller while the status stream
        // already reflects per-entry errorMessages.
        throw firstFailure;
      }
    } on Exception catch (e) {
      _progressController.add(SyncProgress.idle);
      await _emitStatus(
        isSyncing: false,
        error: e.toString(),
        conflictCount: await _conflictsDao.count(),
      );
      rethrow;
    }
  }

  /// Splits [rows] into batches that can each go to the server in one
  /// statement: rows of one table with the same columns, and tables in
  /// upload order.
  List<List<_QueuedRow>> _uploadBatches(Iterable<_QueuedRow> rows) {
    final batches = <List<_QueuedRow>>[];
    for (final entityType in PostgresSyncClient.entityTypesInUploadOrder) {
      var ofType = rows.where((row) => row.entityType == entityType);
      if (entityType == 'location') ofType = _parentsFirst(ofType);
      final byColumns = <String, List<_QueuedRow>>{};
      for (final row in ofType) {
        final columns = (row.payload.keys.toList()..sort()).join(',');
        byColumns.putIfAbsent(columns, () => []).add(row);
      }
      for (final group in byColumns.values) {
        for (var i = 0; i < group.length; i += PostgresSyncClient.batchSize) {
          batches.add(
              group.skip(i).take(PostgresSyncClient.batchSize).toList());
        }
      }
    }
    return batches;
  }

  /// Orders [locations] so that none comes before the one it is inside,
  /// as the server rejects a location whose parent it has not been sent.
  Iterable<_QueuedRow> _parentsFirst(Iterable<_QueuedRow> locations) {
    final byId = {for (final row in locations) row.entityId: row};
    final ordered = <_QueuedRow>{};
    void add(_QueuedRow row, Set<String> inside) {
      final parent = byId[row.payload['parent_id']];
      if (parent != null && inside.add(parent.entityId)) add(parent, inside);
      ordered.add(row);
    }

    for (final row in locations) {
      add(row, {row.entityId});
    }
    return ordered;
  }

  @override
  Future<void> pullChanges() async {
    await _emitStatus(isSyncing: true);
    try {
      // Pull only remote rows written since our last successful pull.
      // Without this the pull grows linearly with the remote table size
      // and eventually times out on mobile networks.
      //
      // The cursor is a server transaction id, not a timestamp (#131).
      // `updated_at` is the client's edit time, so an edit made offline
      // and uploaded later kept an old `updated_at` and fell behind any
      // `updated_at > watermark` filter. A legacy timestamp watermark
      // is therefore ignored: with no cursor the first pull fetches
      // everything, which last-write-wins applies idempotently.
      final prefs = await SharedPreferences.getInstance();
      final pullCursor = prefs.getInt(_pullCursorKey);

      // Read the horizon BEFORE any table: every transaction below it
      // has finished, and every one still running gets an id at or
      // above it, so the next pull fetches its rows however late it
      // commits.
      final pullHorizon = await _syncClient.fetchPullHorizon();
      await for (final page in _pullPages('media_items', pullCursor)) {
        await _mediaItemsDao.transaction(() async {
          for (final (i, remote) in page.rows.indexed) {
            final remoteId = remote['id'];
            if (remoteId is! String) continue;

            // This row's conflict entries are refreshed from the fresh
            // remote state below; conflicts for rows outside this delta
            // are retained — clearing them discarded unresolved conflicts
            // once the cursor moved past their row.
            _progressController.add(SyncProgress(
              phase: SyncPhase.pull,
              current: page.offset + i + 1,
              total: page.total,
              currentEntityType: 'media_item',
            ));
            await _applyRemoteMediaItem(remoteId, remote);
          }
        });
      }

      // Pull non-media-item tables that this client also pushes. The
      // previous implementation only pulled `media_items`, so a remote
      // edit to a tag / shelf / borrower / loan / location / series
      // would never round-trip back to other clients. These entities
      // don't need the timestamp-window conflict detection that
      // `media_items` does (no per-field merge UI exists for them yet),
      // so we apply a simple last-write-wins by `updated_at`.
      await _pullLastWriteWins(
        tableName: 'tags',
        entityType: 'tag',
        sinceTxid: pullCursor,
      );
      await _pullLastWriteWins(
        tableName: 'shelves',
        entityType: 'shelf',
        sinceTxid: pullCursor,
      );
      await _pullLastWriteWins(
        tableName: 'borrowers',
        entityType: 'borrower',
        sinceTxid: pullCursor,
      );
      await _pullLastWriteWins(
        tableName: 'loans',
        entityType: 'loan',
        sinceTxid: pullCursor,
      );
      await _pullLastWriteWins(
        tableName: 'locations',
        entityType: 'location',
        sinceTxid: pullCursor,
      );
      await _pullLastWriteWins(
        tableName: 'series',
        entityType: 'series',
        sinceTxid: pullCursor,
      );

      // Join tables last, so their parent rows (media items, tags,
      // shelves) have already been pulled in this same pass.
      await _pullJoinTable(
        tableName: 'media_item_tags',
        sinceTxid: pullCursor,
      );
      await _pullJoinTable(
        tableName: 'shelf_items',
        sinceTxid: pullCursor,
      );

      // Auto-purge old sync log entries (30 days)
      final purgeThreshold =
          DateTime.now().millisecondsSinceEpoch - _purgeThresholdMs;
      await _syncLogDao.purgeOlderThan(purgeThreshold);

      // Advance the watermark even when conflicts are pending: resolution
      // re-fetches the conflicted rows by id (pullRecordsByIds), so it
      // does not depend on a later pull re-downloading them. Holding the
      // watermark back only forced every subsequent pull to re-download
      // everything since the last clean sync.
      //
      // Store the horizon read before any table — see where
      // `pullHorizon` is captured.
      await prefs.setInt(_pullCursorKey, pullHorizon);
      await prefs.setInt(
          _lastSyncedAtKey, DateTime.now().millisecondsSinceEpoch);

      _progressController.add(SyncProgress.idle);
      await _emitStatus(
        isSyncing: false,
        conflictCount: await _conflictsDao.count(),
      );
    } on Exception catch (e) {
      _progressController.add(SyncProgress.idle);
      await _emitStatus(isSyncing: false, error: e.toString());
      rethrow;
    }
  }

  /// Downloads [tableName] a page at a time.
  ///
  /// Each page is to be saved in a single local transaction: every commit
  /// reloads the screens that show the table, so saving row by row made a
  /// large download many times slower with the library open (#143).
  Stream<({List<Map<String, dynamic>> rows, int offset, int total})>
      _pullPages(String tableName, int? sinceTxid) async* {
    var offset = 0;
    var total = 0;
    Map<String, dynamic>? after;
    while (true) {
      final rows = await _syncClient.pullRecords(
        tableName,
        sinceTxid: sinceTxid,
        after: after,
      );
      final isLast = rows.length < PostgresSyncClient.pullPageSize;
      // Only the progress display needs the total, so a download that fits
      // in one page is not worth another round trip.
      if (!isLast && after == null) {
        total = await _syncClient.countRecords(tableName, sinceTxid: sinceTxid);
      }
      final end = offset + rows.length;
      // Rows may be written while the download runs.
      total = isLast ? end : max(total, end);
      yield (rows: rows, offset: offset, total: total);
      if (isLast) return;
      offset = end;
      after = rows.last;
    }
  }

  /// Merges one pulled media item into the local database, or records a
  /// conflict for the user to resolve. Must be called in a transaction.
  Future<void> _applyRemoteMediaItem(
      String remoteId, Map<String, dynamic> remote) async {
    final localRow = await _mediaItemsDao.getById(remoteId);
    if (localRow == null) {
      // Insert new remote item locally. Do NOT trust the remote's
      // `synced_at` — stamp it ourselves so `getUnsynced()` doesn't
      // immediately re-flag this row as pending push.
      final insertData = Map<String, dynamic>.of(remote)
        ..['synced_at'] = DateTime.now().millisecondsSinceEpoch;
      await _mediaItemsDao.insertItem(_mapToCompanion(insertData));
      await _conflictsDao.replaceForEntity('media_item', remoteId, []);
      return;
    }

    // Drift's toJson() emits camelCase keys; Postgres sends snake_case.
    // Normalise to snake_case so merge/conflict detection compares
    // apples to apples and _mapToCompanion (snake-case reader) sees
    // every merged field.
    final localJson = JsonKeyCase.toSnakeCase(localRow.toJson());

    // Remote rows come from SELECT *, so they carry server-managed
    // columns the local schema doesn't have — `created_at`
    // (TIMESTAMPTZ, decoded as a Dart DateTime) and `device_id`.
    // Restrict the remote map to the local column set so the merge
    // can't feed un-encodable values into jsonEncode below, or echo
    // server-managed columns back to the server on the next push.
    final remoteFiltered = _restrictToColumns(remote, localJson);

    // Detect conflicts for close-in-time edits
    final conflicts = SyncStrategy.detectConflicts(
      localJson,
      remoteFiltered,
      entityType: 'media_item',
      entityId: remoteId,
    );

    if (conflicts.isNotEmpty) {
      // Persisted before the cursor advances at the end of the pull,
      // so a crash in between re-fetches the row and records the
      // conflict again rather than losing it.
      await _conflictsDao.replaceForEntity(
        'media_item',
        remoteId,
        conflicts.map(_conflictToCompanion).toList(),
      );
      // Skip this item — user must resolve conflicts first
      return;
    }

    // No conflicts — apply standard merge and persist
    final merged = SyncStrategy.mergeFields(localJson, remoteFiltered);
    // Stamp synced_at on the merged row so the pulled state isn't
    // re-flagged as dirty on the next push.
    merged['synced_at'] = DateTime.now().millisecondsSinceEpoch;

    // Atomic: write the merged row AND refresh any pending push payload
    // together. If we updated the local row but crashed before
    // refreshing the pending payload, the next push would replay the
    // pre-pull snapshot and silently clobber whichever fields remote
    // just contributed.
    await _mediaItemsDao.updateItem(_mapToCompanion(merged));
    await _syncLogDao.updatePendingPayload(
      'media_item',
      remoteId,
      jsonEncode(merged),
    );
    await _conflictsDao.replaceForEntity('media_item', remoteId, []);
  }

  /// Pull rows from a remote table and upsert them locally using a
  /// last-write-wins policy on `updated_at`. Used for the simple
  /// entities (tag, shelf, borrower, loan, location, series) that don't
  /// have the per-field conflict UI that `media_items` carries.
  ///
  /// A row is applied locally if either:
  ///   - no local row exists with the same `id`, OR
  ///   - the remote `updated_at` is strictly greater than the local
  ///     `updated_at`.
  ///
  /// The local upsert is dispatched per [entityType] because each table
  /// has a distinct companion shape; the `_applyRemoteRow` switch keeps
  /// the dispatch in one place rather than scattered across a wider
  /// callback API.
  Future<void> _pullLastWriteWins({
    required String tableName,
    required String entityType,
    required int? sinceTxid,
  }) async {
    await for (final page in _pullPages(tableName, sinceTxid)) {
      // Atomic: apply the newer remote rows AND retire any queued uploads
      // for them, whose payloads are older local state (#131).
      await _syncLogDao.transaction(() async {
        // Preload every affected local `updated_at` in ONE query rather
        // than a `getById` per remote row (the N+1 this replaces).
        final ids = page.rows.map((r) => r['id']).whereType<String>().toList();
        final localUpdatedAtById = await _localUpdatedAtByIds(entityType, ids);
        for (final (i, remote) in page.rows.indexed) {
          final id = remote['id'];
          if (id is! String) continue;
          _progressController.add(SyncProgress(
            phase: SyncPhase.pull,
            current: page.offset + i + 1,
            total: page.total,
            currentEntityType: entityType,
          ));
          final remoteUpdatedAt = (remote['updated_at'] as num?)?.toInt() ?? 0;
          final localUpdatedAt = localUpdatedAtById[id];
          if (localUpdatedAt != null && remoteUpdatedAt <= localUpdatedAt) {
            continue;
          }
          await _applyRemoteRow(entityType, remote);
          await _syncLogDao.supersedePending(entityType, id);
        }
      });
    }
  }

  /// Pull a composite-key join table (`media_item_tags` / `shelf_items`)
  /// with last-write-wins on `updated_at`. Tombstones (`deleted = 1`)
  /// are applied as-is, soft-deleting the local row.
  ///
  /// Unlike [_pullLastWriteWins] this reads the local `updated_at` one
  /// row at a time — the join tables have no single id column to bulk
  /// key on, and incremental pulls only carry rows changed since the
  /// watermark, so the per-row read stays small.
  Future<void> _pullJoinTable({
    required String tableName,
    required int? sinceTxid,
  }) async {
    final db = _mediaItemsDao.attachedDatabase;
    final entityType =
        tableName == 'media_item_tags' ? 'media_item_tag' : 'shelf_item';
    await for (final page in _pullPages(tableName, sinceTxid)) {
      // May ask the server, so not inside the transaction, which would
      // hold up the rest of the app meanwhile.
      final keptTagIds = tableName == 'media_item_tags'
          ? await _keptTagIds(page.rows)
          : const <String, String>{};
      await _syncLogDao.transaction(() async {
        for (final (i, remote) in page.rows.indexed) {
          _progressController.add(SyncProgress(
            phase: SyncPhase.pull,
            current: page.offset + i + 1,
            total: page.total,
            currentEntityType: entityType,
          ));
          final remoteUpdatedAt = (remote['updated_at'] as num?)?.toInt() ?? 0;
          final deleted = (remote['deleted'] as num?)?.toInt() ?? 0;

          switch (tableName) {
            case 'media_item_tags':
              final mediaItemId = remote['media_item_id'];
              final remoteTagId = remote['tag_id'];
              if (mediaItemId is! String || remoteTagId is! String) continue;
              final tagId = keptTagIds[remoteTagId] ?? remoteTagId;
              final localUpdatedAt =
                  await db.tagsDao.assignmentUpdatedAt(mediaItemId, tagId);
              if (localUpdatedAt != null && remoteUpdatedAt <= localUpdatedAt) {
                continue;
              }
              await db.tagsDao.upsertAssignmentRow(MediaItemTagsTableCompanion(
                mediaItemId: Value(mediaItemId),
                tagId: Value(tagId),
                updatedAt: Value(remoteUpdatedAt),
                deleted: Value(deleted),
              ));
              // Same entity id format as TagRepositoryImpl's sync log.
              await _syncLogDao.supersedePending(
                  entityType, '$mediaItemId|$tagId');
            case 'shelf_items':
              final shelfId = remote['shelf_id'];
              final mediaItemId = remote['media_item_id'];
              if (shelfId is! String || mediaItemId is! String) continue;
              final localUpdatedAt =
                  await db.shelvesDao.itemUpdatedAt(shelfId, mediaItemId);
              if (localUpdatedAt != null && remoteUpdatedAt <= localUpdatedAt) {
                continue;
              }
              await db.shelvesDao.upsertItemRow(ShelfItemsTableCompanion(
                shelfId: Value(shelfId),
                mediaItemId: Value(mediaItemId),
                position: Value((remote['position'] as num?)?.toInt() ?? 0),
                updatedAt: Value(remoteUpdatedAt),
                deleted: Value(deleted),
              ));
              // Same entity id format as ShelfRepositoryImpl's sync log.
              await _syncLogDao.supersedePending(
                  entityType, '$shelfId|$mediaItemId');
            default:
              throw StateError('Unsupported join table for pull: $tableName');
          }
        }
      });
    }
  }

  Future<Map<String, int>> _localUpdatedAtByIds(
      String entityType, List<String> ids) {
    final db = _mediaItemsDao.attachedDatabase;
    switch (entityType) {
      case 'tag':
        return db.tagsDao.updatedAtByIds(ids);
      case 'shelf':
        return db.shelvesDao.updatedAtByIds(ids);
      case 'borrower':
        return db.borrowersDao.updatedAtByIds(ids);
      case 'loan':
        return db.loansDao.updatedAtByIds(ids);
      case 'location':
        return db.locationsDao.updatedAtByIds(ids);
      case 'series':
        return db.seriesDao.updatedAtByIds(ids);
      default:
        throw StateError('Unsupported entity type for pull: $entityType');
    }
  }

  Future<void> _applyRemoteRow(
      String entityType, Map<String, dynamic> remote) async {
    final db = _mediaItemsDao.attachedDatabase;
    switch (entityType) {
      case 'tag':
        if (!await _makeWayForTag(remote)) return;
        await db.into(db.tagsTable).insertOnConflictUpdate(
              TagsTableCompanion.insert(
                id: remote['id'] as String,
                name: remote['name'] as String? ?? '',
                colour: Value(remote['colour'] as String?),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      case 'shelf':
        await db.into(db.shelvesTable).insertOnConflictUpdate(
              ShelvesTableCompanion.insert(
                id: remote['id'] as String,
                name: remote['name'] as String? ?? '',
                description: Value(remote['description'] as String?),
                sortOrder:
                    Value((remote['sort_order'] as num?)?.toInt() ?? 0),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      case 'borrower':
        await db.into(db.borrowersTable).insertOnConflictUpdate(
              BorrowersTableCompanion.insert(
                id: remote['id'] as String,
                name: remote['name'] as String? ?? '',
                email: Value(remote['email'] as String?),
                phone: Value(remote['phone'] as String?),
                notes: Value(remote['notes'] as String?),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      case 'loan':
        await db.into(db.loansTable).insertOnConflictUpdate(
              LoansTableCompanion.insert(
                id: remote['id'] as String,
                mediaItemId: remote['media_item_id'] as String,
                borrowerId: remote['borrower_id'] as String,
                lentAt: (remote['lent_at'] as num?)?.toInt() ?? 0,
                returnedAt:
                    Value((remote['returned_at'] as num?)?.toInt()),
                dueAt: Value((remote['due_at'] as num?)?.toInt()),
                notes: Value(remote['notes'] as String?),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      case 'location':
        await db.into(db.locationsTable).insertOnConflictUpdate(
              LocationsTableCompanion.insert(
                id: remote['id'] as String,
                parentId: Value(remote['parent_id'] as String?),
                name: remote['name'] as String? ?? '',
                sortOrder:
                    Value((remote['sort_order'] as num?)?.toInt() ?? 0),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      case 'series':
        await _adoptServerSeriesId(remote);
        await db.into(db.seriesTable).insertOnConflictUpdate(
              SeriesTableCompanion.insert(
                id: remote['id'] as String,
                externalId: remote['external_id'] as String? ?? '',
                name: remote['name'] as String? ?? '',
                mediaType: remote['media_type'] as String? ?? '',
                source: remote['source'] as String? ?? '',
                totalCount: Value((remote['total_count'] as num?)?.toInt()),
                updatedAt: (remote['updated_at'] as num?)?.toInt() ?? 0,
                deleted: Value((remote['deleted'] as num?)?.toInt() ?? 0),
              ),
            );
      default:
        throw StateError('Unsupported entity type for pull: $entityType');
    }
  }

  /// Makes way for a series that this device has already recorded under an
  /// id of its own (#205). Each device makes up the id, but `external_id` is
  /// unique both here and on the server, so the row the server already has
  /// is the one every device must use. Without this the pull fails on that
  /// constraint, every time.
  ///
  /// The local row is really deleted: a soft-deleted one would still hold
  /// the `external_id`. Its queued uploads are retired, as the server would
  /// refuse them, and its items are moved and queued for upload.
  Future<void> _adoptServerSeriesId(Map<String, dynamic> remote) async {
    final db = _mediaItemsDao.attachedDatabase;
    final serverId = remote['id'] as String;
    final local = await (db.select(db.seriesTable)
          ..where((t) =>
              t.externalId.equals(remote['external_id'] as String? ?? '') &
              t.id.equals(serverId).not()))
        .getSingleOrNull();
    if (local == null) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final items = await (db.select(db.mediaItemsTable)
          ..where((t) => t.seriesId.equals(local.id)))
        .get();
    for (final item in items) {
      final moved = item.copyWith(seriesId: Value(serverId), updatedAt: now);
      await _mediaItemsDao.updateItem(moved.toCompanion(false));
      await _syncLogDao.insertLog(SyncLogTableCompanion.insert(
        id: _uuid.v7(),
        entityType: 'media_item',
        entityId: item.id,
        operation: 'update',
        payloadJson: jsonEncode(JsonKeyCase.toSnakeCase(moved.toJson())),
        createdAt: now,
      ));
    }
    await _syncLogDao.supersedePending('series', local.id);
    await (db.delete(db.seriesTable)..where((t) => t.id.equals(local.id)))
        .go();
  }

  /// Settles a clash between a pulled tag and a local one that has the same
  /// name under another id, and returns whether to store the pulled tag.
  ///
  /// Each device makes up the id. A name is unique here but not on the
  /// server, which can hold both rows, so every device must pick the same
  /// one whatever order they arrive in: a live tag before a deleted one,
  /// then the lower id. The other is really deleted here, as a soft-deleted
  /// row would still hold the name, and is left alone on the server.
  Future<bool> _makeWayForTag(Map<String, dynamic> remote) async {
    final db = _mediaItemsDao.attachedDatabase;
    final remoteId = remote['id'] as String;
    final local = await db.tagsDao.getByName(remote['name'] as String? ?? '');
    if (local == null || local.id == remoteId) return true;

    final localLive = local.deleted == 0;
    final remoteLive = ((remote['deleted'] as num?)?.toInt() ?? 0) == 0;
    final keepRemote = localLive == remoteLive
        ? remoteId.compareTo(local.id) < 0
        : remoteLive;
    // A deleted tag's assignments stay behind, or they would come back.
    if (localLive && remoteLive) {
      await _moveTagAssignments(
        from: keepRemote ? local.id : remoteId,
        to: keepRemote ? remoteId : local.id,
      );
      if (keepRemote) await _syncLogDao.supersedePending('tag', local.id);
    }
    if (keepRemote) {
      await (db.delete(db.tagsTable)..where((t) => t.id.equals(local.id)))
          .go();
    }
    return keepRemote;
  }

  /// Moves every assignment of one tag to another. Where an item has both,
  /// the newer change wins, so the original `updated_at` is kept. Queued
  /// uploads move too: the server refuses an assignment to a tag it has
  /// never been sent.
  Future<void> _moveTagAssignments({
    required String from,
    required String to,
  }) async {
    final db = _mediaItemsDao.attachedDatabase;
    final assignments = await (db.select(db.mediaItemTagsTable)
          ..where((t) => t.tagId.equals(from)))
        .get();
    for (final row in assignments) {
      final itemId = row.mediaItemId;
      await _syncLogDao.supersedePending('media_item_tag', '$itemId|$from');
      final keptAt = await db.tagsDao.assignmentUpdatedAt(itemId, to);
      if (keptAt != null && row.updatedAt <= keptAt) continue;
      final moved = row.copyWith(tagId: to);
      await db.tagsDao.upsertAssignmentRow(moved.toCompanion(false));
      await _syncLogDao.insertLog(SyncLogTableCompanion.insert(
        id: _uuid.v7(),
        entityType: 'media_item_tag',
        entityId: '$itemId|$to',
        operation: row.deleted == 0 ? 'insert' : 'delete',
        payloadJson: jsonEncode(JsonKeyCase.toSnakeCase(moved.toJson())),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    await (db.delete(db.mediaItemTagsTable)
          ..where((t) => t.tagId.equals(from)))
        .go();
  }

  /// For pulled assignments whose tag [_makeWayForTag] did not keep, the id
  /// of the local tag with the same name. The server is asked for the name,
  /// as the tag itself may have been pulled long before the assignment.
  Future<Map<String, String>> _keptTagIds(
      List<Map<String, dynamic>> assignments) async {
    final tagsDao = _mediaItemsDao.attachedDatabase.tagsDao;
    final ids = {
      for (final row in assignments)
        if (row['tag_id'] case final String id) id,
    };
    final known = await tagsDao.updatedAtByIds(ids.toList());
    final unknown = ids.where((id) => !known.containsKey(id)).toList();
    if (unknown.isEmpty) return const {};

    final kept = <String, String>{};
    for (final tag in await _syncClient.pullRecordsByIds('tags', unknown)) {
      if (tag['deleted'] != 0) continue;
      final local = await tagsDao.getByName(tag['name'] as String);
      if (local != null && local.deleted == 0) {
        kept[tag['id'] as String] = local.id;
      }
    }
    return kept;
  }

  @override
  Future<bool> testConnection() => _syncClient.testConnection();

  @override
  Future<void> resetLocalDatabase() async {
    await _emitStatus(isSyncing: true);
    try {
      // Honour the dialog promise: "replace all local data with data
      // from your PostgreSQL server". The previous implementation only
      // wiped `media_items` and `sync_log`, leaving shelves, tags,
      // tag/shelf joins, borrowers, loans, locations, and series behind
      // — orphaned local data that the next pull couldn't reconcile.
      // `wipeSyncedUserData` clears every synced table in one atomic
      // transaction; non-synced tables (rip library, batch sessions,
      // barcode cache) are left alone since the server has nothing to
      // repopulate them with.
      await _mediaItemsDao.attachedDatabase.wipeSyncedUserData();
      await _conflictsDao.deleteAllConflicts();
      await clearPullProgress();

      await pullChanges();
      await _emitStatus(isSyncing: false);
    } on Exception catch (e) {
      await _emitStatus(isSyncing: false, error: e.toString());
      rethrow;
    }
  }

  @override
  Stream<SyncStatus> watchSyncStatus() async* {
    // Emit a current snapshot first so subscribers (most commonly the
    // syncStatusProvider StreamProvider) leave the loading state
    // immediately. The underlying controller is a non-replaying broadcast
    // stream — without this seed, the UI sat on "Checking sync
    // status..." until the first push/pull event, which on a fresh
    // launch with no pending work would never arrive.
    yield await _computeStatus(
      conflictCount: await _conflictsDao.count(),
    );
    yield* _statusController.stream;
  }

  @override
  Stream<SyncProgress> watchSyncProgress() => _progressController.stream;

  @override
  Future<List<SyncConflict>> getConflicts() async {
    final rows = await _conflictsDao.getAll();
    return List.unmodifiable(rows.map((r) => SyncConflict(
          entityType: r.entityType,
          entityId: r.entityId,
          fieldName: r.fieldName,
          localValue: jsonDecode(r.localValueJson),
          remoteValue: jsonDecode(r.remoteValueJson),
          localUpdatedAt: r.localUpdatedAt,
          remoteUpdatedAt: r.remoteUpdatedAt,
        )));
  }

  SyncConflictsTableCompanion _conflictToCompanion(SyncConflict c) =>
      SyncConflictsTableCompanion.insert(
        entityType: c.entityType,
        entityId: c.entityId,
        fieldName: c.fieldName,
        localValueJson: jsonEncode(c.localValue),
        remoteValueJson: jsonEncode(c.remoteValue),
        localUpdatedAt: c.localUpdatedAt,
        remoteUpdatedAt: c.remoteUpdatedAt,
        detectedAt: DateTime.now().millisecondsSinceEpoch,
      );

  @override
  Future<void> resolveConflicts(List<SyncConflict> resolutions) async {
    // Group resolutions by entity
    final byEntity = <String, List<SyncConflict>>{};
    for (final resolution in resolutions) {
      byEntity.putIfAbsent(resolution.entityId, () => []).add(resolution);
    }

    // Fetch ONLY the conflicted rows, in one targeted query. Prior
    // versions downloaded the entire remote table (originally once per
    // conflicted row), which hung the UI for any realistic collection.
    final remoteItems = await _syncClient.pullRecordsByIds(
      'media_items',
      byEntity.keys.toList(),
    );

    for (final entry in byEntity.entries) {
      final entityId = entry.key;
      final entityResolutions = entry.value;

      final localRow = await _mediaItemsDao.getById(entityId);
      if (localRow == null) continue;

      final remote = remoteItems.firstWhere(
        (r) => r['id'] == entityId,
        orElse: () => <String, dynamic>{},
      );
      if (remote.isEmpty) continue;

      // Strip server-managed columns (see pullChanges) before merging so
      // the pending payload below stays JSON-encodable.
      final localJson = JsonKeyCase.toSnakeCase(localRow.toJson());
      final merged = SyncStrategy.mergeWithResolutions(
        localJson,
        _restrictToColumns(remote, localJson),
        entityResolutions,
      );
      merged['synced_at'] = DateTime.now().millisecondsSinceEpoch;

      // Atomic: persist the user-resolved merge, refresh the pending
      // push payload, AND record the resolution audit log together. A
      // crash between any pair would leave a half-resolved conflict —
      // e.g. row updated but pending payload still showing the pre-merge
      // snapshot, or audit log claiming a resolution that the row never
      // received.
      await _mediaItemsDao.transaction(() async {
        await _mediaItemsDao.updateItem(_mapToCompanion(merged));

        await _syncLogDao.updatePendingPayload(
          'media_item',
          entityId,
          jsonEncode(merged),
        );

        for (final res in entityResolutions) {
          final logId =
              '${res.entityId}_${res.fieldName}_${DateTime.now().millisecondsSinceEpoch}';
          await _syncLogDao.insertLog(
            SyncLogTableCompanion.insert(
              id: logId,
              entityType: res.entityType,
              entityId: res.entityId,
              operation: 'conflict_resolution',
              payloadJson: jsonEncode({
                'fieldName': res.fieldName,
                'resolution': res.resolution.name,
              }),
              createdAt: DateTime.now().millisecondsSinceEpoch,
              synced: const Value(1),
              direction: const Value('pull'),
              resolvedBy: const Value('user'),
            ),
          );
        }
      });
    }

    // Clear resolved conflicts
    await _conflictsDao.transaction(() async {
      for (final r in resolutions) {
        await _conflictsDao.deleteField(r.entityType, r.entityId, r.fieldName);
      }
    });

    // Do not advance the pull cursor here: only the conflicted ids were
    // fetched, so unrelated remote changes since the last pull would
    // fall behind the cursor and never be downloaded (#131).
    await _emitStatus(
      isSyncing: false,
      conflictCount: await _conflictsDao.count(),
    );
  }

  @override
  Future<List<SyncLogEntry>> getSyncHistory({
    int limit = 50,
    int offset = 0,
  }) async {
    final rows = await _syncLogDao.getHistory(limit: limit, offset: offset);
    return rows.map(_toSyncLogEntry).toList();
  }

  @override
  Future<void> purgeSyncHistory(int olderThanEpochMs) async {
    await _syncLogDao.purgeOlderThan(olderThanEpochMs);
  }

  @override
  Future<void> clearSyncHistory() async {
    // sync_log doubles as the upload queue: deleting pending or failed
    // entries would silently drop unsent local edits (#131).
    await _syncLogDao.deleteCompleted();
    await _emitStatus();
  }

  /// Closes the status/progress broadcast controllers so a subsequent
  /// repository rebuild (e.g. via Riverpod invalidation) doesn't leak
  /// listeners on the old instance.
  Future<void> dispose() async {
    if (!_statusController.isClosed) await _statusController.close();
    if (!_progressController.isClosed) await _progressController.close();
  }

  Future<void> _emitStatus({
    bool isSyncing = false,
    String? error,
    int conflictCount = 0,
  }) async {
    _statusController.add(await _computeStatus(
      isSyncing: isSyncing,
      error: error,
      conflictCount: conflictCount,
    ));
  }

  Future<SyncStatus> _computeStatus({
    bool isSyncing = false,
    String? error,
    int conflictCount = 0,
  }) async {
    final pendingLogs = await _syncLogDao.getPending();
    final lastSyncedAt = await _getLastSyncedAt();
    return SyncStatus(
      pendingCount: pendingLogs.length,
      lastSyncedAt: lastSyncedAt,
      isSyncing: isSyncing,
      error: error,
      conflictCount: conflictCount,
    );
  }

  /// Restrict a remote row to the columns present on the local row.
  ///
  /// Remote rows are fetched with SELECT *, so they include columns the
  /// local schema doesn't carry (`created_at`, `device_id`). Those must
  /// not survive into merged payloads: `created_at` arrives as a Dart
  /// [DateTime] (not JSON-encodable) and `device_id` would be pushed
  /// back, clobbering the server's attribution of the original writer.
  static Map<String, dynamic> _restrictToColumns(
    Map<String, dynamic> remote,
    Map<String, dynamic> localJson,
  ) {
    return {
      for (final entry in remote.entries)
        if (localJson.containsKey(entry.key)) entry.key: entry.value,
    };
  }

  Future<int?> _getLastSyncedAt() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_lastSyncedAtKey);
  }

  /// Resolve an ownership_status value received from the remote, logging a
  /// warning and defaulting to `owned` when the value is unrecognised
  /// (e.g. a typo or an enum variant from a newer client).
  String _resolveOwnershipStatus(Object? raw) {
    final value = raw as String?;
    final parsed = OwnershipStatus.fromString(value);
    if (parsed != null) return parsed.name;
    if (value != null) {
      debugLog(
          'Unknown ownership_status "$value" from sync - defaulting to owned');
    }
    return OwnershipStatus.owned.name;
  }

  /// Convert a JSON map to a MediaItemsTableCompanion for insertion/update.
  MediaItemsTableCompanion _mapToCompanion(Map<String, dynamic> data) {
    return MediaItemsTableCompanion(
      id: Value(data['id'] as String),
      barcode: Value(data['barcode'] as String? ?? ''),
      barcodeType: Value(data['barcode_type'] as String? ?? ''),
      mediaType: Value(data['media_type'] as String? ?? ''),
      title: Value(data['title'] as String? ?? ''),
      subtitle: Value(data['subtitle'] as String?),
      description: Value(data['description'] as String?),
      coverUrl: Value(data['cover_url'] as String?),
      year: Value(data['year'] as int?),
      publisher: Value(data['publisher'] as String?),
      format: Value(data['format'] as String?),
      genres: Value(data['genres'] as String? ?? '[]'),
      extraMetadata: Value(data['extra_metadata'] as String? ?? '{}'),
      sourceApis: Value(data['source_apis'] as String? ?? '[]'),
      userRating: Value(data['user_rating'] as double?),
      userReview: Value(data['user_review'] as String?),
      criticScore: Value(data['critic_score'] as double?),
      criticSource: Value(data['critic_source'] as String?),
      ownershipStatus: Value(_resolveOwnershipStatus(data['ownership_status'])),
      condition: Value(data['condition'] as String?),
      pricePaid: Value(data['price_paid'] as double?),
      acquiredAt: Value(data['acquired_at'] as int?),
      retailer: Value(data['retailer'] as String?),
      currentValue: Value(data['current_value'] as double?),
      currentValueAsOf: Value(data['current_value_as_of'] as int?),
      locationId: Value(data['location_id'] as String?),
      seriesId: Value(data['series_id'] as String?),
      seriesPosition: Value(data['series_position'] as int?),
      progressCurrent: Value(data['progress_current'] as int?),
      progressTotal: Value(data['progress_total'] as int?),
      progressUnit: Value(data['progress_unit'] as String?),
      startedAt: Value(data['started_at'] as int?),
      completedAt: Value(data['completed_at'] as int?),
      consumed: Value(_resolveConsumed(data['consumed'])),
      dateAdded: Value(data['date_added'] as int? ?? 0),
      dateScanned: Value(data['date_scanned'] as int? ?? 0),
      updatedAt: Value(data['updated_at'] as int? ?? 0),
      syncedAt: Value(data['synced_at'] as int?),
      deleted: Value(data['deleted'] as int? ?? 0),
    );
  }

  int _resolveConsumed(Object? raw) {
    if (raw is int) return raw == 0 ? 0 : 1;
    if (raw is bool) return raw ? 1 : 0;
    return 0;
  }

  SyncLogEntry _toSyncLogEntry(SyncLogTableData row) {
    return SyncLogEntry(
      id: row.id,
      entityType: row.entityType,
      entityId: row.entityId,
      operation: row.operation,
      createdAt: row.createdAt,
      attemptedAt: row.attemptedAt,
      synced: row.synced == 1,
      errorMessage: row.errorMessage,
      durationMs: row.durationMs,
      direction: row.direction,
      resolvedBy: row.resolvedBy,
    );
  }
}

/// A row waiting to be uploaded, with every `sync_log` entry it settles.
class _QueuedRow {
  _QueuedRow(this.entityType, this.entityId);

  final String entityType;
  final String entityId;

  /// The latest queued snapshot.
  late Map<String, dynamic> payload;
  final List<String> logIds = [];
}
