// Tests for filtering the library by tag, on a real in-memory database.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  Future<void> addItem(String id, String title, String mediaType) =>
      db.mediaItemsDao.insertItem(MediaItemsTableCompanion.insert(
        id: id,
        barcode: 'bc-$id',
        barcodeType: 'ean13',
        mediaType: mediaType,
        title: title,
        dateAdded: 1,
        dateScanned: 1,
        updatedAt: 1,
      ));

  Future<void> addTag(String name, List<String> itemIds) async {
    await db.tagsDao.insertTag(
        TagsTableCompanion.insert(id: 'tag-$name', name: name, updatedAt: 1));
    for (final id in itemIds) {
      await db.tagsDao.assignToMediaItem('tag-$name', id);
    }
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await addItem('alien', 'Alien', 'film');
    await addItem('aliens', 'Aliens', 'film');
    await addItem('dune', 'Dune', 'book');
    await addTag('Horror', ['alien']);
    await addTag('Signed', ['alien', 'dune']);
    await addTag('Lent', ['aliens']);

    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      mediaItemRepositoryProvider.overrideWithValue(MediaItemRepositoryImpl(
        mediaItemsDao: db.mediaItemsDao,
        syncLogDao: db.syncLogDao,
      )),
    ]);
    addTearDown(container.dispose);
    container.listen(collectionProvider, (_, _) {});
  });

  /// Waits up to two seconds for the library to show exactly [ids].
  Future<void> expectShown(Set<String> ids) async {
    Set<String>? shown;
    for (var i = 0; i < 100; i++) {
      shown = container
          .read(collectionProvider)
          .value
          ?.map((item) => item.id)
          .toSet();
      if (setEquals(shown, ids)) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(shown, ids);
  }

  CollectionFilter filter() =>
      container.read(collectionFilterProvider.notifier);

  test('a tag shows only the items that have it', () async {
    await expectShown({'alien', 'aliens', 'dune'});

    filter().toggleTag('Signed');

    await expectShown({'alien', 'dune'});
  });

  test('several tags show items with any of them', () async {
    filter()
      ..toggleTag('Horror')
      ..toggleTag('Lent');

    await expectShown({'alien', 'aliens'});
  });

  test('a tag combines with the media type', () async {
    filter()
      ..toggleTag('Signed')
      ..setMediaType(MediaType.film);

    await expectShown({'alien'});
  });

  test('a tag combines with a search', () async {
    filter()
      ..toggleTag('Horror')
      ..setSearch('ali');

    await expectShown({'alien'});
  });

  test('items come and go as the tag is put on and taken off', () async {
    filter().toggleTag('Signed');
    await expectShown({'alien', 'dune'});

    await db.tagsDao.removeFromMediaItem('tag-Signed', 'alien');
    await expectShown({'dune'});

    await db.tagsDao.assignToMediaItem('tag-Signed', 'aliens');
    await expectShown({'aliens', 'dune'});
  });
}
