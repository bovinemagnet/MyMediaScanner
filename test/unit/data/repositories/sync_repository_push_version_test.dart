import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/sync_conflict.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSyncClient extends Mock implements PostgresSyncClient {}

/// The server refuses an upload when another device has written a newer
/// version of the row since this device's last pull (#143). These tests
/// cover what the push does with a refused entry; the check itself is
/// covered by postgres_push_version_check_live_test.
void main() {
  late AppDatabase db;
  late _MockSyncClient client;
  late SyncRepositoryImpl repo;
  late MediaItemRepositoryImpl mediaRepo;

  /// Rows the fake server holds for each table; an upload older than the
  /// row there is refused.
  late Map<String, Map<String, dynamic>> server;

  /// Every accepted upload, in order.
  late List<Map<String, dynamic>> accepted;

  setUp(() {
    SharedPreferences.setMockInitialValues({'sync_pull_cursor_txid': 700});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    client = _MockSyncClient();
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    mediaRepo = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    server = {};
    accepted = [];

    when(() => client.fetchPullHorizon()).thenAnswer((_) async => 900);
    when(() => client.pullRecords(any(), sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((i) async {
      final row = server[i.positionalArguments[0]];
      return [?row];
    });
    when(() => client.upsertRecords(any(), any(),
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((i) async {
      final table = i.positionalArguments[0] as String;
      final record =
          (i.positionalArguments[1] as List<Map<String, dynamic>>).single;
      final stored = server[table];
      if (stored != null &&
          (stored['updated_at'] as int) > (record['updated_at'] as int)) {
        return [record];
      }
      server[table] = record;
      accepted.add(record);
      return [];
    });
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  MediaItem item({required String title, required int updatedAt}) => MediaItem(
        id: 'm1',
        barcode: 'bc-m1',
        barcodeType: 'ean13',
        mediaType: MediaType.book,
        title: title,
        dateAdded: 1000,
        dateScanned: 1000,
        updatedAt: updatedAt,
      );

  Future<void> queueTag(String logId, String name, int updatedAt) async {
    await db.into(db.tagsTable).insertOnConflictUpdate(
        TagsTableCompanion.insert(id: 't1', name: name, updatedAt: updatedAt));
    await db.syncLogDao.insertLog(SyncLogTableCompanion.insert(
      id: logId,
      entityType: 'tag',
      entityId: 't1',
      operation: 'update',
      payloadJson: '{"id":"t1","name":"$name","colour":null,'
          '"updated_at":$updatedAt,"deleted":0}',
      // Recent, as a pull purges completed entries older than 30 days.
      createdAt: DateTime.now().millisecondsSinceEpoch + updatedAt,
      synced: const Value(0),
    ));
  }

  Map<String, dynamic> remoteTag(int updatedAt) => {
        'id': 't1',
        'name': 'Remote',
        'colour': null,
        'updated_at': updatedAt,
        'deleted': 0,
      };

  test('an upload is checked against the last pull', () async {
    await queueTag('l1', 'Local', 5000);

    await repo.pushChanges();

    verify(() => client.upsertRecords('tags', any(), sinceTxid: 700))
        .called(1);
  });

  test('a refused tag edit gives way to the newer remote one', () async {
    await queueTag('l1', 'Local', 5000);
    server['tags'] = remoteTag(9000);

    await repo.pushChanges();

    expect((await db.tagsDao.getById('t1'))!.name, 'Remote');
    expect(await db.syncLogDao.getPending(), isEmpty);
    expect(accepted, isEmpty);
    final entry = (await repo.getSyncHistory()).single;
    expect(entry.resolvedBy, 'remote');
    expect(entry.errorMessage, isNull);
  });

  test('a refused media item edited at about the same time becomes a '
      'conflict and stays queued', () async {
    await mediaRepo.save(item(title: 'Local', updatedAt: 5000));
    server['media_items'] = {
      'id': 'm1',
      'title': 'Remote',
      'updated_at': 9000,
      'deleted': 0,
    };
    final statuses = <SyncStatus>[];
    final sub = repo.watchSyncStatus().listen(statuses.add);

    await repo.pushChanges();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    final titles =
        (await repo.getConflicts()).where((c) => c.fieldName == 'title');
    expect(titles.map((c) => (c.localValue, c.remoteValue)),
        [('Local', 'Remote')]);
    expect(await db.syncLogDao.getPending(), hasLength(1));
    expect(accepted, isEmpty);
    expect((await db.mediaItemsDao.getById('m1'))!.syncedAt, isNull,
        reason: 'nothing was uploaded');
    expect(statuses.last.isSyncing, isFalse);
    expect(statuses.last.conflictCount, greaterThan(0));
  });

  test('the value chosen for such a conflict is uploaded by the next push',
      () async {
    await mediaRepo.save(item(title: 'Local', updatedAt: 5000));
    server['media_items'] = {
      'id': 'm1',
      'title': 'Remote',
      'updated_at': 9000,
      'deleted': 0,
    };
    when(() => client.pullRecordsByIds('media_items', ['m1']))
        .thenAnswer((_) async => [server['media_items']!]);
    await repo.pushChanges();
    final conflicts = await repo.getConflicts();
    expect(conflicts, isNotEmpty);

    await repo.resolveConflicts([
      for (final c in conflicts)
        c.copyWith(resolution: ConflictResolution.keepLocal),
    ]);
    await repo.pushChanges();

    expect(accepted.map((r) => r['title']), ['Local']);
    expect(await db.syncLogDao.getPending(), isEmpty);
  });

  test('a refused media item edited long before takes the remote version',
      () async {
    await mediaRepo.save(item(title: 'Local', updatedAt: 5000));
    server['media_items'] = {
      'id': 'm1',
      'title': 'Remote',
      'updated_at': 500000,
      'deleted': 0,
    };

    await repo.pushChanges();

    expect((await db.mediaItemsDao.getById('m1'))!.title, 'Remote');
    expect(await db.syncLogDao.getPending(), isEmpty);
    expect(await repo.getConflicts(), isEmpty);
    expect(server['media_items']!['title'], 'Remote');
  });

  test('a refused edit is dropped when a later one for the same row is '
      'queued', () async {
    await queueTag('l1', 'First', 5000);
    await queueTag('l2', 'Second', 9000);
    server['tags'] = remoteTag(7000);

    await repo.pushChanges();

    expect(accepted.map((r) => r['name']), ['Second']);
    expect((await db.tagsDao.getById('t1'))!.name, 'Second');
    expect(await db.syncLogDao.getPending(), isEmpty);
  });

  test('an edit refused again stays queued for the next sync', () async {
    await queueTag('l1', 'Local', 5000);
    var uploads = 0;
    when(() => client.upsertRecords(any(), any(),
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((i) async {
      uploads++;
      return i.positionalArguments[1] as List<Map<String, dynamic>>;
    });

    await repo.pushChanges();

    expect(uploads, 2);
    final pending = (await db.syncLogDao.getPending()).single;
    expect(pending.errorMessage, isNull);
    expect((await db.tagsDao.getById('t1'))!.name, 'Local');
  });

  test('an accepted push does not pull again', () async {
    await queueTag('l1', 'Local', 5000);

    await repo.pushChanges();

    verifyNever(() => client.fetchPullHorizon());
  });
}
