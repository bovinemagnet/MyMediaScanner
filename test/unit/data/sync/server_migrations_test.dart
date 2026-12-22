import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';

/// Regression (#157): a push takes its column list from the payload, and
/// payloads carry the local columns. A local column with no matching
/// server column makes every push of that table fail, so each synced
/// table's columns must all be created by the server migrations.
void main() {
  test('every column of a synced table is created by a server migration', () {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final syncedTables = <TableInfo>[
      db.mediaItemsTable,
      db.shelvesTable,
      db.shelfItemsTable,
      db.tagsTable,
      db.mediaItemTagsTable,
      db.borrowersTable,
      db.loansTable,
      db.locationsTable,
      db.seriesTable,
    ];
    final serverColumns = _serverColumns();

    final missing = [
      for (final table in syncedTables)
        for (final column in table.$columns)
          if (!(serverColumns[table.actualTableName] ?? const {})
              .contains(column.name))
            '${table.actualTableName}.${column.name}',
    ];

    expect(missing, isEmpty);
  });
}

/// Column names per table, read from the `CREATE TABLE` and
/// `ADD COLUMN` statements in the server migrations.
Map<String, Set<String>> _serverColumns() {
  final files = Directory('lib/data/remote/sync/migrations')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.sql'));
  final columns = <String, Set<String>>{};

  for (final file in files) {
    final sql = file.readAsStringSync().replaceAll(RegExp('--.*'), '');

    for (final create in RegExp(
      r'CREATE TABLE (?:IF NOT EXISTS )?(\w+) \((.*?)\n\);',
      dotAll: true,
    ).allMatches(sql)) {
      // One column per line; a table constraint starts with a keyword.
      final names = RegExp(r'^\s+(\w+)', multiLine: true)
          .allMatches(create[2]!)
          .map((m) => m[1]!)
          .where((name) => name != 'PRIMARY');
      columns.putIfAbsent(create[1]!, () => {}).addAll(names);
    }

    for (final alter
        in RegExp(r'ALTER TABLE (\w+)([^;]*);').allMatches(sql)) {
      final names = RegExp(r'ADD COLUMN (?:IF NOT EXISTS )?(\w+)')
          .allMatches(alter[2]!)
          .map((m) => m[1]!);
      columns.putIfAbsent(alter[1]!, () => {}).addAll(names);
    }
  }
  return columns;
}
