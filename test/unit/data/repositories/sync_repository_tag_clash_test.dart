// Tests for pulling a tag whose name this device already uses under an id
// of its own. Each device makes up the id, and SQLite allows a name only
// once, but the server can hold both rows.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/data/repositories/sync_repository_impl.dart';
import 'package:mymediascanner/data/repositories/tag_repository_impl.dart';
import 'package:mymediascanner/domain/entities/tag.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSyncClient extends Mock implements PostgresSyncClient {}

void main() {
  late AppDatabase db;
  late SyncRepositoryImpl repo;
  late TagRepositoryImpl tags;

  /// What the next pull brings.
  late List<Map<String, dynamic>> pulledTags;
  late List<Map<String, dynamic>> pulledAssignments;

  /// Every tag on the server, whether or not the next pull brings it.
  late List<Map<String, dynamic>> serverTags;

  /// Every uploaded record, in order, with its table.
  late List<(String, Map<String, dynamic>)> uploads;

  Map<String, dynamic> tag(String id, {String name = 'Gift', int deleted = 0}) {
    final row = {
      'id': id,
      'name': name,
      'colour': null,
      'updated_at': 500,
      'deleted': deleted,
    };
    serverTags.add(row);
    return row;
  }

  Map<String, dynamic> assignment(String item, String tagId,
          {int updatedAt = 500, int deleted = 0}) =>
      {
        'media_item_id': item,
        'tag_id': tagId,
        'updated_at': updatedAt,
        'deleted': deleted,
      };

  Future<void> saveLocal(String id, {String name = 'Gift'}) =>
      tags.save(Tag(id: id, name: name, updatedAt: 1000));

  Future<List<String>> liveTagIds() async =>
      (await tags.watchAll().first).map((t) => t.id).toList();

  Future<List<(String, String)>> pending() async => [
        for (final log in await db.syncLogDao.getPending())
          (log.entityType, log.entityId),
      ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final client = _MockSyncClient();
    repo = SyncRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
      syncClient: client,
    );
    tags = TagRepositoryImpl(tagsDao: db.tagsDao, syncLogDao: db.syncLogDao);
    pulledTags = [];
    pulledAssignments = [];
    serverTags = [];
    uploads = [];

    when(() => client.fetchPullHorizon()).thenAnswer((_) async => 900);
    when(() => client.pullRecords(any(), sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((_) async => []);
    when(() => client.pullRecords('tags', sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((_) async => pulledTags);
    when(() => client.pullRecords('media_item_tags',
            sinceTxid: any(named: 'sinceTxid')))
        .thenAnswer((_) async => pulledAssignments);
    when(() => client.pullRecordsByIds('tags', any())).thenAnswer((i) async {
      final ids = i.positionalArguments[1] as List<String>;
      return serverTags.where((t) => ids.contains(t['id'])).toList();
    });
    when(() => client.upsertRecords(any(), any(),
        sinceTxid: any(named: 'sinceTxid'))).thenAnswer((i) async {
      final table = i.positionalArguments[0] as String;
      final records = i.positionalArguments[1] as List<Map<String, dynamic>>;
      uploads.addAll(records.map((record) => (table, record)));
      return [];
    });
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  for (final (localId, serverId) in [('a', 'b'), ('b', 'a')]) {
    test('local $localId and server $serverId become one tag on both items',
        () async {
      await saveLocal(localId);
      await tags.assignToMediaItem(localId, 'mine');
      pulledTags = [tag(serverId)];
      pulledAssignments = [assignment('theirs', serverId)];

      await repo.pullChanges();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('sync_pull_cursor_txid'), 900);
      expect(await liveTagIds(), ['a']);
      expect(await tags.getTagNamesByMediaItemId(), {
        'mine': ['Gift'],
        'theirs': ['Gift'],
      });
    });
  }

  for (final order in [
    ['a', 'b'],
    ['b', 'a'],
  ]) {
    test('two server tags arriving as $order become one on a new device',
        () async {
      pulledTags = order.map(tag).toList();
      pulledAssignments = [assignment('one', 'a'), assignment('two', 'b')];

      await repo.pullChanges();

      expect(await liveTagIds(), ['a']);
      expect(await tags.getTagNamesByMediaItemId(), {
        'one': ['Gift'],
        'two': ['Gift'],
      });
    });
  }

  test('an assignment to the other id is understood in a later pull',
      () async {
    await saveLocal('a');
    pulledTags = [tag('b')];
    await repo.pullChanges();
    pulledTags = [];
    pulledAssignments = [assignment('later', 'b')];

    await repo.pullChanges();

    expect(await tags.getTagNamesByMediaItemId(), {
      'later': ['Gift'],
    });
  });

  test('an item with both tags ends up with one, the newer change winning',
      () async {
    await saveLocal('b');
    await db.tagsDao.assignToMediaItem('b', 'kept', updatedAt: 900);
    await db.tagsDao.assignToMediaItem('b', 'removed', updatedAt: 100);
    pulledTags = [tag('a')];
    pulledAssignments = [
      assignment('kept', 'a', deleted: 1),
      assignment('removed', 'a', deleted: 1),
    ];

    await repo.pullChanges();

    expect(await tags.getTagNamesByMediaItemId(), {
      'kept': ['Gift'],
    });
  });

  test('the replaced tag is not uploaded and its assignments move', () async {
    await saveLocal('b');
    await saveLocal('z', name: 'Signed');
    await tags.assignToMediaItem('b', 'mine');
    await tags.assignToMediaItem('z', 'mine');
    final madeAt = (await db.tagsDao.assignmentUpdatedAt('mine', 'b'))!;
    pulledTags = [tag('a')];

    await repo.pullChanges();
    await repo.pushChanges();

    expect(uploads.where((u) => u.$1 == 'tags').map((u) => u.$2['id']), ['z']);
    final sent = uploads.where((u) => u.$1 == 'media_item_tags').toList();
    expect(sent.map((u) => u.$2['tag_id']), unorderedEquals(['a', 'z']));
    expect(sent.firstWhere((u) => u.$2['tag_id'] == 'a').$2, {
      'media_item_id': 'mine',
      'tag_id': 'a',
      'updated_at': madeAt,
      'deleted': 0,
    });
    expect(await pending(), isEmpty);
  });

  test('a local tag that is kept is still uploaded', () async {
    await saveLocal('a');
    await tags.assignToMediaItem('a', 'mine');
    pulledTags = [tag('b')];

    await repo.pullChanges();

    expect(await pending(), [('tag', 'a'), ('media_item_tag', 'mine|a')]);
  });

  test('an uploaded assignment is sent again under the kept tag', () async {
    await saveLocal('b');
    await tags.assignToMediaItem('b', 'mine');
    for (final log in await db.syncLogDao.getPending()) {
      await db.syncLogDao.markSynced(log.id);
    }
    pulledTags = [tag('a')];

    await repo.pullChanges();

    final log = (await db.syncLogDao.getPending()).single;
    expect(log.entityId, 'mine|a');
    expect((jsonDecode(log.payloadJson) as Map)['tag_id'], 'a');
  });

  test('a deleted server tag neither replaces a live one nor joins it',
      () async {
    await saveLocal('b');
    await tags.assignToMediaItem('b', 'mine');
    pulledTags = [tag('a', deleted: 1)];
    pulledAssignments = [assignment('theirs', 'a')];

    await repo.pullChanges();

    expect(await liveTagIds(), ['b']);
    expect(await tags.getTagNamesByMediaItemId(), {
      'mine': ['Gift'],
    });
  });

  test('a live server tag replaces a deleted local one', () async {
    await saveLocal('a');
    await tags.assignToMediaItem('a', 'mine');
    await tags.softDelete('a');
    pulledTags = [tag('b')];
    pulledAssignments = [assignment('theirs', 'b')];

    await repo.pullChanges();

    expect(await liveTagIds(), ['b']);
    expect(await tags.getTagNamesByMediaItemId(), {
      'theirs': ['Gift'],
    });
  });
}
