import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/mappers/musicbrainz_mapper.dart';
import 'package:mymediascanner/data/mappers/tmdb_mapper.dart';
import 'package:mymediascanner/data/remote/api/musicbrainz/models/musicbrainz_release_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_collection_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_movie_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_search_result_dto.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';

void main() {
  group('MusicBrainz series extraction', () {
    test('promotes release-group id and title to series fields', () {
      const dto = MusicBrainzReleaseDto(
        id: 'rel-1',
        title: 'OK Computer',
        releaseGroup: MusicBrainzReleaseGroupDto(
          id: 'rg-42',
          title: 'OK Computer',
          primaryType: 'Album',
        ),
      );

      final result = MusicBrainzMapper.fromRelease(dto, '123', 'EAN13');

      expect(result.seriesExternalId, 'mb:rg-42');
      expect(result.seriesName, 'OK Computer');
    });

    test('leaves series fields null when releaseGroup absent', () {
      const dto = MusicBrainzReleaseDto(id: 'rel-1', title: 't');
      final result = MusicBrainzMapper.fromRelease(dto, '123', 'EAN13');
      expect(result.seriesExternalId, isNull);
      expect(result.seriesName, isNull);
    });
  });

  group('TMDB enrichWithMovieDetail', () {
    test('populates series fields from belongs_to_collection', () {
      const search = TmdbSearchResultDto(id: 1, title: 'Iron Man', mediaType: 'movie');
      final base = TmdbMapper.fromSearchResult(search, '123', 'EAN13');
      const detail = TmdbMovieDetailDto(
        id: 1,
        title: 'Iron Man',
        belongsToCollection:
            TmdbCollectionRefDto(id: 86311, name: 'The Avengers Collection'),
      );

      final enriched = TmdbMapper.enrichWithMovieDetail(base, detail);

      expect(enriched.seriesExternalId, 'tmdb:86311');
      expect(enriched.seriesName, 'The Avengers Collection');
    });

    test('returns input unchanged when no belongs_to_collection', () {
      const search =
          TmdbSearchResultDto(id: 1, title: 'Standalone', mediaType: 'movie');
      final base = TmdbMapper.fromSearchResult(search, '123', 'EAN13');
      const detail =
          TmdbMovieDetailDto(id: 1, title: 'Standalone');

      final enriched = TmdbMapper.enrichWithMovieDetail(base, detail);

      expect(enriched, base);
    });
  });

  group('TMDB enrichWithCollection', () {
    final today = DateTime(2026, 6, 1);

    MetadataResult film(int id) => TmdbMapper.fromSearchResult(
          TmdbSearchResultDto(id: id, title: 'Film $id', mediaType: 'movie'),
          '123',
          'EAN13',
        ).copyWith(seriesExternalId: 'tmdb:9', seriesName: 'The Collection');

    // Deliberately out of release order, as TMDB returns them.
    const collection = TmdbCollectionDetailDto(parts: [
      TmdbCollectionPartDto(id: 3, releaseDate: '2019-12-18'),
      TmdbCollectionPartDto(id: 5, releaseDate: ''),
      TmdbCollectionPartDto(id: 1, releaseDate: '1977-05-25'),
      TmdbCollectionPartDto(id: 4, releaseDate: '2027-05-01'),
      TmdbCollectionPartDto(id: 6),
      TmdbCollectionPartDto(id: 2, releaseDate: '1980-05-20'),
    ]);

    test('numbers films by release date and counts only released ones', () {
      for (final (id, position) in [(1, 1), (2, 2), (3, 3)]) {
        final result =
            TmdbMapper.enrichWithCollection(film(id), collection, today);
        expect(result.seriesPosition, position, reason: 'film $id');
        expect(result.seriesTotalCount, 3, reason: 'film $id');
      }
    });

    test('places films that are not out yet after the released ones', () {
      expect(
        TmdbMapper.enrichWithCollection(film(4), collection, today)
            .seriesPosition,
        4,
      );
      expect(
        TmdbMapper.enrichWithCollection(film(5), collection, today)
            .seriesPosition,
        greaterThan(4),
      );
    });

    test('counts a film released today', () {
      final result = TmdbMapper.enrichWithCollection(
          film(4), collection, DateTime(2027, 5, 1));
      expect(result.seriesTotalCount, 4);
    });

    test('has no position when the film is missing from the list', () {
      final result =
          TmdbMapper.enrichWithCollection(film(99), collection, today);
      expect(result.seriesPosition, isNull);
      expect(result.seriesTotalCount, 3);
    });

    test('leaves the total unknown when no film is listed as released', () {
      final result = TmdbMapper.enrichWithCollection(
          film(1), const TmdbCollectionDetailDto(), today);
      expect(result, film(1));
    });
  });
}
