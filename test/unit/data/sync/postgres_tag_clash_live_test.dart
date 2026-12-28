import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/data/repositories/tag_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/tag.dart';
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live check that devices which each make a tag with the same name end up
/// sharing one, against a real PostgreSQL 13+ server with every migration
/// applied.
///
/// Opt-in: skipped unless MMS_TEST_PG_PORT is set. Point it at a
/// throwaway database — the test writes rows to `media_items`, `tags` and
/// `media_item_tags`. See `postgres_change_cursor_live_test.dart` for the
/// other MMS_TEST_PG_* variables. The live tests share one database, so
/// run them with `--concurrency 1`.
void main() {
  final env = Platform.environment;
  final port = int.tryParse(env['MMS_TEST_PG_PORT'] ?? '');
  final skip = port == null ? 'MMS_TEST_PG_PORT not set' : null;

  late PostgresConfig config;

  Future<void> deleteRows() async {
    final server = await Connection.open(
      Endpoint(
        host: config.host,
        port: config.port,
        database: config.database,
        username: config.username,
        password: config.password,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    // The assignments go with them.
    await server.execute("DELETE FROM media_items WHERE id LIKE 'check-%'");
    await server.execute("DELETE FROM tags WHERE id LIKE 'check-%'");
    await server.close();
  }

  setUp(() async {
    config = PostgresConfig(
      host: env['MMS_TEST_PG_HOST'] ?? 'localhost',
      port: port ?? 5432,
      database: env['MMS_TEST_PG_DB'] ?? 'mms',
      username: env['MMS_TEST_PG_USER'] ?? 'mms',
      password: env['MMS_TEST_PG_PASSWORD'] ?? '',
      requireTls: false,
    );
    await deleteRows();
  });

  tearDown(deleteRows);

  // Either device may have made the tag that is kept.
  for (final (first, second) in [('1', '2'), ('2', '1')]) {
    test('tag $first synced before tag $second: every device has one tag',
        () async {
      SharedPreferences.setMockInitialValues({});
      // Separate devices, separate databases.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final a = _Device(config);
      final b = _Device(config);
      final fresh = _Device(config);
      for (final device in [a, b, fresh]) {
        addTearDown(device.close);
      }
      await a.saveTaggedFilm('check-film-a', tagId: 'check-tag-$first');
      await b.saveTaggedFilm('check-film-b', tagId: 'check-tag-$second');

      await a.sync();
      await b.sync();
      await a.sync();
      await fresh.sync();

      for (final device in [a, b, fresh]) {
        expect((await device.tags.watchAll().first).map((t) => t.id),
            ['check-tag-1']);
        expect(await device.tags.getTagNamesByMediaItemId(), {
          'check-film-a': ['Gift'],
          'check-film-b': ['Gift'],
        });
        expect(await device.db.syncLogDao.getPending(), isEmpty);
      }

      // Taking the tag off reaches the others, whichever id it came with.
      await fresh.tags.removeFromMediaItem('check-tag-1', 'check-film-a');
      await fresh.tags.removeFromMediaItem('check-tag-1', 'check-film-b');
      final later = _Device(config);
      addTearDown(later.close);
      for (final device in [fresh, a, b, later]) {
        await device.sync();
        expect(await device.tags.getTagNamesByMediaItemId(), isEmpty);
      }
    }, skip: skip);
  }
}

class _Device {
  _Device(PostgresConfig config)
      : db = AppDatabase.forTesting(NativeDatabase.memory()),
        client = PostgresSyncClient(config: config);

  final AppDatabase db;
  final PostgresSyncClient client;
  late final tags =
      TagRepositoryImpl(tagsDao: db.tagsDao, syncLogDao: db.syncLogDao);
  late final _sync = SyncRepositoryImpl(
    mediaItemsDao: db.mediaItemsDao,
    syncLogDao: db.syncLogDao,
    syncClient: client,
  );

  Future<void> saveTaggedFilm(String id, {required String tagId}) async {
    await MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    ).save(MediaItem(
      id: id,
      barcode: id,
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: id,
      dateAdded: 1000,
      dateScanned: 1000,
      updatedAt: 1000,
    ));
    await tags.save(Tag(id: tagId, name: 'Gift', updatedAt: 1000));
    await tags.assignToMediaItem(tagId, id);
  }

  Future<void> sync() async {
    // The devices share this process's preferences, so forget the other
    // one's progress.
    await SyncRepositoryImpl.clearPullProgress();
    await _sync.pullChanges();
    await _sync.pushChanges();
  }

  Future<void> close() async {
    await _sync.dispose();
    await client.close();
    await db.close();
  }
}
