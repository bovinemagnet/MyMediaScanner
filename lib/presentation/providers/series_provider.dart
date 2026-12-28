import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/data/repositories/series_repository_impl.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/series.dart';
import 'package:mymediascanner/domain/repositories/i_series_repository.dart';
import 'package:mymediascanner/domain/usecases/mirror_ownership_change_usecase.dart';
import 'package:mymediascanner/domain/usecases/record_film_collection_usecase.dart';
import 'package:mymediascanner/domain/usecases/refresh_metadata_usecase.dart';
import 'package:mymediascanner/domain/usecases/resolve_series_usecase.dart';
import 'package:mymediascanner/domain/usecases/save_media_item_usecase.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';

final seriesRepositoryProvider = Provider<ISeriesRepository>((ref) {
  return SeriesRepositoryImpl(
    dao: ref.watch(seriesDaoProvider),
    syncLogDao: ref.watch(syncLogDaoProvider),
  );
});

final allSeriesProvider = StreamProvider<List<SeriesWithCounts>>((ref) {
  return ref.watch(seriesRepositoryProvider).watchAllWithCounts();
});

/// The owned items in [seriesId], kept up to date as items change.
final seriesItemsProvider =
    StreamProvider.family<List<MediaItem>, String>((ref, seriesId) {
  final mediaRepo = ref.watch(mediaItemRepositoryProvider);
  return ref
      .watch(seriesRepositoryProvider)
      .watchOwnedItemIds(seriesId)
      .asyncMap((ids) async {
    final items = <MediaItem>[];
    for (final id in ids) {
      final item = await mediaRepo.getById(id);
      if (item != null) items.add(item);
    }
    return items;
  });
});

final resolveSeriesUseCaseProvider = Provider<ResolveSeriesUseCase>((ref) {
  return ResolveSeriesUseCase(
    seriesRepository: ref.watch(seriesRepositoryProvider),
    mediaItemRepository: ref.watch(mediaItemRepositoryProvider),
  );
});

/// Looks up and records a film's collection after it has been saved.
final recordFilmCollectionUseCaseProvider =
    Provider<RecordFilmCollectionUseCase>((ref) {
  return RecordFilmCollectionUseCase(
    metadataRepository: ref.watch(metadataRepositoryProvider),
    mediaItemRepository: ref.watch(mediaItemRepositoryProvider),
    resolveSeries: ref.watch(resolveSeriesUseCaseProvider),
  );
});

/// `RefreshMetadataUseCase` pre-wired with series resolution, so refreshing
/// an item saved before its series was recorded adds it to that series.
final refreshMetadataUseCaseProvider = Provider<RefreshMetadataUseCase>((ref) {
  return RefreshMetadataUseCase(
    metadataRepository: ref.watch(metadataRepositoryProvider),
    mediaItemRepository: ref.watch(mediaItemRepositoryProvider),
    resolveSeries: ref.watch(resolveSeriesUseCaseProvider),
  );
});

/// `SaveMediaItemUseCase` pre-wired with series resolution and the TMDB
/// ownership-mirror hook. Prefer this over constructing the use case inline
/// so saves consistently populate the series table and replicate ownership
/// to the user's TMDB private list when `mirrorOwnership` is enabled.
final saveMediaItemUseCaseProvider = Provider<SaveMediaItemUseCase>((ref) {
  // Guard: mirrorOwnershipChangeUseCaseProvider throws if the TMDB API key
  // is not configured. Read it safely so a missing key simply disables the
  // mirror rather than crashing the provider graph.
  MirrorOwnershipChangeUseCase? mirror;
  try {
    mirror = ref.watch(mirrorOwnershipChangeUseCaseProvider);
  } catch (_) {
    mirror = null;
  }

  return SaveMediaItemUseCase(
    repository: ref.watch(mediaItemRepositoryProvider),
    resolveSeries: ref.watch(resolveSeriesUseCaseProvider),
    mirror: mirror,
    readMirrorEnabled: () =>
        ref.read(tmdbAccountSyncSettingsProvider).mirrorOwnership,
  );
});
