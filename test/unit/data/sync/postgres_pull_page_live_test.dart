import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:postgres/postgres.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live check that a download in pages (#143) brings every row, against a
/// real PostgreSQL 13+ server with every migration applied.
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

  const count = PostgresSyncClient.pullPageSize * 2 + 1;

  late PostgresSyncClient client;
  late Connection server;

  Future<void> deleteRows() async {
    await server
        .execute("DELETE FROM media_item_tags WHERE tag_id LIKE 'page-%'");
    await server.execute("DELETE FROM tags WHERE id LIKE 'page-%'");
    await server.execute("DELETE FROM media_items WHERE id LIKE 'page-%'");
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
    server = await Connection.open(
      Endpoint(
        host: client.config.host,
        port: client.config.port,
        database: client.config.database,
        username: client.config.username,
        password: client.config.password,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    await deleteRows();
    // Ids in both cases, which the server may not order as Dart would.
    await server.execute(
      'INSERT INTO tags (id, name, updated_at) '
      "SELECT 'page-' || CASE WHEN i % 2 = 0 THEN upper(md5(i::text)) "
      "ELSE md5(i::text) END, 'Page ' || i, 1 "
      'FROM generate_series(1, $count) i',
    );
    await server.execute(
      'INSERT INTO media_items (id, barcode, barcode_type, media_type, '
      'title, date_added, date_scanned, updated_at) '
      "SELECT 'page-item-' || i, i::text, 'ean13', 'film', 'Film ' || i, "
      '1, 1, 1 FROM generate_series(1, 2) i',
    );
    await server.execute(
      'INSERT INTO media_item_tags (media_item_id, tag_id, updated_at) '
      'SELECT m.id, t.id, 1 FROM media_items m, tags t '
      "WHERE m.id LIKE 'page-%' AND t.id LIKE 'page-%'",
    );
  });

  tearDown(() async {
    await deleteRows();
    await server.close();
    await client.close();
  });

  /// Every page of [table], one after the other.
  Future<List<List<Map<String, dynamic>>>> pages(
    String table, {
    int? sinceTxid,
    Future<void> Function()? betweenPages,
  }) async {
    final pages = <List<Map<String, dynamic>>>[];
    do {
      if (pages.isNotEmpty) await betweenPages?.call();
      pages.add(await client.pullRecords(
        table,
        sinceTxid: sinceTxid,
        after: pages.isEmpty ? null : pages.last.last,
      ));
    } while (pages.last.length == PostgresSyncClient.pullPageSize);
    return pages;
  }

  test('the pages hold every row exactly once', () async {
    for (final (table, key, expected) in [
      ('tags', ['id'], count),
      ('media_item_tags', ['media_item_id', 'tag_id'], count * 2),
    ]) {
      final rows = [for (final page in await pages(table)) ...page];
      final keys = rows
          .where((r) => (r['tag_id'] ?? r['id']).toString().startsWith('page-'))
          .map((r) => key.map((c) => r[c]).join('|'))
          .toList();

      expect(keys, hasLength(expected), reason: table);
      expect(keys.toSet(), hasLength(expected), reason: table);
      expect(await client.countRecords(table), rows.length, reason: table);
    }
  }, skip: skip);

  test('rows changed by another device between two pages do not disturb '
      'the download, and come with the next one', () async {
    final horizon = await client.fetchPullHorizon();
    final first = (await client.pullRecords('tags')).first['id'];
    var changed = false;

    final before = await pages('tags', betweenPages: () async {
      if (changed) return;
      changed = true;
      await server.execute(
        Sql.named("UPDATE tags SET name = 'Changed' WHERE id = @id"),
        parameters: {'id': first},
      );
      await server.execute('INSERT INTO tags (id, name, updated_at) '
          "VALUES ('page-', 'New', 1)");
    });

    final ids = [for (final page in before) ...page.map((r) => r['id'])];
    expect(ids.toSet(), hasLength(ids.length));
    final next = await pages('tags', sinceTxid: horizon);
    expect(
      next.single.map((r) => (r['id'], r['name'])),
      unorderedEquals([(first, 'Changed'), ('page-', 'New')]),
    );
    expect(await client.countRecords('tags', sinceTxid: horizon), 2);
  }, skip: skip);

  test('a first download stores every row', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    addTearDown(() async {
      await repo.dispose();
      await db.close();
    });

    await repo.pullChanges();

    final tags = await db.select(db.tagsTable).get();
    final assigned = await db.select(db.mediaItemTagsTable).get();
    expect(tags.where((t) => t.id.startsWith('page-')), hasLength(count));
    expect(assigned.where((a) => a.tagId.startsWith('page-')),
        hasLength(count * 2));
  }, skip: skip);
}
