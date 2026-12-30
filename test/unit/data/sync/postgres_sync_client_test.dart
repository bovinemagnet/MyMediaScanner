import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:postgres/postgres.dart';

void main() {
  group('PostgresSyncClient', () {
    group('resolveSslMode', () {
      const base = PostgresConfig(
        host: 'db.example.com',
        port: 5432,
        database: 'media',
        username: 'user',
        password: 'secret',
      );

      test('verifies the server certificate by default when TLS is on', () {
        expect(
          PostgresSyncClient.resolveSslMode(base),
          SslMode.verifyFull,
        );
      });

      test('falls back to unverified TLS when verification is opted out', () {
        const config = PostgresConfig(
          host: 'db.example.com',
          port: 5432,
          database: 'media',
          username: 'user',
          password: 'secret',
          verifyCertificate: false,
        );
        expect(PostgresSyncClient.resolveSslMode(config), SslMode.require);
      });

      test('disables TLS when requireTls is off', () {
        const config = PostgresConfig(
          host: 'db.example.com',
          port: 5432,
          database: 'media',
          username: 'user',
          password: 'secret',
          requireTls: false,
        );
        expect(PostgresSyncClient.resolveSslMode(config), SslMode.disable);
      });
    });

    test('buildBatchUpsertSql generates correct SQL for multiple records', () {
      final records = [
        {'id': '1', 'title': 'A', 'updated_at': 100},
        {'id': '2', 'title': 'B', 'updated_at': 200},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      expect(result.sql, contains('INSERT INTO media_items'));
      expect(result.sql, contains('ON CONFLICT (id) DO UPDATE'));
      expect(result.params.length, 6); // 3 columns × 2 records
    });

    test('buildBatchUpsertSql handles single record', () {
      final records = [
        {'id': '1', 'title': 'A'},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      expect(result.sql, contains('INSERT INTO media_items'));
      expect(result.params.length, 2);
    });

    test('buildBatchUpsertSql generates correct value placeholders', () {
      final records = [
        {'id': '1', 'title': 'A'},
        {'id': '2', 'title': 'B'},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      // Should have two value clauses with sequential placeholders
      expect(result.sql, contains(r'($1, $2)'));
      expect(result.sql, contains(r'($3, $4)'));
    });

    test('buildBatchUpsertSql excludes id from update clause', () {
      final records = [
        {'id': '1', 'title': 'A', 'updated_at': 100},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      expect(result.sql, contains('title = EXCLUDED.title'));
      expect(result.sql, contains('updated_at = EXCLUDED.updated_at'));
      // id should not appear in the SET clause
      expect(result.sql, isNot(contains('id = EXCLUDED.id')));
    });

    test('buildBatchUpsertSql preserves parameter order', () {
      final records = [
        {'id': '1', 'title': 'First', 'updated_at': 100},
        {'id': '2', 'title': 'Second', 'updated_at': 200},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      expect(result.params, [
        '1', 'First', 100,
        '2', 'Second', 200,
      ]);
    });

    test('buildBatchUpsertSql throws on empty records list', () {
      // records.first is called immediately, so an empty list should throw
      expect(
        () => PostgresSyncClient.buildBatchUpsertSql('media_items', []),
        throwsA(isA<StateError>()),
      );
    });

    test('buildBatchUpsertSql produces single statement for exactly 50 records',
        () {
      final records = List.generate(
        50,
        (i) => {'id': '$i', 'title': 'Item $i', 'updated_at': i * 100},
      );

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      // Should contain 50 value rows (one per record)
      final valueMatches = RegExp(r'\(\$\d+, \$\d+, \$\d+\)').allMatches(result.sql);
      expect(valueMatches.length, 50);
      // Total params: 50 records × 3 columns
      expect(result.params.length, 150);
    });

    test('buildBatchUpsertSql produces correct param count for 51 records', () {
      final records = List.generate(
        51,
        (i) => {'id': '$i', 'title': 'Item $i', 'updated_at': i * 100},
      );

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      // buildBatchUpsertSql does not split — that is upsertRecords' job.
      // So we expect all 51 records in one statement.
      final valueMatches = RegExp(r'\(\$\d+, \$\d+, \$\d+\)').allMatches(result.sql);
      expect(valueMatches.length, 51);
      // Total params: 51 records × 3 columns
      expect(result.params.length, 153);
    });

    // #143: a row another device changed since the last pull must not be
    // overwritten by an older edit.
    group('buildBatchUpsertSql version check', () {
      final records = [
        {'id': '1', 'name': 'A', 'updated_at': 100},
      ];

      test('replaces a row only if it is unchanged since the pull or not '
          'newer, and returns the keys written', () {
        final result = PostgresSyncClient.buildBatchUpsertSql('tags', records,
            sinceTxid: 700);

        expect(
            result.sql,
            endsWith(r'WHERE tags.change_txid < $4 '
                'OR tags.updated_at <= EXCLUDED.updated_at RETURNING id'));
        expect(result.params, ['1', 'A', 100, 700]);
      });

      test('compares every row when there has been no pull', () {
        final result = PostgresSyncClient.buildBatchUpsertSql('tags', records);

        expect(
            result.sql,
            endsWith('WHERE tags.updated_at <= EXCLUDED.updated_at '
                'RETURNING id'));
        expect(result.params, ['1', 'A', 100]);
      });

      test('returns both key columns of a join table', () {
        final result =
            PostgresSyncClient.buildBatchUpsertSql('media_item_tags', [
          {'media_item_id': 'm1', 'tag_id': 't1', 'updated_at': 1},
        ]);

        expect(result.sql, endsWith('RETURNING media_item_id, tag_id'));
      });
    });

    group('buildBatchUpsertSql composite conflict targets', () {
      // The join tables have no `id` column — their PKs are composite.
      // A hard-coded `ON CONFLICT (id)` would fail at the SQL layer for
      // every push, so the conflict target must be derived per table.
      test('shelf_items conflicts on (shelf_id, media_item_id)', () {
        final records = [
          {
            'shelf_id': 's1',
            'media_item_id': 'm1',
            'position': 0,
            'updated_at': 100,
            'deleted': 0,
          },
        ];

        final result =
            PostgresSyncClient.buildBatchUpsertSql('shelf_items', records);

        expect(result.sql,
            contains('ON CONFLICT (shelf_id, media_item_id) DO UPDATE'));
        expect(result.sql, contains('position = EXCLUDED.position'));
        expect(result.sql, contains('updated_at = EXCLUDED.updated_at'));
        expect(result.sql, contains('deleted = EXCLUDED.deleted'));
        // Key columns must not appear in the SET clause.
        expect(result.sql, isNot(contains('shelf_id = EXCLUDED.shelf_id')));
        expect(result.sql,
            isNot(contains('media_item_id = EXCLUDED.media_item_id')));
      });

      test('media_item_tags conflicts on (media_item_id, tag_id)', () {
        final records = [
          {
            'media_item_id': 'm1',
            'tag_id': 't1',
            'updated_at': 100,
            'deleted': 0,
          },
        ];

        final result = PostgresSyncClient.buildBatchUpsertSql(
            'media_item_tags', records);

        expect(result.sql,
            contains('ON CONFLICT (media_item_id, tag_id) DO UPDATE'));
        expect(result.sql, contains('updated_at = EXCLUDED.updated_at'));
        expect(result.sql, contains('deleted = EXCLUDED.deleted'));
        expect(result.sql, isNot(contains('tag_id = EXCLUDED.tag_id')));
        expect(result.sql,
            isNot(contains('media_item_id = EXCLUDED.media_item_id')));
      });
    });

    group('tableForEntityType (cluster-7 HIGH-1 regression)', () {
      test('regular plurals resolve correctly', () {
        expect(PostgresSyncClient.tableForEntityType('media_item'),
            'media_items');
        expect(PostgresSyncClient.tableForEntityType('tag'), 'tags');
        expect(PostgresSyncClient.tableForEntityType('borrower'), 'borrowers');
        expect(PostgresSyncClient.tableForEntityType('loan'), 'loans');
        expect(
            PostgresSyncClient.tableForEntityType('location'), 'locations');
      });

      test('shelf maps to shelves, not shelfs', () {
        expect(PostgresSyncClient.tableForEntityType('shelf'), 'shelves');
      });

      test('series maps to series, not seriess', () {
        expect(PostgresSyncClient.tableForEntityType('series'), 'series');
      });

      test('unknown entity types throw ArgumentError', () {
        expect(
          () => PostgresSyncClient.tableForEntityType('mystery'),
          throwsA(isA<ArgumentError>()),
        );
      });
    });

    group('pullHorizonSql (#131 transaction-id pull cursor)', () {
      test('reads the snapshot xmin and checks migration 008', () {
        expect(PostgresSyncClient.pullHorizonSql,
            contains('pg_snapshot_xmin(pg_current_snapshot())'));
        expect(PostgresSyncClient.pullHorizonSql, contains("'change_txid'"));
      });
    });

    group('buildSelectByIdsSql (targeted pull for conflict resolution)', () {
      test('generates an IN clause with one named parameter per id', () {
        final result = PostgresSyncClient.buildSelectByIdsSql(
          'media_items',
          ['a', 'b', 'c'],
        );

        expect(result.sql,
            'SELECT * FROM media_items WHERE id IN (@id0, @id1, @id2)');
        expect(result.params, {'id0': 'a', 'id1': 'b', 'id2': 'c'});
      });

      test('handles a single id', () {
        final result = PostgresSyncClient.buildSelectByIdsSql(
          'media_items',
          ['only'],
        );

        expect(result.sql, 'SELECT * FROM media_items WHERE id IN (@id0)');
        expect(result.params, {'id0': 'only'});
      });

      test('rejects tables outside the allow-list', () {
        expect(
          () => PostgresSyncClient.buildSelectByIdsSql('pg_tables', ['x']),
          throwsA(isA<ArgumentError>()),
        );
      });
    });

    group('buildPullPageSql', () {
      const limit = PostgresSyncClient.pullPageSize;

      test('starts at the beginning of the whole table', () {
        final result = PostgresSyncClient.buildPullPageSql('tags');

        expect(result.sql, 'SELECT * FROM tags ORDER BY id LIMIT $limit');
        expect(result.params, isEmpty);
      });

      test('continues after the last row of the previous page', () {
        final result = PostgresSyncClient.buildPullPageSql(
          'tags',
          sinceTxid: 700,
          after: {'id': 't9', 'name': 'Horror'},
        );

        expect(
          result.sql,
          'SELECT * FROM tags WHERE change_txid >= @txid '
          'AND (id) > (@after_id) ORDER BY id LIMIT $limit',
        );
        expect(result.params, {'txid': 700, 'after_id': 't9'});
      });

      test('compares both key columns of a join table', () {
        final result = PostgresSyncClient.buildPullPageSql(
          'shelf_items',
          after: {'shelf_id': 's1', 'media_item_id': 'm1', 'position': 3},
        );

        expect(
          result.sql,
          'SELECT * FROM shelf_items '
          'WHERE (shelf_id, media_item_id) > '
          '(@after_shelf_id, @after_media_item_id) '
          'ORDER BY shelf_id, media_item_id LIMIT $limit',
        );
        expect(result.params,
            {'after_shelf_id': 's1', 'after_media_item_id': 'm1'});
      });

      test('rejects tables outside the allow-list', () {
        expect(
          () => PostgresSyncClient.buildPullPageSql('pg_tables'),
          throwsA(isA<ArgumentError>()),
        );
      });
    });

    test('buildBatchUpsertSql with single column record (only id)', () {
      final records = [
        {'id': '1'},
      ];

      final result = PostgresSyncClient.buildBatchUpsertSql(
        'media_items',
        records,
      );

      // The UPDATE SET clause excludes 'id', leaving it empty.
      // This produces invalid SQL: "ON CONFLICT (id) DO UPDATE SET "
      // but buildBatchUpsertSql does not validate — it simply builds the string.
      expect(result.sql, contains('INSERT INTO media_items (id)'));
      expect(result.sql, contains(r'($1)'));
      expect(result.params, ['1']);
      // The SET clause should be empty (only 'id' was present, and it is excluded)
      expect(result.sql, contains('DO UPDATE SET '));
      expect(result.sql, isNot(contains('id = EXCLUDED.id')));
    });
  });
}
