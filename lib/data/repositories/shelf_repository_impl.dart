import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:mymediascanner/data/local/dao/shelves_dao.dart';
import 'package:mymediascanner/data/local/dao/sync_log_dao.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/shelf.dart';
import 'package:mymediascanner/domain/repositories/i_shelf_repository.dart';
import 'package:uuid/uuid.dart';

class ShelfRepositoryImpl implements IShelfRepository {
  ShelfRepositoryImpl({
    required this._shelvesDao,
    required this._syncLogDao,
  });

  final ShelvesDao _shelvesDao;
  final SyncLogDao _syncLogDao;
  static const _uuid = Uuid();

  @override
  Stream<List<Shelf>> watchAll() {
    return _shelvesDao.watchAll().map(
      (rows) => rows.map(_fromRow).toList(),
    );
  }

  @override
  Future<Shelf?> getById(String id) async {
    final row = await _shelvesDao.getById(id);
    return row != null ? _fromRow(row) : null;
  }

  @override
  Future<void> save(Shelf shelf) async {
    final companion = ShelvesTableCompanion(
      id: Value(shelf.id),
      name: Value(shelf.name),
      description: Value(shelf.description),
      sortOrder: Value(shelf.sortOrder),
      updatedAt: Value(shelf.updatedAt),
    );
    // Atomic write + sync_log: see MediaItemRepositoryImpl.save.
    await _shelvesDao.transaction(() async {
      final existing = await _shelvesDao.getById(shelf.id);
      if (existing != null) {
        await _shelvesDao.updateShelf(companion);
        await _logSync(shelf, 'update');
      } else {
        await _shelvesDao.insertShelf(companion);
        await _logSync(shelf, 'insert');
      }
    });
  }

  @override
  Future<void> softDelete(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _shelvesDao.transaction(() async {
      await _shelvesDao.softDelete(id, now);
      // Full row snapshot, not just {id, deleted}: push derives the
      // upsert column list from the payload keys, so a partial delete
      // payload reaching Postgres before (or without) the insert would
      // create a remote row with every other column NULL.
      final row = await _shelvesDao.getById(id);
      if (row == null) return;
      await _syncLogDao.insertLog(SyncLogTableCompanion(
        id: Value(_uuid.v7()),
        entityType: const Value('shelf'),
        entityId: Value(id),
        operation: const Value('delete'),
        payloadJson: Value(jsonEncode({
          'id': row.id,
          'name': row.name,
          'description': row.description,
          'sort_order': row.sortOrder,
          'updated_at': now,
          'deleted': 1,
        })),
        createdAt: Value(now),
      ));
    });
  }

  @override
  Future<void> addItem(String shelfId, String mediaItemId, int position) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // Atomic write + sync_log: see MediaItemRepositoryImpl.save.
    await _shelvesDao.transaction(() async {
      await _shelvesDao.addItem(shelfId, mediaItemId, position,
          updatedAt: now);
      await _logItemSync(
        shelfId: shelfId,
        mediaItemId: mediaItemId,
        operation: 'insert',
        position: position,
        updatedAt: now,
        deleted: 0,
      );
    });
  }

  @override
  Future<void> removeItem(String shelfId, String mediaItemId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _shelvesDao.transaction(() async {
      await _shelvesDao.removeItem(shelfId, mediaItemId, updatedAt: now);
      await _logItemRemoval(shelfId, mediaItemId, now);
    });
  }

  @override
  Future<List<String>> getMediaItemIdsForShelf(String shelfId) =>
      _shelvesDao.getMediaItemIdsForShelf(shelfId);

  @override
  Future<void> reorderItems(
      String shelfId, List<String> orderedMediaItemIds) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _shelvesDao.transaction(() async {
      // Snapshot the live membership BEFORE the rewrite so items the
      // reorder dropped can be tombstone-logged.
      final before = await _shelvesDao.getMediaItemIdsForShelf(shelfId);
      await _shelvesDao.reorderItems(shelfId, orderedMediaItemIds,
          updatedAt: now);

      for (var i = 0; i < orderedMediaItemIds.length; i++) {
        await _logItemSync(
          shelfId: shelfId,
          mediaItemId: orderedMediaItemIds[i],
          operation: 'update',
          position: i,
          updatedAt: now,
          deleted: 0,
        );
      }
      final removed =
          before.toSet().difference(orderedMediaItemIds.toSet());
      for (final mediaItemId in removed) {
        await _logItemRemoval(shelfId, mediaItemId, now);
      }
    });
  }

  /// Enqueue a `sync_log` row carrying a full snake_case snapshot of
  /// [shelf]. Push uses the payload keys to derive the upsert column
  /// list, so the snapshot must include every sync-relevant field.
  Future<void> _logSync(Shelf shelf, String operation) {
    return _syncLogDao.insertLog(SyncLogTableCompanion(
      id: Value(_uuid.v7()),
      entityType: const Value('shelf'),
      entityId: Value(shelf.id),
      operation: Value(operation),
      payloadJson: Value(jsonEncode({
        'id': shelf.id,
        'name': shelf.name,
        'description': shelf.description,
        'sort_order': shelf.sortOrder,
        'updated_at': shelf.updatedAt,
        'deleted': 0,
      })),
      createdAt: Value(DateTime.now().millisecondsSinceEpoch),
    ));
  }

  /// Enqueue the tombstone for a membership that was just soft-deleted.
  /// The soft delete leaves the position alone, so the log carries the
  /// stored one and the remote copy matches the local row (#174).
  Future<void> _logItemRemoval(
      String shelfId, String mediaItemId, int updatedAt) async {
    await _logItemSync(
      shelfId: shelfId,
      mediaItemId: mediaItemId,
      operation: 'delete',
      position: await _shelvesDao.itemPosition(shelfId, mediaItemId) ?? 0,
      updatedAt: updatedAt,
      deleted: 1,
    );
  }

  /// Enqueue a `sync_log` row for a shelf membership. The composite
  /// entity id ('shelfId|mediaItemId') mirrors the remote composite PK;
  /// push never parses it — the payload carries the real key columns.
  Future<void> _logItemSync({
    required String shelfId,
    required String mediaItemId,
    required String operation,
    required int position,
    required int updatedAt,
    required int deleted,
  }) {
    return _syncLogDao.insertLog(SyncLogTableCompanion(
      id: Value(_uuid.v7()),
      entityType: const Value('shelf_item'),
      entityId: Value('$shelfId|$mediaItemId'),
      operation: Value(operation),
      payloadJson: Value(jsonEncode({
        'shelf_id': shelfId,
        'media_item_id': mediaItemId,
        'position': position,
        'updated_at': updatedAt,
        'deleted': deleted,
      })),
      createdAt: Value(updatedAt),
    ));
  }

  Shelf _fromRow(ShelvesTableData row) => Shelf(
        id: row.id,
        name: row.name,
        description: row.description,
        sortOrder: row.sortOrder,
        updatedAt: row.updatedAt,
      );
}
