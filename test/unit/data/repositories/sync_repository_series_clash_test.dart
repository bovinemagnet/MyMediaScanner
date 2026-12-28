// Tests for pulling a series that this device has already recorded under
// an id of its own (#205). Each device makes up the id, but a series can be
// stored only once per external id, here and on the server.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/series_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSyncClient extends Mock implements PostgresSyncClient {}

void main() {
  late AppDatabase db;
  late SyncRepositoryImpl repo;
  late SeriesRepositoryImpl seriesRepo;
  late String localId;

  /// Every uploaded record, in order, with its table.
  late List<(String, Map<String, dynamic>)> uploads;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final client = _MockSyncClient();
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    seriesRepo =
        SeriesRepositoryImpl(dao: db.seriesDao, syncLogDao: db.syncLogDao);
    uploads = [];

    when(() => client.fetchPullHorizon()).thenAnswer((_) async => 900);
    when(() => client.pullRecords(any(), sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((_) async => []);
    when(() => client.pullRecords('series',
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((_) async => [
          {
            'id': 'server-id',
            'external_id': 'tmdb:2344',
            'name': 'The Matrix Collection',
            'media_type': 'film',
            'source': 'tmdb',
            'total_count': 4,
            // Older than the local row: the server's id is used anyway.
            'updated_at': 1,
            'deleted': 0,
          },
        ]);
    when(() => client.upsertRecords(any(), any(),
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((i) async {
      uploads.add((
        i.positionalArguments[0] as String,
        (i.positionalArguments[1] as List<Map<String, dynamic>>).single,
      ));
      return [];
    });

    localId = await seriesRepo.upsert(
      externalId: 'tmdb:2344',
      name: 'The Matrix Collection',
      mediaType: MediaType.film,
      source: 'tmdb',
      totalCount: 4,
    );
    final otherId = await seriesRepo.upsert(
      externalId: 'tmdb:10',
      name: 'Star Wars Collection',
      mediaType: MediaType.film,
      source: 'tmdb',
    );
    final items = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    for (final (id, seriesId) in [('matrix', localId), ('jedi', otherId)]) {
      await items.save(MediaItem(
        id: id,
        barcode: id,
        barcodeType: 'ean13',
        mediaType: MediaType.film,
        title: id,
        seriesId: seriesId,
        seriesPosition: 1,
        dateAdded: 1000,
        dateScanned: 1000,
        updatedAt: 1000,
      ));
    }
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  test("the pull finishes and the series takes the server's id", () async {
    await repo.pullChanges();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('sync_pull_cursor_txid'), 900);
    expect(await db.seriesDao.getById(localId), isNull);
    final series = await seriesRepo.watchAllWithCounts().first;
    expect(series.map((s) => (s.series.externalId, s.ownedCount)),
        unorderedEquals([('tmdb:2344', 1), ('tmdb:10', 1)]));
    expect((await seriesRepo.findByExternalId('tmdb:2344'))!.id, 'server-id');
  });

  test('its items move to that id and keep everything else', () async {
    final jediBefore = await db.mediaItemsDao.getById('jedi');

    await repo.pullChanges();

    final matrix = (await db.mediaItemsDao.getById('matrix'))!;
    expect(matrix.seriesId, 'server-id');
    expect(matrix.seriesPosition, 1);
    expect(matrix.title, 'matrix');
    expect(matrix.updatedAt, greaterThan(1000));
    expect(await db.mediaItemsDao.getById('jedi'), jediBefore);
  });

  test('the push sends the moved items but not the replaced series',
      () async {
    await repo.pullChanges();
    await repo.pushChanges();

    final seriesIds =
        uploads.where((u) => u.$1 == 'series').map((u) => u.$2['id']);
    expect(seriesIds, isNot(contains(localId)));
    expect(seriesIds, hasLength(1), reason: 'the other series is still sent');
    final matrix = uploads
        .where((u) => u.$1 == 'media_items' && u.$2['id'] == 'matrix')
        .last
        .$2;
    expect(matrix['series_id'], 'server-id');
    expect(matrix['title'], 'matrix');
    expect(await db.syncLogDao.getPending(), isEmpty);
  });

  test('an item the server already has is sent again', () async {
    for (final log in await db.syncLogDao.getPending()) {
      await db.syncLogDao.markSynced(log.id);
    }

    await repo.pullChanges();

    final log = (await db.syncLogDao.getPending()).single;
    expect((log.entityType, log.entityId), ('media_item', 'matrix'));
    final payload = jsonDecode(log.payloadJson) as Map<String, dynamic>;
    expect(payload['series_id'], 'server-id');
    expect(payload['updated_at'], greaterThan(1000));
  });
}
