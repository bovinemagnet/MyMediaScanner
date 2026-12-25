import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/metadata_candidate.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/usecases/resolve_series_usecase.dart';

/// Use case to re-fetch metadata from the original API source and merge it
/// into an existing [MediaItem], preserving user data.
///
/// Author: Paul Snow
/// @since 0.0.0
class RefreshMetadataUseCase {
  const RefreshMetadataUseCase({
    required IMetadataRepository metadataRepository,
    required IMediaItemRepository mediaItemRepository,
    this._resolveSeries,
  })  : _metadataRepo = metadataRepository,
        _mediaItemRepo = mediaItemRepository;

  final IMetadataRepository _metadataRepo;
  final IMediaItemRepository _mediaItemRepo;
  final ResolveSeriesUseCase? _resolveSeries;

  /// Re-fetches metadata for [item] from the API and merges the result,
  /// preserving user data (rating, review, tags, dateAdded).
  /// Returns the updated item, or [item] itself if no single match was
  /// found, so callers can tell the two apart with [identical].
  Future<MediaItem> execute(MediaItem item) async {
    final scanResult = await _metadataRepo.lookupBarcode(
      item.barcode,
      typeHint: item.mediaType,
    );

    // Only merge a single result, or the one of several that the item was
    // saved as; otherwise the caller gets back the unchanged item.
    final MetadataResult? metadata = switch (scanResult) {
      SingleScanResult(:final metadata) => metadata,
      MultiMatchScanResult(:final candidates) =>
        await _fetchSavedTitle(item, candidates),
      NotFoundScanResult() => null,
    };

    if (metadata == null) return item;

    final now = DateTime.now().millisecondsSinceEpoch;

    final updated = item.copyWith(
      title: metadata.title ?? item.title,
      subtitle: metadata.subtitle ?? item.subtitle,
      description: metadata.description ?? item.description,
      coverUrl: metadata.coverUrl ?? item.coverUrl,
      year: metadata.year ?? item.year,
      publisher: metadata.publisher ?? item.publisher,
      format: metadata.format ?? item.format,
      genres: metadata.genres.isNotEmpty ? metadata.genres : item.genres,
      extraMetadata: metadata.extraMetadata.isNotEmpty
          ? metadata.extraMetadata
          : item.extraMetadata,
      sourceApis:
          metadata.sourceApis.isNotEmpty ? metadata.sourceApis : item.sourceApis,
      criticScore: metadata.criticScore ?? item.criticScore,
      criticSource: metadata.criticSource ?? item.criticSource,
      updatedAt: now,
    );

    await _mediaItemRepo.update(updated);

    final resolveSeries = _resolveSeries;
    if (resolveSeries != null) {
      return resolveSeries.execute(updated, metadata);
    }
    return updated;
  }

  /// Metadata for the one of [candidates] with the TMDB ID stored on
  /// [item], or null if there isn't one.
  Future<MetadataResult?> _fetchSavedTitle(
    MediaItem item,
    List<MetadataCandidate> candidates,
  ) async {
    final tmdbId = item.extraMetadata['tmdb_id']?.toString();
    if (tmdbId == null) return null;
    for (final candidate in candidates) {
      if (candidate.sourceApi != 'tmdb' ||
          candidate.sourceId != tmdbId ||
          candidate.mediaType != item.mediaType) {
        continue;
      }
      final metadata = await _metadataRepo.fetchCandidateDetail(
        candidate,
        item.barcode,
        item.barcodeType,
      );
      // The fetch searches by title again and can settle for another one.
      return metadata?.extraMetadata['tmdb_id']?.toString() == tmdbId
          ? metadata
          : null;
    }
    return null;
  }
}
