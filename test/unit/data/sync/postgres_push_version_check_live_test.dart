import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/data/repositories/tag_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/sync_conflict.dart';
import 'package:mymediascanner/domain/entities/tag.dart';
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live check that a push cannot overwrite a newer edit another device
/// made since this device's last pull (#143), against a real PostgreSQL
/// 13+ server with every migration applied.
///
/// Opt-in: skipped unless MMS_TEST_PG_PORT is set. Point it at a
/// throwaway database — the test writes rows to `media_items`, `tags`
/// and `media_item_tags`. See `postgres_change_cursor_live_test.dart`
/// for the other MMS_TEST_PG_* variables. The live tests share one
/// database, so run them with `--concurrency 1`.
void main() {
  final env = Platform.environment;
  final port = int.tryParse(env['MMS_TEST_PG_PORT'] ?? '');
  final skip = port == null ? 'MMS_TEST_PG_PORT not set' : null;

  late PostgresSyncClient client;

  /// Plays the other device.
  late Connection other;

  Future<void> deleteRows() async {
    await other
        .execute("DELETE FROM media_item_tags WHERE tag_id LIKE 'check-%'");
    for (final table in ['tags', 'media_items']) {
      await other.execute("DELETE FROM $table WHERE id LIKE 'check-%'");
    }
  }

  setUp(() async {
    final config = PostgresConfig(
      host: env['MMS_TEST_PG_HOST'] ?? 'localhost',
      port: port ?? 5432,
      database: env['MMS_TEST_PG_DB'] ?? 'mms',
      username: env['MMS_TEST_PG_USER'] ?? 'mms',
      password: env['MMS_TEST_PG_PASSWORD'] ?? '',
      requireTls: false,
    );
    client = PostgresSyncClient(config: config);
    other = await Connection.open(
      Endpoint(
        host: config.host,
        port: config.port,
        database: config.database,
        username: config.username,
        password: config.password,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    await deleteRows();
  });

  tearDown(() async {
    await deleteRows();
    await other.close();
    await client.close();
  });

  Future<void> otherSavesTag(String name, int updatedAt) => other.execute(
        'INSERT INTO tags (id, name, updated_at) '
        "VALUES ('check-tag', '$name', $updatedAt) ON CONFLICT (id) "
        'DO UPDATE SET name = EXCLUDED.name, updated_at = EXCLUDED.updated_at',
      );

  Future<Object?> storedTagName() async =>
      (await other.execute("SELECT name FROM tags WHERE id = 'check-tag'"))
          .single
          .single;

  Map<String, dynamic> tag(String name, int updatedAt, {String? id}) => {
        'id': id ?? 'check-tag',
        'name': name,
        'updated_at': updatedAt,
        'deleted': 0,
      };

  group('upsertRecords', () {
    test('refuses an older edit of a row changed since the pull and keeps '
        'the rest of the batch', () async {
      final cursor = await client.fetchPullHorizon();
      await otherSavesTag('Other', 2000);
      final older = tag('Mine', 1000);

      final refused = await client.upsertRecords(
          'tags', [older, tag('New', 1000, id: 'check-new')],
          sinceTxid: cursor);

      expect(refused, [older]);
      expect(await storedTagName(), 'Other');
      expect(await client.pullRecordsByIds('tags', ['check-new']),
          hasLength(1));
    }, skip: skip);

    test('waits for an upload in progress and is checked against its result',
        () async {
      final cursor = await client.fetchPullHorizon();
      await other.execute('BEGIN');
      await otherSavesTag('Other', 2000);

      final upload = client
          .upsertRecords('tags', [tag('Mine', 1000)], sinceTxid: cursor);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await other.execute('COMMIT');

      expect(await upload, hasLength(1));
      expect(await storedTagName(), 'Other');
    }, skip: skip);

    test('accepts a newer edit and one of the same age', () async {
      final cursor = await client.fetchPullHorizon();
      await otherSavesTag('Other', 2000);

      expect(
          await client.upsertRecords('tags', [tag('Same age', 2000)],
              sinceTxid: cursor),
          isEmpty);
      expect(await storedTagName(), 'Same age');
      expect(
          await client.upsertRecords('tags', [tag('Newer', 3000)],
              sinceTxid: cursor),
          isEmpty);
      expect(await storedTagName(), 'Newer');
    }, skip: skip);

    test('accepts an edit made after pulling the row, even from a device '
        'whose clock is behind', () async {
      await otherSavesTag('Other', 2000);
      final cursor = await client.fetchPullHorizon();

      final refused = await client
          .upsertRecords('tags', [tag('Mine', 1000)], sinceTxid: cursor);

      expect(refused, isEmpty);
      expect(await storedTagName(), 'Mine');
    }, skip: skip);

    test('checks every row when nothing has been pulled yet', () async {
      await otherSavesTag('Other', 2000);

      final refused = await client.upsertRecords('tags', [tag('Mine', 1000)]);

      expect(refused, hasLength(1));
      expect(await storedTagName(), 'Other');
    }, skip: skip);

    test('checks tag assignments, which have a composite key', () async {
      final cursor = await client.fetchPullHorizon();
      await otherSavesTag('Tag', 1);
      await other.execute(
          "INSERT INTO media_items (id, title) VALUES ('check-item', 'Item')");
      await other.execute('INSERT INTO media_item_tags '
          '(media_item_id, tag_id, updated_at, deleted) '
          "VALUES ('check-item', 'check-tag', 2000, 1)");
      final older = {
        'media_item_id': 'check-item',
        'tag_id': 'check-tag',
        'updated_at': 1000,
        'deleted': 0,
      };

      final refused = await client
          .upsertRecords('media_item_tags', [older], sinceTxid: cursor);

      expect(refused, [older]);
    }, skip: skip);
  });

  group('two devices', () {
    late AppDatabase db;
    late SyncRepositoryImpl repo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = SyncRepositoryImpl(
        mediaItemsDao: db.mediaItemsDao,
        syncLogDao: db.syncLogDao,
        syncClient: client,
      );
    });

    tearDown(() async {
      await repo.dispose();
      await db.close();
    });

    Future<void> sync() async {
      await repo.pullChanges();
      await repo.pushChanges();
    }

    test('an older tag edit does not win when the other device uploads '
        'between the pull and the push', () async {
      await TagRepositoryImpl(tagsDao: db.tagsDao, syncLogDao: db.syncLogDao)
          .save(const Tag(id: 'check-tag', name: 'Mine', updatedAt: 1000));
      final mine = (await db.tagsDao.getById('check-tag'))!.updatedAt;

      await repo.pullChanges();
      await otherSavesTag('Other', mine + 1000);
      await repo.pushChanges();

      expect(await storedTagName(), 'Other');
      expect((await db.tagsDao.getById('check-tag'))!.name, 'Other');
      expect(await db.syncLogDao.getPending(), isEmpty);
    }, skip: skip);

    test('a media item becomes a conflict, and the value chosen for it '
        'reaches the server without being asked for again', () async {
      await MediaItemRepositoryImpl(
        mediaItemsDao: db.mediaItemsDao,
        syncLogDao: db.syncLogDao,
      ).save(const MediaItem(
        id: 'check-item',
        barcode: 'bc',
        barcodeType: 'ean13',
        mediaType: MediaType.book,
        title: 'Mine',
        dateAdded: 1000,
        dateScanned: 1000,
        updatedAt: 1000,
      ));

      await repo.pullChanges();
      await other.execute(
        'INSERT INTO media_items (id, barcode, barcode_type, media_type, '
        'title, updated_at) '
        "VALUES ('check-item', 'bc', 'ean13', 'book', 'Other', 2000)",
      );
      await repo.pushChanges();

      final conflicts = await repo.getConflicts();
      expect(conflicts.map((c) => (c.fieldName, c.localValue, c.remoteValue)),
          contains(('title', 'Mine', 'Other')));

      await repo.resolveConflicts([
        for (final c in conflicts)
          c.copyWith(resolution: ConflictResolution.keepLocal),
      ]);
      await sync();

      final stored =
          (await client.pullRecordsByIds('media_items', ['check-item'])).single;
      expect(stored['title'], 'Mine');
      expect(await repo.getConflicts(), isEmpty);
      expect(await db.syncLogDao.getPending(), isEmpty);
    }, skip: skip);
  });
}
