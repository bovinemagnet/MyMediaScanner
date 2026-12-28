// Tests for [SeriesDao.watchOwnedItemIds], which feeds the "Owned entries"
// list on the series detail screen.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> addItem(
    String id, {
    String seriesId = 's1',
    int? position,
    String status = 'owned',
    int deleted = 0,
    String extraMetadata = '{}',
  }) =>
      db.mediaItemsDao.insertItem(MediaItemsTableCompanion(
        id: Value(id),
        barcode: Value('barcode-$id'),
        barcodeType: const Value('ean13'),
        mediaType: const Value('film'),
        title: Value('Title $id'),
        seriesId: Value(seriesId),
        seriesPosition: Value(position),
        ownershipStatus: Value(status),
        extraMetadata: Value(extraMetadata),
        dateAdded: const Value(0),
        dateScanned: const Value(0),
        updatedAt: const Value(0),
        deleted: Value(deleted),
      ));

  test('lists only owned items of the series, by position then title',
      () async {
    await addItem('c', position: 2);
    await addItem('b', position: 1);
    await addItem('a', position: 1);
    await addItem('wanted', position: 3, status: 'wishlist');
    await addItem('gone', position: 4, deleted: 1);
    await addItem('other', seriesId: 's2');

    expect(await db.seriesDao.watchOwnedItemIds('s1').first, ['a', 'b', 'c']);
  });

  test('adds a wishlist item to the list once it is marked as owned',
      () async {
    await addItem('a', position: 1);
    await addItem('b', position: 2, status: 'wishlist');

    final emissions = expectLater(
      db.seriesDao.watchOwnedItemIds('s1'),
      emitsInOrder([
        ['a'],
        ['a', 'b'],
      ]),
    );
    await pumpEventQueue();
    await db.mediaItemsDao.updateItem(const MediaItemsTableCompanion(
      id: Value('b'),
      ownershipStatus: Value('owned'),
    ));
    await emissions;
  });

  group('owned count', () {
    Future<int> ownedCount() async =>
        (await db.seriesDao.watchSeriesWithCounts().first).single.ownedCount;

    setUp(() => db.seriesDao.upsert(const SeriesTableCompanion(
          id: Value('s1'),
          externalId: Value('tmdb:1'),
          name: Value('Trilogy'),
          mediaType: Value('film'),
          source: Value('tmdb'),
          updatedAt: Value(0),
        )));

    test('counts two copies of the same film once', () async {
      await addItem('dvd', position: 1, extraMetadata: '{"tmdb_id":603}');
      // Its collection request failed, so it has no position.
      await addItem('bluray', extraMetadata: '{"tmdb_id":603}');
      await addItem('sequel', position: 2, extraMetadata: '{"tmdb_id":604}');

      expect(await ownedCount(), 2);
    });

    test('counts two films with the same position separately', () async {
      // TMDB listed an earlier film between the two lookups.
      await addItem('a', position: 2, extraMetadata: '{"tmdb_id":604}');
      await addItem('b', position: 2, extraMetadata: '{"tmdb_id":605}');

      expect(await ownedCount(), 2);
    });

    test('counts every item that has no TMDB ID', () async {
      await addItem('cd');
      await addItem('vinyl', extraMetadata: 'not json');
      await addItem('wanted', status: 'wishlist');

      expect(await ownedCount(), 2);
    });
  });
}
