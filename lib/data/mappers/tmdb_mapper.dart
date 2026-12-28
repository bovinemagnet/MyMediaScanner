import 'package:mymediascanner/data/mappers/tmdb_genres.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_collection_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_movie_detail_dto.dart';
import 'package:mymediascanner/data/remote/api/tmdb/models/tmdb_search_result_dto.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_candidate.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';

abstract final class TmdbMapper {
  static MetadataResult fromSearchResult(
    TmdbSearchResultDto dto,
    String barcode,
    String barcodeType,
  ) {
    final isTV = dto.mediaType == 'tv';
    return MetadataResult(
      barcode: barcode,
      barcodeType: barcodeType,
      mediaType: isTV ? MediaType.tv : MediaType.film,
      title: dto.effectiveTitle,
      coverUrl: dto.posterUrl,
      year: dto.effectiveYear,
      description: dto.overview,
      genres: tmdbGenreNames(dto.genreIds),
      extraMetadata: {
        'tmdb_id': dto.id,
        if (isTV) 'media_type': 'tv' else 'media_type': 'movie',
      },
      sourceApis: ['tmdb'],
      criticScore: dto.voteAverage, // TMDB is already 0-10 scale
      criticSource: dto.voteAverage != null ? 'TMDB' : null,
    );
  }

  /// Returns the input result with collection (series) fields populated
  /// from a movie-detail response. Search and find responses do not say
  /// which collection a film belongs to.
  static MetadataResult enrichWithMovieDetail(
    MetadataResult result,
    TmdbMovieDetailDto detail,
  ) {
    final collection = detail.belongsToCollection;
    if (collection?.id == null) return result;
    return result.copyWith(
      seriesExternalId: 'tmdb:${collection!.id}',
      seriesName: collection.name,
    );
  }

  /// Returns the input result with the size of its film collection and the
  /// film's place in it, in release order.
  ///
  /// Films not released by [today] are left out of the total, as nobody can
  /// own them yet, and are numbered after the released ones.
  static MetadataResult enrichWithCollection(
    MetadataResult result,
    TmdbCollectionDetailDto collection,
    DateTime today,
  ) {
    // ISO dates sort as text; a film with no date goes last.
    String releaseDate(TmdbCollectionPartDto part) =>
        (part.releaseDate ?? '').isEmpty ? '9999' : part.releaseDate!;

    final parts = [...?collection.parts]
      ..sort((a, b) => releaseDate(a).compareTo(releaseDate(b)));
    final todayIso = today.toIso8601String().substring(0, 10);
    final released =
        parts.where((p) => releaseDate(p).compareTo(todayIso) <= 0).length;
    final index =
        parts.indexWhere((p) => p.id == result.extraMetadata['tmdb_id']);
    return result.copyWith(
      seriesPosition: index < 0 ? null : index + 1,
      seriesTotalCount: released == 0 ? null : released,
    );
  }

  static MetadataCandidate toCandidate(TmdbSearchResultDto dto) {
    final isTV = dto.mediaType == 'tv';
    return MetadataCandidate(
      sourceApi: 'tmdb',
      sourceId: dto.id?.toString() ?? '',
      title: dto.effectiveTitle ?? '',
      coverUrl: dto.posterUrl,
      year: dto.effectiveYear,
      mediaType: isTV ? MediaType.tv : MediaType.film,
    );
  }
}
