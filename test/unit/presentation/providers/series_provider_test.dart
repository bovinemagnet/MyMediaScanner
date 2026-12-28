// Tests that items join their series when their metadata is refreshed, which
// is how items saved before collections were recorded join one, and when
// they are saved from the batch queue, an import or a TMDB list (#205).
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/api/tmdb/tmdb_account_api.dart';
import 'package:mymediascanner/domain/entities/import_row.dart';
import 'package:mymediascanner/domain/entities/import_source.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/presentation/providers/batch_editor_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/import_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/series_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockMetadataRepository extends Mock implements IMetadataRepository {}

class _MockTmdbAccountApi extends Mock implements TmdbAccountApi {}

const _reloaded = MetadataResult(
  barcode: '123',
  barcodeType: 'ean13',
  mediaType: MediaType.film,
  title: 'The Matrix Reloaded',
  seriesExternalId: 'tmdb:2344',
  seriesName: 'The Matrix Collection',
  seriesPosition: 2,
  seriesTotalCount: 4,
);

void main() {
  setUpAll(() => registerFallbackValue(_reloaded));

  group('saving puts a film in its collection:', () {
    late ProviderContainer container;

    setUp(() {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        metadataRepositoryProvider
            .overrideWithValue(_MockMetadataRepository()),
      ]);
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
    });

    Future<void> expectInCollection() async {
      final entry = (await container
              .read(seriesRepositoryProvider)
              .watchAllWithCounts()
              .first)
          .single;
      expect(entry.series.name, 'The Matrix Collection');
      expect(entry.ownedCount, 1);
      expect(entry.totalCount, 4);
      final items = await container
          .read(mediaItemRepositoryProvider)
          .watchAll()
          .first;
      expect(items.single.seriesId, entry.series.id);
      expect(items.single.seriesPosition, 2);
    }

    Future<BatchEditorNotifier> queueFilm() async {
      await container.read(batchEditorProvider.future);
      final batch = container.read(batchEditorProvider.notifier);
      await batch.addScanResult(
          const ScanResult.single(metadata: _reloaded, isDuplicate: false));
      return batch;
    }

    test('one batch item', () async {
      final batch = await queueFilm();

      await batch.saveItem(
          container.read(batchEditorProvider).requireValue.items.single.id);

      await expectInCollection();
    });

    test('the whole batch', () async {
      final batch = await queueFilm();

      await batch.saveAllConfirmed();

      await expectInCollection();
    });

    test('an import', () async {
      final saved =
          await container.read(importUseCaseProvider).saveAccepted(const [
        ImportRow(
          sourceRowId: '1',
          source: ImportSource.trakt,
          mediaType: MediaType.film,
          status: ImportRowStatus.enriched,
          enriched: _reloaded,
        ),
      ]);

      expect(saved, 1);
      await expectInCollection();
    });
  });

  test('a film added from a TMDB list joins its collection afterwards',
      () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final metadata = _MockMetadataRepository();
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      metadataRepositoryProvider.overrideWithValue(metadata),
      tmdbAccountApiProvider.overrideWithValue(_MockTmdbAccountApi()),
    ]);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final lookup = Completer<MetadataResult>();
    when(() => metadata.addFilmCollection(any()))
        .thenAnswer((_) => lookup.future);
    await db.tmdbAccountSyncDao.upsertByTmdbId(
      const TmdbAccountSyncItemsTableCompanion(
        id: Value('bridge-1'),
        tmdbId: Value(604),
        tmdbMediaType: Value('movie'),
        titleSnapshot: Value('The Matrix Reloaded'),
        createdAt: Value(1),
        updatedAt: Value(1),
      ),
    );

    // Finishes while the lookup is still waiting.
    final id = await container
        .read(convertBridgeToLocalItemUseCaseProvider)
        .call('bridge-1');
    final items = container.read(mediaItemRepositoryProvider);
    expect((await items.getById(id))!.seriesId, isNull);

    lookup.complete(_reloaded);
    await pumpEventQueue();

    final series = (await container
            .read(seriesRepositoryProvider)
            .findByExternalId('tmdb:2344'))!;
    final item = (await items.getById(id))!;
    expect(item.seriesId, series.id);
    expect(item.seriesPosition, 2);
  });

  test('refreshing a saved film adds it to its collection', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final metadata = _MockMetadataRepository();
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      metadataRepositoryProvider.overrideWithValue(metadata),
    ]);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    when(() => metadata.lookupBarcode('123', typeHint: MediaType.film))
        .thenAnswer(
      (_) async => const ScanResult.single(
        metadata: MetadataResult(
          barcode: '123',
          barcodeType: 'ean13',
          title: 'The Matrix Reloaded',
          seriesExternalId: 'tmdb:2344',
          seriesName: 'The Matrix Collection',
          seriesPosition: 2,
          seriesTotalCount: 4,
        ),
        isDuplicate: true,
      ),
    );
    const item = MediaItem(
      id: 'i1',
      barcode: '123',
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: 'The Matrix Reloaded',
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );
    await container.read(mediaItemRepositoryProvider).save(item);

    await container.read(refreshMetadataUseCaseProvider).execute(item);

    final entry = (await container
            .read(seriesRepositoryProvider)
            .watchAllWithCounts()
            .first)
        .single;
    expect(entry.series.name, 'The Matrix Collection');
    expect(entry.ownedCount, 1);
    expect(entry.totalCount, 4);
    final saved =
        await container.read(mediaItemRepositoryProvider).getById('i1');
    expect(saved!.seriesId, entry.series.id);
    expect(saved.seriesPosition, 2);
  });
}
