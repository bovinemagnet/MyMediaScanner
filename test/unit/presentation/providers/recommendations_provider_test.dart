// Tests that the dashboard's recommendations use the tags assigned to
// items, and follow changes to them (#143).
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';

/// Old enough to get no recency score, and without genres or a series,
/// so only tags can make an unrated item score.
MediaItem _item(String id, {double? rating}) => MediaItem(
      id: id,
      barcode: '123$id',
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: id,
      userRating: rating,
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    await db.tagsDao.insertTag(const TagsTableCompanion(
      id: Value('t1'),
      name: Value('noir'),
      updatedAt: Value(1),
    ));
    final media = container.read(mediaItemRepositoryProvider);
    await media.save(_item('loved', rating: 5));
    await media.save(_item('unseen'));
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Map<String, List<String>> reasons() => {
        for (final r
            in container.read(topRecommendationsProvider).value ?? const [])
          r.item.id: [for (final reason in r.reasons) reason.label],
      };

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('suggests an item that shares a tag with a loved one', () async {
    final tags = container.read(tagRepositoryProvider);
    await tags.assignToMediaItem('t1', 'loved');
    await tags.assignToMediaItem('t1', 'unseen');

    container.listen(topRecommendationsProvider, (_, _) {});
    await settle();

    expect(reasons()['unseen'], ['Tagged noir']);
  });

  test('follows tags being assigned and removed while shown', () async {
    final tags = container.read(tagRepositoryProvider);
    await tags.assignToMediaItem('t1', 'loved');
    final states = <bool>[];
    container.listen(
      topRecommendationsProvider,
      (_, next) => states.add(next.isLoading),
    );
    await settle();
    expect(reasons().keys, ['loved']);
    states.clear();

    await tags.assignToMediaItem('t1', 'unseen');
    await settle();
    expect(reasons()['unseen'], ['Tagged noir']);

    await tags.removeFromMediaItem('t1', 'unseen');
    await settle();
    expect(reasons().keys, ['loved']);

    // The section hides itself while loading, so a tag change must not
    // send it back there.
    expect(states, everyElement(isFalse));
  });
}
