// Tests that film lookups record the TMDB collection the film belongs to,
// with its total and the film's place in it (#205).
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/dao/barcode_cache_dao.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_collection_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_find_result_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_movie_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_search_result_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/tmdb_api.dart';
import 'package:mymediascanner/data/repositories/metadata_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_candidate.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';

class _MockCacheDao extends Mock implements BarcodeCacheDao {}

class _MockTmdbApi extends Mock implements TmdbApi {}

const _film = TmdbSearchResultDto(
  id: 604,
  title: 'The Matrix Reloaded',
  mediaType: 'movie',
);

void main() {
  late _MockCacheDao cache;
  late _MockTmdbApi tmdb;
  late MetadataRepositoryImpl repo;

  setUpAll(() => registerFallbackValue(const BarcodeCacheTableCompanion()));

  setUp(() {
    cache = _MockCacheDao();
    tmdb = _MockTmdbApi();
    repo = MetadataRepositoryImpl(cacheDao: cache, tmdbApi: tmdb);
    when(() => cache.getByBarcode(any())).thenAnswer((_) async => null);
    when(() => cache.upsert(any())).thenAnswer((_) async {});
    when(() => tmdb.findByExternalId('tt0234215')).thenAnswer(
      (_) async => const TmdbFindResponseDto(movieResults: [_film]),
    );
    when(() => tmdb.getMovieDetail(604)).thenAnswer(
      (_) async => const TmdbMovieDetailDto(
        id: 604,
        belongsToCollection:
            TmdbCollectionRefDto(id: 2344, name: 'The Matrix Collection'),
      ),
    );
    when(() => tmdb.getCollection(2344)).thenAnswer(
      (_) async => const TmdbCollectionDetailDto(parts: [
        TmdbCollectionPartDto(id: 604, releaseDate: '2003-05-15'),
        TmdbCollectionPartDto(id: 603, releaseDate: '1999-03-31'),
      ]),
    );
  });

  Future<MetadataResult> scan() async =>
      (await repo.lookupBarcode('tt0234215') as SingleScanResult).metadata;

  void expectCollection(MetadataResult result) {
    expect(result.seriesExternalId, 'tmdb:2344');
    expect(result.seriesName, 'The Matrix Collection');
    expect(result.seriesPosition, 2);
    expect(result.seriesTotalCount, 2);
  }

  test('a scanned film carries its collection', () async {
    expectCollection(await scan());
  });

  test('a film from the barcode cache carries its collection', () async {
    when(() => cache.getByBarcode('tt0234215')).thenAnswer(
      (_) async => BarcodeCacheTableData(
        barcode: 'tt0234215',
        mediaTypeHint: 'film',
        responseJson: jsonEncode(_film.toJson()),
        sourceApi: 'tmdb',
        cachedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    expectCollection(await scan());
    verifyNever(() => tmdb.findByExternalId(any()));
  });

  test('a film picked from several matches carries its collection', () async {
    when(() => tmdb.searchMulti('The Matrix Reloaded')).thenAnswer(
      (_) async => const TmdbSearchResponseDto(results: [_film]),
    );

    final result = await repo.fetchCandidateDetail(
      const MetadataCandidate(
        sourceApi: 'tmdb',
        sourceId: '604',
        title: 'The Matrix Reloaded',
      ),
      '123',
      'ean13',
    );

    expectCollection(result!);
  });

  test('a film found by title carries its collection', () async {
    when(() => tmdb.searchMulti('matrix reloaded')).thenAnswer(
      (_) async => const TmdbSearchResponseDto(results: [_film]),
    );

    final result = await repo.searchByTitle(
      'matrix reloaded',
      '123',
      'ean13',
      typeHint: MediaType.film,
    );

    expectCollection((result as SingleScanResult).metadata);
  });

  test('a TV programme never triggers a film lookup', () async {
    // TMDB numbers films and TV separately, so the ID would be another title.
    when(() => tmdb.findByExternalId('tt0234215')).thenAnswer(
      (_) async => const TmdbFindResponseDto(
        tvResults: [TmdbSearchResultDto(id: 604, name: 'A show')],
      ),
    );

    expect((await scan()).seriesExternalId, isNull);
    verifyNever(() => tmdb.getMovieDetail(any()));
  });

  test('a film outside any collection makes no second request', () async {
    when(() => tmdb.getMovieDetail(604))
        .thenAnswer((_) async => const TmdbMovieDetailDto(id: 604));

    expect((await scan()).seriesExternalId, isNull);
    verifyNever(() => tmdb.getCollection(any()));
  });

  test('a failed detail request still returns the film', () async {
    when(() => tmdb.getMovieDetail(604))
        .thenThrow(DioException(requestOptions: RequestOptions()));

    final result = await scan();

    expect(result.title, 'The Matrix Reloaded');
    expect(result.seriesExternalId, isNull);
  });

  test('a failed collection request keeps the name without a total', () async {
    when(() => tmdb.getCollection(2344))
        .thenThrow(DioException(requestOptions: RequestOptions()));

    final result = await scan();

    expect(result.seriesExternalId, 'tmdb:2344');
    expect(result.seriesName, 'The Matrix Collection');
    expect(result.seriesTotalCount, isNull);
    expect(result.seriesPosition, isNull);
  });
}
