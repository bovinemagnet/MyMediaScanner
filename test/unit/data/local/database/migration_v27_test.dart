import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

/// Regression tests for the v27 migration, which adds the indexes the
/// rips screen and the collection need on a large library: without them
/// every per-album track lookup scans the whole `rip_tracks` table.
///
/// Author: Paul Snow
/// Since: 0.0.0
const _v27Indexes = [
  'idx_media_items_status',
  'idx_rip_albums_media_item',
  'idx_rip_tracks_album',
];

void main() {
  test('schema version is 27', () {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    expect(db.schemaVersion, 27);
  });

  test('fresh schema has the v27 indexes', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    expect(await _indexNames(db), containsAll(_v27Indexes));
  });

  test('v26 → v27 upgrade adds the indexes to existing tables', () async {
    final dbFile = await _tempDbFile();

    // Build a real current schema, then wind it back to v26 by dropping
    // the new indexes, so the upgrade branch (not onCreate) must add them.
    final fresh = AppDatabase.forTesting(NativeDatabase(dbFile));
    await fresh.customSelect('SELECT 1').get();
    await fresh.close();
    final raw = sqlite3.open(dbFile.path);
    for (final name in _v27Indexes) {
      raw.execute('DROP INDEX $name');
    }
    raw.execute('PRAGMA user_version = 26');
    raw.close();

    final db = AppDatabase.forTesting(NativeDatabase(dbFile));
    addTearDown(db.close);

    expect(await _indexNames(db), containsAll(_v27Indexes));
  });

  test('v26 → v27 upgrade tolerates a schema without the tables', () async {
    final dbFile = await _tempDbFile();
    final raw = sqlite3.open(dbFile.path);
    raw.execute('CREATE TABLE placeholder (id TEXT PRIMARY KEY)');
    raw.execute('PRAGMA user_version = 26');
    raw.close();

    final db = AppDatabase.forTesting(NativeDatabase(dbFile));
    addTearDown(db.close);

    await expectLater(db.customSelect('SELECT 1').get(), completes);
  });

  test('the per-album track query uses the index', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final plan = await db
        .customSelect('EXPLAIN QUERY PLAN SELECT * FROM rip_tracks '
            "WHERE rip_album_id = 'a' ORDER BY disc_number, track_number")
        .get();

    expect(plan.map((r) => r.data['detail'] as String).join('\n'),
        contains('idx_rip_tracks_album'));
  });
}

Future<Set<String>> _indexNames(AppDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
      .get();
  return rows.map((r) => r.data['name'] as String).toSet();
}

Future<File> _tempDbFile() async {
  final tempDir = await Directory.systemTemp.createTemp('mms_mig_v27_');
  addTearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });
  return File('${tempDir.path}/app.sqlite');
}
