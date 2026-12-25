import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/core/constants/api_constants.dart';
import 'package:mymediascanner/data/remote/api/dio_factory.dart';
import 'package:mymediascanner/data/remote/api/tmdb/tmdb_api.dart';
import 'package:mymediascanner/data/repositories/tmdb_wishlist_suggestions_source.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/recommendation.dart';
import 'package:mymediascanner/domain/usecases/recommend_next_usecase.dart';
import 'package:mymediascanner/domain/usecases/wishlist_suggestions_usecase.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/providers/tag_provider.dart';

final recommendNextUseCaseProvider = Provider<RecommendNextUseCase>((ref) {
  return const RecommendNextUseCase();
});

/// Top-N "recommended next" items derived from the live owned-items
/// and tag streams. Recomputes whenever the owned set or its tags change.
final recommendedNextProvider =
    Provider.family<AsyncValue<List<Recommendation>>, int>((ref, limit) {
  final usecase = ref.watch(recommendNextUseCaseProvider);
  final owned = ref.watch(ownedItemsProvider);
  final tagNames = ref.watch(tagNamesByMediaItemIdProvider);
  // Wait for both, so the list isn't shown without tags and then reordered.
  if (tagNames.isLoading) return const AsyncLoading();
  return owned.whenData((items) => usecase.rank(
        items,
        tagNamesByItemId: tagNames.requireValue,
        limit: limit,
      ));
});

/// Convenience: top 5.
final topRecommendationsProvider =
    Provider<AsyncValue<List<Recommendation>>>((ref) {
  return ref.watch(recommendedNextProvider(5));
});

/// Source of owned items if other widgets need them without rescoring.
final ownedItemsProvider = StreamProvider<List<MediaItem>>((ref) {
  return ref
      .watch(mediaItemRepositoryProvider)
      .watchByStatus(OwnershipStatus.owned);
});

final wishlistSuggestionsUseCaseProvider =
    Provider<WishlistSuggestionsUseCase>((ref) {
  final apiKeys = ref.watch(apiKeysProvider).value ?? {};
  final tmdbKey = apiKeys['tmdb'];
  final source = tmdbKey != null
      ? TmdbWishlistSuggestionsSource(
          TmdbApi(DioFactory.createWithBearerToken(
            baseUrl: ApiConstants.tmdbBaseUrl,
            token: tmdbKey,
          )),
        )
      : null;
  return WishlistSuggestionsUseCase(
    mediaRepository: ref.watch(mediaItemRepositoryProvider),
    source: source,
  );
});

final wishlistSuggestionsProvider =
    FutureProvider<List<WishlistSuggestion>>((ref) {
  return ref.watch(wishlistSuggestionsUseCaseProvider).suggest();
});
