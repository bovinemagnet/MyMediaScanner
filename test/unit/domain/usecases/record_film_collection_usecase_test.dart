// Tests for looking up a film's collection after it has been saved, for
// items added without a metadata lookup (#205).
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/media_item_repository_impl.dart';
import 'package:mymediascanner/data/repositories/series_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/usecases/record_film_collection_usecase.dart';
import 'package:mymediascanner/domain/usecases/resolve_series_usecase.dart';

class _MockMetadataRepository extends Mock implements IMetadataRepository {}

void main() {
  late AppDatabase db;
  late _MockMetadataRepository metadata;
  late MediaItemRepositoryImpl items;
  late SeriesRepositoryImpl series;
  late RecordFilmCollectionUseCase record;

  /// Runs while the lookup is under way.
  late Future<void> Function() duringLookup;

  setUpAll(() => registerFallbackValue(
      const MetadataResult(barcode: '', barcodeType: '')));

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    metadata = _MockMetadataRepository();
    items = MediaItemRepositoryImpl(
      mediaItemsDao: db.mediaItemsDao,
      syncLogDao: db.syncLogDao,
    );
    series = SeriesRepositoryImpl(dao: db.seriesDao, syncLogDao: db.syncLogDao);
    record = RecordFilmCollectionUseCase(
      metadataRepository: metadata,
      mediaItemRepository: items,
      resolveSeries: ResolveSeriesUseCase(
        seriesRepository: series,
        mediaItemRepository: items,
      ),
    );
    duringLookup = () async {};
    when(() => metadata.addFilmCollection(any())).thenAnswer((i) async {
      await duringLookup();
      return (i.positionalArguments.single as MetadataResult).copyWith(
        seriesExternalId: 'tmdb:2344',
        seriesName: 'The Matrix Collection',
        seriesPosition: 2,
        seriesTotalCount: 4,
      );
    });
  });

  tearDown(() => db.close());

  Future<MediaItem> save({
    MediaType mediaType = MediaType.film,
    Map<String, dynamic> extraMetadata = const {'tmdb_id': 604},
  }) async {
    final item = MediaItem(
      id: 'i1',
      barcode: '',
      barcodeType: '',
      mediaType: mediaType,
      title: 'The Matrix Reloaded',
      extraMetadata: extraMetadata,
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );
    await items.save(item);
    return item;
  }

  test('a saved film joins its collection', () async {
    await save();

    await record('i1');

    final recorded = (await series.findByExternalId('tmdb:2344'))!;
    expect(recorded.name, 'The Matrix Collection');
    expect(recorded.totalCount, 4);
    final item = (await items.getById('i1'))!;
    expect(item.seriesId, recorded.id);
    expect(item.seriesPosition, 2);
    final asked = verify(() => metadata.addFilmCollection(captureAny()))
        .captured
        .single as MetadataResult;
    expect(asked.extraMetadata, {'tmdb_id': 604, 'media_type': 'movie'});
    // Only needed for the lookup.
    expect(item.extraMetadata, {'tmdb_id': 604});
  });

  test('TV is never looked up as a film', () async {
    await save(mediaType: MediaType.tv);

    await record('i1');

    verifyNever(() => metadata.addFilmCollection(any()));
  });

  test('a film without a TMDB ID is left alone', () async {
    await save(extraMetadata: const {});

    await record('i1');

    verifyNever(() => metadata.addFilmCollection(any()));
  });

  test('an edit made during the lookup is kept', () async {
    final item = await save();
    duringLookup = () => items.update(item.copyWith(title: 'Edited'));

    await record('i1');

    final saved = (await items.getById('i1'))!;
    expect(saved.title, 'Edited');
    expect(saved.seriesPosition, 2);
  });

  test('an item deleted during the lookup stays as it is', () async {
    await save();
    duringLookup = () => items.softDelete('i1');

    await record('i1');

    expect(await series.findByExternalId('tmdb:2344'), isNull);
    expect((await items.getById('i1'))!.deleted, isTrue);
  });

  test('a failure is not passed on, as the item is already saved', () async {
    await save();
    duringLookup = () async => throw StateError('no connection');

    await record('i1');

    expect((await items.getById('i1'))!.seriesId, isNull);
  });
}
