import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSyncClient extends Mock implements PostgresSyncClient {}

/// The push sends queued changes in batches rather than one server call
/// each (#143). The same behaviour against a real server is covered by
/// postgres_push_batch_live_test.
void main() {
  late AppDatabase db;
  late _MockSyncClient client;
  late SyncRepositoryImpl repo;

  /// Every call to the server, in order.
  late List<({String table, List<Map<String, dynamic>> records})> calls;

  /// Makes the server call fail, or not, for these records.
  late Exception? Function(List<Map<String, dynamic>> records) failure;

  /// Whether the server refuses a record as older than its own.
  late bool Function(Map<String, dynamic> record) refuses;

  var clock = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({'sync_pull_cursor_txid': 700});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    client = _MockSyncClient();
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    calls = [];
    failure = (_) => null;
    refuses = (_) => false;
    clock = DateTime.now().millisecondsSinceEpoch;

    when(() => client.fetchPullHorizon()).thenAnswer((_) async => 900);
    when(() => client.pullRecords(any(), sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((_) async => []);
    when(() => client.upsertRecords(any(), any(),
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((i) async {
      final records = i.positionalArguments[1] as List<Map<String, dynamic>>;
      calls.add((
        table: i.positionalArguments[0] as String,
        records: List.of(records),
      ));
      final error = failure(records);
      if (error != null) throw error;
      return records.where(refuses).toList();
    });
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  /// Queues an upload; each is a little later than the one before.
  Future<void> queue(String type, String id, Map<String, dynamic> payload) =>
      db.syncLogDao.insertLog(SyncLogTableCompanion.insert(
        id: 'log-${clock++}',
        entityType: type,
        entityId: id,
        operation: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: clock,
      ));

  Future<void> queueTag(String id, {String name = 'Tag'}) =>
      queue('tag', id, {'id': id, 'name': name, 'updated_at': 1000});

  Iterable<Object?> idsOf(List<Map<String, dynamic>> records) =>
      records.map((r) => r['id']);

  test('queued changes are sent 50 at a time', () async {
    for (var i = 0; i < 120; i++) {
      await queueTag('t$i');
    }

    await repo.pushChanges();

    expect(calls.map((c) => c.records.length), [50, 50, 20]);
    expect(calls.expand((c) => idsOf(c.records)),
        [for (var i = 0; i < 120; i++) 't$i']);
    expect(await db.syncLogDao.getPending(), isEmpty);
  });

  test('progress counts every queued change', () async {
    for (var i = 0; i < 60; i++) {
      await queueTag('t$i');
    }
    await queueTag('t0', name: 'Again');
    final progress = <SyncProgress>[];
    final sub = repo.watchSyncProgress().listen(progress.add);

    await repo.pushChanges();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(
        progress
            .where((p) => p.phase == SyncPhase.push)
            .map((p) => (p.current, p.total)),
        [(51, 61), (61, 61)]);
  });

  test('only the latest version of a row is sent', () async {
    await queueTag('t1', name: 'First');
    await queueTag('t2');
    await queueTag('t1', name: 'Second');

    await repo.pushChanges();

    expect(calls.single.records.map((r) => r['name']), ['Second', 'Tag']);
    expect(await db.syncLogDao.getPending(), isEmpty);
  });

  test('a row goes after the rows it refers to, whatever the queue order',
      () async {
    await queue('media_item_tag', 'm1|t1', {'media_item_id': 'm1'});
    await queue('shelf_item', 's1|m1', {'shelf_id': 's1'});
    await queue('loan', 'l1', {'id': 'l1'});
    await queue('media_item', 'm1', {'id': 'm1'});
    await queue('tag', 't1', {'id': 't1'});
    await queue('shelf', 's1', {'id': 's1'});
    await queue('borrower', 'b1', {'id': 'b1'});
    await queue('series', 'e1', {'id': 'e1'});
    await queue('location', 'p1', {'id': 'p1'});

    await repo.pushChanges();

    final order = calls.map((c) => c.table).toList();
    expect(order, hasLength(9));
    void expectBefore(String parent, String child) => expect(
        order.indexOf(parent), lessThan(order.indexOf(child)),
        reason: '$child refers to $parent');
    expectBefore('media_items', 'loans');
    expectBefore('borrowers', 'loans');
    expectBefore('media_items', 'media_item_tags');
    expectBefore('tags', 'media_item_tags');
    expectBefore('media_items', 'shelf_items');
    expectBefore('shelves', 'shelf_items');
  });

  test('a location goes no later than those inside it', () async {
    Future<void> queueLocation(String id, String? parent) => queue(
        'location', id, {'id': id, 'parent_id': parent, 'name': id});
    // Moved into a location that was created long after it.
    await queueLocation('box', null);
    for (var i = 0; i < 60; i++) {
      await queueLocation('p$i', null);
    }
    await queueLocation('attic', null);
    await queueLocation('box', 'attic');

    await repo.pushChanges();

    int callWith(String id) =>
        calls.indexWhere((c) => idsOf(c.records).contains(id));
    expect(callWith('attic'), lessThanOrEqualTo(callWith('box')));
    expect(calls.expand((c) => c.records), hasLength(62));
  });

  test('rows with different columns are not sent together', () async {
    // The columns are taken from the first row, so a column that only some
    // rows have would be lost, or cleared on the server.
    await queueTag('t1');
    await queue('tag', 't2',
        {'id': 't2', 'name': 'Tag', 'colour': 'red', 'updated_at': 1000});
    await queueTag('t3');
    // Same columns in another order.
    await queue('tag', 't4', {'updated_at': 1000, 'name': 'Tag', 'id': 't4'});

    await repo.pushChanges();

    expect(calls.map((c) => idsOf(c.records)), [
      ['t1', 't3', 't4'],
      ['t2'],
    ]);
  });

  test('one bad row does not hold back the rest of its batch', () async {
    for (var i = 0; i < 5; i++) {
      await queueTag('t$i');
    }
    failure = (records) =>
        idsOf(records).contains('t2') ? const FormatException('bad') : null;

    await expectLater(repo.pushChanges(), throwsFormatException);

    final pending = (await db.syncLogDao.getPending()).single;
    expect(pending.entityId, 't2');
    expect(pending.errorMessage, contains('bad'));
    final sent = (await repo.getSyncHistory()).where((e) => e.synced);
    expect(sent, hasLength(4));
    expect(sent.map((e) => e.errorMessage), everyElement(isNull));
  });

  test('an entry of an unknown type is marked failed', () async {
    await queue('gadget', 'g1', {'id': 'g1'});
    await queueTag('t1');

    await expectLater(repo.pushChanges(), throwsFormatException);

    final pending = (await db.syncLogDao.getPending()).single;
    expect(pending.entityId, 'g1');
    expect(pending.errorMessage, contains('gadget'));
  });

  test('a lost connection is not tried again row by row', () async {
    for (var i = 0; i < 60; i++) {
      await queueTag('t$i');
    }
    failure = (_) => const SocketException('gone');

    await expectLater(
        repo.pushChanges(), throwsA(isA<SocketException>()));

    expect(calls, hasLength(2));
    final pending = await db.syncLogDao.getPending();
    expect(pending, hasLength(60));
    expect(pending.map((p) => p.errorMessage),
        everyElement(contains('gone')));
  });

  test('a refused row in a batch stays queued and the rest are done',
      () async {
    for (var i = 0; i < 5; i++) {
      await queueTag('t$i');
    }
    refuses = (record) => record['id'] == 't2';

    await repo.pushChanges();

    expect((await db.syncLogDao.getPending()).map((p) => p.entityId), ['t2']);
    verify(() => client.fetchPullHorizon()).called(1);
  });
}
