// Wishlist suggestions — TMDB trending entries the user does not yet
// own, ranked against their taste profile.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/core/utils/platform_utils.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/recommendation.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/series_provider.dart';
import 'package:mymediascanner/presentation/widgets/empty_state.dart';
import 'package:mymediascanner/presentation/widgets/error_state.dart';
import 'package:mymediascanner/presentation/widgets/loading_indicator.dart';
import 'package:mymediascanner/presentation/widgets/screen_header.dart';
import 'package:mymediascanner/presentation/widgets/cover_decode_width.dart';

class WishlistSuggestionsScreen extends ConsumerStatefulWidget {
  const WishlistSuggestionsScreen({super.key});

  @override
  ConsumerState<WishlistSuggestionsScreen> createState() =>
      _WishlistSuggestionsScreenState();
}

class _WishlistSuggestionsScreenState
    extends ConsumerState<WishlistSuggestionsScreen> {
  /// Suggestions added but still listed: the list is fetched from TMDB again
  /// before they go, and adding one twice would save it twice.
  final _added = <(MediaType, String)>{};

  static (MediaType, String) _keyOf(WishlistSuggestion s) =>
      (s.mediaType, s.externalId);

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(wishlistSuggestionsProvider);
    // Once gone from the list, a title that comes back can be added again.
    ref.listen(wishlistSuggestionsProvider, (_, next) {
      if (next.value case final listed?) {
        _added.retainAll(listed.map(_keyOf).toSet());
      }
    });
    final isDesktop = PlatformCapability.isDesktop;

    return Scaffold(
      appBar: isDesktop
          ? null
          : AppBar(
              title: const Text('Wishlist suggestions'),
              // Own shell branch entered from the dashboard, so there is no
              // route to pop and no automatic back button.
              leading: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.go('/'),
              ),
            ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isDesktop)
              const ScreenHeader(
                title: 'Wishlist suggestions',
                subtitle:
                    'Trending titles you do not yet own, ranked by '
                    'the genres you rate highly.',
              ),
            Expanded(
              child: async.when(
                loading: () => const LoadingIndicator(),
                error: (e, _) => ErrorState(
                  message: 'Error: $e',
                  onRetry: () =>
                      ref.invalidate(wishlistSuggestionsProvider),
                ),
                data: (suggestions) {
                  if (suggestions.isEmpty) {
                    return const EmptyState(
                      icon: Icons.tips_and_updates_outlined,
                      message:
                          'No suggestions right now\nThey appear when a '
                          'trending title shares a genre with something you '
                          'own and rate 4 or higher. A TMDB API key is '
                          'needed too: add one in Settings.',
                    );
                  }
                  return ListView.separated(
                    itemCount: suggestions.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final suggestion = suggestions[i];
                      return _SuggestionTile(
                        suggestion: suggestion,
                        onAdd: _added.contains(_keyOf(suggestion))
                            ? null
                            : () => _addToWishlist(suggestion),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addToWishlist(WishlistSuggestion s) async {
    if (!_added.add(_keyOf(s))) return;
    setState(() {});
    final messenger = ScaffoldMessenger.of(context);
    final usecase = ref.read(saveMediaItemUseCaseProvider);
    final recordFilmCollection = ref.read(recordFilmCollectionUseCaseProvider);
    final metadata = MetadataResult(
      barcode: s.externalId,
      barcodeType: 'TMDB',
      mediaType: s.mediaType,
      title: s.title,
      coverUrl: s.coverUrl,
      year: s.year,
      genres: s.genres,
      extraMetadata: s.extraMetadata,
      sourceApis: const ['tmdb'],
    );
    try {
      final saved = await usecase.execute(metadata,
          ownershipStatus: OwnershipStatus.wishlist);
      unawaited(recordFilmCollection(saved.id));
    } catch (e) {
      if (!mounted) return;
      setState(() => _added.remove(_keyOf(s)));
      messenger.showSnackBar(
        SnackBar(content: Text('Could not add ${s.title}: $e')),
      );
      return;
    }
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text('${s.title} added to wishlist')),
    );
    // Refresh suggestions so the just-added entry disappears.
    ref.invalidate(wishlistSuggestionsProvider);
  }
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({required this.suggestion, required this.onAdd});

  final WishlistSuggestion suggestion;

  /// Null once added.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListTile(
      leading: suggestion.coverUrl != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                suggestion.coverUrl!,
                width: 48,
                height: 72,
                fit: BoxFit.cover,
                cacheWidth: coverDecodeWidth(context, width: 48, height: 72),
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.image_not_supported),
              ),
            )
          : const Icon(Icons.movie_outlined),
      title: Text(suggestion.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (suggestion.year != null)
            Text('${suggestion.year}',
                style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final reason in suggestion.reasons.take(3))
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    reason.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: accentTextColour(context),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      trailing: FilledButton.tonalIcon(
        icon: const Icon(Icons.favorite_border, size: 18),
        label: const Text('Wishlist'),
        onPressed: onAdd,
      ),
    );
  }
}
