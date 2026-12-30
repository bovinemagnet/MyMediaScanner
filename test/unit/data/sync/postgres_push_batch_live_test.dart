import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/location_repository_impl.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/data/repositories/tag_repository_impl.dart';
import 'package:mymediascanner/domain/entities/location.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/tag.dart';
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live check that a push in batches (#143) stores every row, against a
/// real PostgreSQL 13+ server with every migration applied.
///
/// Opt-in: skipped unless MMS_TEST_PG_PORT is set. Point it at a
/// throwaway database — the test writes rows to `media_items`, `tags`,
/// `media_item_tags` and `locations`. See
/// `postgres_change_cursor_live_test.dart` for the other MMS_TEST_PG_*
/// variables. The live tests share one database, so run them with
/// `--concurrency 1`.
void main() {
  final env = Platform.environment;
  final port = int.tryParse(env['MMS_TEST_PG_PORT'] ?? '');
  final skip = port == null ? 'MMS_TEST_PG_PORT not set' : null;

  late PostgresSyncClient client;
  late AppDatabase db;
  late SyncRepositoryImpl repo;
  late MediaItemRepositoryImpl items;
  late TagRepositoryImpl tags;

  Future<void> deleteRows() async {
    final server = await Connection.open(
      Endpoint(
        host: client.config.host,
        port: client.config.port,
        database: client.config.database,
        username: client.config.username,
        password: client.config.password,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    await server
        .execute("DELETE FROM media_item_tags WHERE tag_id LIKE 'batch-%'");
    for (final table in ['tags', 'media_items', 'locations']) {
      await server.execute("DELETE FROM $table WHERE id LIKE 'batch-%'");
    }
    await server.close();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = PostgresSyncClient(
      config: PostgresConfig(
        host: env['MMS_TEST_PG_HOST'] ?? 'localhost',
        port: port ?? 5432,
        database: env['MMS_TEST_PG_DB'] ?? 'mms',
        username: env['MMS_TEST_PG_USER'] ?? 'mms',
        password: env['MMS_TEST_PG_PASSWORD'] ?? '',
        requireTls: false,
      ),
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    items = MediaItemRepositoryImpl(
        mediaItemsDao: db.mediaItemsDao, syncLogDao: db.syncLogDao);
    tags = TagRepositoryImpl(tagsDao: db.tagsDao, syncLogDao: db.syncLogDao);
    if (skip == null) await deleteRows();
  });

  tearDown(() async {
    if (skip == null) await deleteRows();
    await repo.dispose();
    await db.close();
    await client.close();
  });

  /// Every other item has the optional values, so each batch mixes empty
  /// and filled columns.
  MediaItem item(int i, {String title = 'Film'}) => MediaItem(
        id: 'batch-$i',
        barcode: 'bc-$i',
        barcodeType: 'ean13',
        mediaType: MediaType.film,
        title: '$title $i',
        year: i.isOdd ? 1990 + i % 30 : null,
        userRating: i.isOdd ? 4 : null,
        pricePaid: i.isOdd ? 9.99 : null,
        genres: i.isOdd ? const ['Drama'] : const [],
        dateAdded: 1000,
        dateScanned: 1000,
        updatedAt: 1000 + i,
      );

  Future<List<Map<String, dynamic>>> stored(String table, int count) =>
      client.pullRecordsByIds(
          table, [for (var i = 0; i < count; i++) 'batch-$i']);

  test('every queued row is stored with its own values', () async {
    for (var i = 0; i < 120; i++) {
      await items.save(item(i));
    }
    // Queued before the tag it needs reaches the server.
    await tags.save(const Tag(id: 'batch-0', name: 'Batch', updatedAt: 1000));
    for (var i = 0; i < 60; i++) {
      await tags.assignToMediaItem('batch-0', 'batch-$i');
    }
    await items.update(item(7, title: 'Renamed'));

    await repo.pushChanges();

    expect(await db.syncLogDao.getPending(), isEmpty);
    final rows = await stored('media_items', 120);
    expect(rows, hasLength(120));
    for (final row in rows) {
      final i = int.parse((row['id'] as String).substring(6));
      expect(row['title'], i == 7 ? 'Renamed 7' : 'Film $i');
      expect(row['user_rating'], i.isOdd ? 4.0 : null);
      expect(row['price_paid'], i.isOdd ? 9.99 : null);
      expect(row['year'], i.isOdd ? 1990 + i % 30 : null);
    }
    final assigned = await client.pullRecords('media_item_tags');
    expect(assigned.where((r) => r['tag_id'] == 'batch-0'), hasLength(60));
  }, skip: skip);

  test('one row the server rejects does not hold back its batch', () async {
    for (var i = 0; i < 5; i++) {
      // PostgreSQL text cannot hold a NUL character.
      await items.save(item(i, title: i == 2 ? 'Bad\u0000' : 'Film'));
    }

    await expectLater(repo.pushChanges(), throwsA(isA<Exception>()));

    final pending = (await db.syncLogDao.getPending()).single;
    expect(pending.entityId, 'batch-2');
    expect(pending.errorMessage, isNotNull);
    expect((await stored('media_items', 5)).map((r) => r['id']),
        unorderedEquals(['batch-0', 'batch-1', 'batch-3', 'batch-4']));
  }, skip: skip);

  test('a location moved into one created much later is accepted', () async {
    final locations = LocationRepositoryImpl(
        dao: db.locationsDao, syncLogDao: db.syncLogDao);
    Location location(int i, {String? parent}) => Location(
        id: 'batch-$i', name: 'L$i', parentId: parent, updatedAt: 1000 + i);
    for (var i = 0; i < 70; i++) {
      await locations.create(location(i));
    }
    await locations.update(location(0, parent: 'batch-69'));

    await repo.pushChanges();

    expect(await db.syncLogDao.getPending(), isEmpty);
    expect(await stored('locations', 70), hasLength(70));
  }, skip: skip);
}
