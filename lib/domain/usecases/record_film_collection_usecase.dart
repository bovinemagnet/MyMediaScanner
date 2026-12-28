import 'package:mymediascanner/core/utils/debug_log.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/usecases/resolve_series_usecase.dart';

/// Puts a saved film in its TMDB collection, for films added from a TMDB
/// list rather than looked up first.
///
/// Best-effort and meant to run after the save, without waiting for it: the
/// lookup takes up to two requests, and the item is complete without it.
class RecordFilmCollectionUseCase {
  const RecordFilmCollectionUseCase({
    required IMetadataRepository metadataRepository,
    required IMediaItemRepository mediaItemRepository,
    required this._resolveSeries,
  })  : _metadata = metadataRepository,
        _items = mediaItemRepository;

  final IMetadataRepository _metadata;
  final IMediaItemRepository _items;
  final ResolveSeriesUseCase _resolveSeries;

  Future<void> call(String mediaItemId) async {
    try {
      final saved = await _items.getById(mediaItemId);
      final tmdbId = saved?.extraMetadata['tmdb_id'];
      if (saved == null ||
          tmdbId == null ||
          saved.mediaType != MediaType.film) {
        return;
      }
      final metadata = await _metadata.addFilmCollection(MetadataResult(
        barcode: saved.barcode,
        barcodeType: saved.barcodeType,
        extraMetadata: {'tmdb_id': tmdbId, 'media_type': 'movie'},
      ));
      // Read it again: it may have been edited or deleted meanwhile.
      final item = await _items.getById(mediaItemId);
      if (item == null || item.deleted) return;
      await _resolveSeries.execute(item, metadata);
    } catch (e) {
      debugLog('Recording the film collection failed: $e');
    }
  }
}
