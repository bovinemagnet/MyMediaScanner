// Tests that the insights provider follows changes to the collection.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/loan_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

MediaItem _item(String id) => MediaItem(
      id: id,
      barcode: '123$id',
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: 'Item $id',
      dateAdded: 1,
      dateScanned: 1,
      updatedAt: 1,
    );

void main() {
  late StreamController<List<MediaItem>> changes;
  late List<MediaItem> current;
  late ProviderContainer container;

  // Like a Drift query stream: each listener gets the current rows first.
  Stream<List<MediaItem>> watchItems() async* {
    yield current;
    yield* changes.stream;
  }

  void emit(List<MediaItem> rows) {
    current = rows;
    changes.add(rows);
  }

  setUp(() {
    current = const [];
    changes = StreamController<List<MediaItem>>.broadcast();
    addTearDown(changes.close);
    final repo = MockMediaItemRepository();
    when(() => repo.watchAll()).thenAnswer((_) => watchItems());
    container = ProviderContainer(overrides: [
      mediaItemRepositoryProvider.overrideWithValue(repo),
      activeLoansProvider.overrideWith((ref) => Stream.value(const [])),
      allLoansProvider.overrideWith((ref) => Stream.value(const [])),
      allBorrowersProvider.overrideWith((ref) => Stream.value(const [])),
      allRipAlbumsProvider.overrideWith((ref) => Stream.value(const [])),
      rippedItemIdsProvider.overrideWith((ref) => Stream.value(const {})),
    ]);
    addTearDown(container.dispose);
    container.listen(insightsProvider, (_, _) {});
  });

  Future<int> totalItems() async =>
      (await container.read(insightsProvider.future)).totalItems;

  /// Lets the stream deliver and the provider rebuild.
  Future<void> settle(Duration wait) async {
    await Future<void>.delayed(wait);
    await container.pump();
  }

  test('recomputes after the collection changes', () async {
    emit([_item('1')]);
    await settle(const Duration(milliseconds: 700));
    expect(await totalItems(), 1);

    emit([_item('1'), _item('2')]);
    await settle(const Duration(milliseconds: 700));

    expect(await totalItems(), 2);
  });

  test('waits for a burst of changes to finish before recomputing', () async {
    emit([_item('1')]);
    await settle(const Duration(milliseconds: 700));
    expect(await totalItems(), 1);

    emit([_item('1'), _item('2')]);
    await settle(const Duration(milliseconds: 100));
    emit([_item('1'), _item('2'), _item('3')]);
    await settle(const Duration(milliseconds: 100));

    // Still inside the debounce window: the first result stands.
    expect(container.read(insightsProvider).value?.totalItems, 1);

    await settle(const Duration(milliseconds: 700));
    expect(await totalItems(), 3);
  });

  group('against a real database', () {
    late AppDatabase db;
    late MediaItemRepositoryImpl repo;
    late ProviderContainer real;
    late List<int> totals;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      repo = MediaItemRepositoryImpl(
        mediaItemsDao: db.mediaItemsDao,
        syncLogDao: db.syncLogDao,
      );
      real = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        mediaItemRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(real.dispose);
      totals = [];
      real.listen(insightsProvider, (_, next) {
        if (next case AsyncData(:final value)) totals.add(value.totalItems);
      });
    });

    test('settles when idle and recomputes once per change', () async {
      await Future<void>.delayed(const Duration(seconds: 2));
      final idle = totals.length;
      expect(totals.last, 0);

      // No further updates while nothing changes.
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(totals.length, idle);

      await repo.save(_item('1'));
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(totals.sublist(idle), [1]);
    });
  });
}
