// Tests that the insights provider follows changes to the collection.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/repositories/i_insights_repository.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';

/// Counts [items] as the collection; each load can be held open.
class _FakeInsightsRepository implements IInsightsRepository {
  final changes = StreamController<void>.broadcast();
  int items = 0;
  final pending = <Completer<void>>[];
  bool hold = false;
  Object? failWith;

  @override
  Stream<void> watchChanges() => changes.stream;

  @override
  Future<InsightsData> load({required DateTime now, int overdueDays = 30}) async {
    final total = items;
    if (hold) {
      final gate = Completer<void>();
      pending.add(gate);
      await gate.future;
    }
    if (failWith != null) throw failWith!;
    return _data(total);
  }

  void emit(int total) {
    items = total;
    changes.add(null);
  }
}

InsightsData _data(int total) => InsightsData(
      totalItems: total,
      byMediaType: const {},
      byYear: const {},
      byGenre: const {},
      averageRating: null,
      ratedCount: 0,
      monthlyGrowth: const {},
      activeLoansCount: 0,
      overdueCount: 0,
      totalLoansAllTime: 0,
      topBorrowers: const {},
      mostBorrowedItems: const {},
      totalRipAlbums: 0,
      matchedRipAlbums: 0,
      unmatchedRipAlbums: 0,
      totalRipSizeBytes: 0,
      musicItemsWithRips: 0,
      totalMusicItems: 0,
    );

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
  late _FakeInsightsRepository fake;
  late ProviderContainer container;

  setUp(() {
    fake = _FakeInsightsRepository();
    addTearDown(fake.changes.close);
    container = ProviderContainer(overrides: [
      insightsRepositoryProvider.overrideWithValue(fake),
    ]);
    addTearDown(container.dispose);
    container.listen(insightsProvider, (_, _) {});
  });

  int? shown() => container.read(insightsProvider).value?.totalItems;

  /// Lets timers fire and the provider rebuild.
  Future<void> settle(Duration wait) async {
    await Future<void>.delayed(wait);
    await container.pump();
  }

  test('reloads after the collection changes', () async {
    expect((await container.read(insightsProvider.future)).totalItems, 0);

    fake.emit(1);
    await settle(const Duration(milliseconds: 700));

    expect(shown(), 1);
  });

  test('waits for a burst of changes to finish before reloading', () async {
    await container.read(insightsProvider.future);

    fake.emit(1);
    await settle(const Duration(milliseconds: 100));
    fake.emit(2);
    await settle(const Duration(milliseconds: 100));
    fake.emit(3);
    await settle(const Duration(milliseconds: 100));

    // Still inside the debounce window: the first result stands.
    expect(shown(), 0);

    await settle(const Duration(milliseconds: 700));
    expect(shown(), 3);
  });

  test('a slow reload cannot overwrite a later one', () async {
    await container.read(insightsProvider.future);

    fake.hold = true;
    fake.emit(1);
    await settle(const Duration(milliseconds: 700));
    fake.emit(2);
    await settle(const Duration(milliseconds: 700));
    expect(fake.pending, hasLength(2));

    fake.pending[1].complete();
    await settle(Duration.zero);
    expect(shown(), 2);

    fake.pending[0].complete();
    await settle(Duration.zero);
    expect(shown(), 2);
  });

  test('a failed reload surfaces as an error', () async {
    await container.read(insightsProvider.future);

    fake.failWith = StateError('disk gone');
    fake.emit(1);
    await settle(const Duration(milliseconds: 700));

    expect(container.read(insightsProvider).hasError, isTrue);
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
