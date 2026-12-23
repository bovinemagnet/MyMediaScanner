import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:postgres/postgres.dart';

/// Live check that a loan's due date and an item's current value survive
/// a push and a pull (#157) against a real PostgreSQL 13+ server with
/// every migration applied.
///
/// Opt-in: skipped unless MMS_TEST_PG_PORT is set. Point it at a
/// throwaway database — the test writes rows to `media_items`,
/// `borrowers` and `loans`. See `postgres_change_cursor_live_test.dart`
/// for the other MMS_TEST_PG_* variables.
void main() {
  final env = Platform.environment;
  final port = int.tryParse(env['MMS_TEST_PG_PORT'] ?? '');
  final skip = port == null ? 'MMS_TEST_PG_PORT not set' : null;

  late PostgresSyncClient client;
  late Connection admin;

  Future<void> deleteRows() async {
    for (final table in ['loans', 'borrowers', 'media_items']) {
      await admin.execute("DELETE FROM $table WHERE id LIKE 'live-%'");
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
    admin = await Connection.open(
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
    await admin.close();
    await client.close();
  });

  test('a media item keeps its current value', () async {
    await client.upsertRecords('media_items', [
      {
        'id': 'live-item',
        'title': 'Item',
        // Not exactly representable in a 4-byte REAL column.
        'current_value': 12.99,
        'current_value_as_of': 1766448000000,
      },
    ]);

    final row =
        (await client.pullRecordsByIds('media_items', ['live-item'])).single;

    expect(row['current_value'], 12.99);
    expect(row['current_value_as_of'], 1766448000000);
  }, skip: skip);

  test('a loan keeps its due date', () async {
    await admin.execute(
      "INSERT INTO media_items (id, title) VALUES ('live-item', 'Item')",
    );
    await admin.execute(
      'INSERT INTO borrowers (id, name, updated_at) '
      "VALUES ('live-borrower', 'Alice', 1)",
    );

    await client.upsertRecords('loans', [
      {
        'id': 'live-loan',
        'media_item_id': 'live-item',
        'borrower_id': 'live-borrower',
        'lent_at': 1766448000000,
        'due_at': 1767657600000,
        'updated_at': 1766448000000,
      },
    ]);

    final row =
        (await client.pullRecordsByIds('loans', ['live-loan'])).single;

    expect(row['due_at'], 1767657600000);
  }, skip: skip);
}
