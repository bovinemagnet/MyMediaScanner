import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/series_repository_impl.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live check that two devices which record the same series on their own
/// end up sharing it (#205), against a real PostgreSQL 13+ server with
/// every migration applied.
///
/// Opt-in: skipped unless MMS_TEST_PG_PORT is set. Point it at a
/// throwaway database — the test writes rows to `media_items` and
/// `series`. See `postgres_change_cursor_live_test.dart` for the other
/// MMS_TEST_PG_* variables. The live tests share one database, so run
/// them with `--concurrency 1`.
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
    await server.execute("DELETE FROM media_items WHERE id LIKE 'check-%'");
    await server
        .execute("DELETE FROM series WHERE external_id LIKE 'check:%'");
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

  test('both devices end with one series that holds both films', () async {
    SharedPreferences.setMockInitialValues({});
    // Two devices, two separate databases.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final a = _Device(config);
    final b = _Device(config);
    addTearDown(a.close);
    addTearDown(b.close);
    await a.saveFilm('check-1');
    await b.saveFilm('check-2');

    await a.sync();
    await b.sync();
    await a.sync();

    final ids = <String>{};
    for (final device in [a, b]) {
      final series = (await device.series.watchAllWithCounts().first)
          .where((s) => s.series.externalId == 'check:1')
          .single;
      expect(series.ownedCount, 2);
      ids.add(series.series.id);
      expect(await device.db.syncLogDao.getPending(), isEmpty);
    }
    expect(ids, hasLength(1));
  }, skip: skip);
}

class _Device {
  _Device(PostgresConfig config)
      : db = AppDatabase.forTesting(NativeDatabase.memory()),
        client = PostgresSyncClient(config: config);

  final AppDatabase db;
  final PostgresSyncClient client;
  late final series =
      SeriesRepositoryImpl(dao: db.seriesDao, syncLogDao: db.syncLogDao);
  late final _sync = SyncRepositoryImpl(
    mediaItemsDao: db.mediaItemsDao,
    syncLogDao: db.syncLogDao,
    syncClient: client,
  );

  Future<void> saveFilm(String id) async {
    final seriesId = await series.upsert(
      externalId: 'check:1',
      name: 'Collection',
      mediaType: MediaType.film,
      source: 'check',
    );
    await MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    ).save(MediaItem(
      id: id,
      barcode: id,
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: id,
      seriesId: seriesId,
      dateAdded: 1000,
      dateScanned: 1000,
      updatedAt: 1000,
    ));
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
