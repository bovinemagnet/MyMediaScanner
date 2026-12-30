import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSyncClient extends Mock implements PostgresSyncClient {}

typedef _Row = Map<String, dynamic>;

/// #143: a download used to fetch each table whole and save it one row at
/// a time, and every save reloaded whatever screen was showing the
/// library. Tables are now fetched in pages, each saved as one change.
void main() {
  const pageSize = PostgresSyncClient.pullPageSize;

  late AppDatabase db;
  late _MockSyncClient client;
  late SyncRepositoryImpl repo;

  /// What the server holds, by table and in key order.
  late Map<String, List<_Row>> server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    client = _MockSyncClient();
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    server = {};
    when(() => client.fetchPullHorizon()).thenAnswer((_) async => 900);
    when(() => client.pullRecords(
          any(),
          sinceTxid: any(named: 'sinceTxid'),
          after: any(named: 'after'),
        )).thenAnswer((call) async {
      final rows = server[call.positionalArguments.single] ?? const <_Row>[];
      final after = call.namedArguments[#after] as _Row?;
      final start = after == null ? 0 : rows.indexOf(after) + 1;
      return rows.skip(start).take(pageSize).toList();
    });
    when(() => client.countRecords(any(), sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer(
            (call) async => server[call.positionalArguments.single]!.length);
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  String id(String prefix, int i) => '$prefix${i.toString().padLeft(5, '0')}';

  List<_Row> items(int count) => [
        for (var i = 0; i < count; i++)
          {'id': id('m', i), 'title': 'Film $i', 'updated_at': 5, 'deleted': 0},
      ];

  test('every page of the media items is saved', () async {
    server['media_items'] = items(pageSize * 2 + 1);

    await repo.pullChanges();

    final saved = await db.select(db.mediaItemsTable).get();
    expect(saved, hasLength(pageSize * 2 + 1));
  });

  test('a table that ends on a full page is saved whole', () async {
    server['media_items'] = items(pageSize);

    await repo.pullChanges();

    expect(await db.select(db.mediaItemsTable).get(), hasLength(pageSize));
  });

  test('every page of a simple table and of a join table is saved', () async {
    const count = pageSize + 1;
    server['tags'] = [
      for (var i = 0; i < count; i++)
        {'id': id('t', i), 'name': 'Tag $i', 'updated_at': 5, 'deleted': 0},
    ];
    server['media_item_tags'] = [
      for (var i = 0; i < count; i++)
        {
          'media_item_id': 'm1',
          'tag_id': id('t', i),
          'updated_at': 5,
          'deleted': 0,
        },
    ];

    await repo.pullChanges();

    expect(await db.select(db.tagsTable).get(), hasLength(count));
    expect(await db.select(db.mediaItemTagsTable).get(), hasLength(count));
  });

  test('an open library reloads once a page, not once an item', () async {
    server['media_items'] = items(pageSize + 1);
    var reloads = 0;
    final library = db.mediaItemsDao.watchAll().listen((_) => reloads++);
    await pumpEventQueue();
    reloads = 0;

    await repo.pullChanges();
    await pumpEventQueue();
    await library.cancel();

    expect(reloads, inInclusiveRange(1, 2));
  });

  test('changes to an existing library are saved a page at a time too',
      () async {
    server['media_items'] = items(pageSize + 1);
    await repo.pullChanges();
    // Far enough apart not to count as a conflict.
    server['media_items'] = [
      for (final row in server['media_items']!)
        {...row, 'title': 'Renamed', 'updated_at': 10000000},
    ];
    var reloads = 0;
    final library = db.mediaItemsDao.watchAll().listen((_) => reloads++);
    await pumpEventQueue();
    reloads = 0;

    await repo.pullChanges();
    await pumpEventQueue();
    await library.cancel();

    expect(reloads, inInclusiveRange(1, 2));
    final saved = await db.select(db.mediaItemsTable).get();
    expect(saved.map((r) => r.title).toSet(), {'Renamed'});
  });

  test('an interrupted download keeps its complete pages and is repeated '
      'from the same cursor', () async {
    SharedPreferences.setMockInitialValues({'sync_pull_cursor_txid': 700});
    server['media_items'] = items(pageSize + 1);
    when(() => client.pullRecords(
          'media_items',
          sinceTxid: 700,
          after: any(named: 'after', that: isNotNull),
        )).thenThrow(Exception('network'));

    await expectLater(repo.pullChanges(), throwsException);

    expect(await db.select(db.mediaItemsTable).get(), hasLength(pageSize));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('sync_pull_cursor_txid'), 700);
  });

  test('progress counts up to the size of the whole download', () async {
    const count = pageSize + 1;
    server['media_items'] = items(count);
    final seen = <SyncProgress>[];
    final progress = repo.watchSyncProgress().listen(seen.add);

    await repo.pullChanges();
    await pumpEventQueue();
    await progress.cancel();

    final pulled = seen.where((p) => p.currentEntityType == 'media_item');
    expect(pulled.map((p) => p.current), [for (var i = 1; i <= count; i++) i]);
    expect(pulled.map((p) => p.total).toSet(), {count});
  });

  test('a small download does not ask for a count', () async {
    server['media_items'] = items(3);

    await repo.pullChanges();

    verifyNever(() =>
        client.countRecords(any(), sinceTxid: any(named: 'sinceTxid')));
  });
}
