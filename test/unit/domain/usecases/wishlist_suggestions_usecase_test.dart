// Tests that wishlist suggestions are ranked by the user's taste (#193).
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_wishlist_suggestions_source.dart';
import 'package:mymediascanner/domain/usecases/wishlist_suggestions_usecase.dart';

class _MockMediaItemRepository extends Mock implements IMediaItemRepository {}

class _FakeSource implements IWishlistSuggestionsSource {
  _FakeSource(this.candidates);

  final List<SuggestionCandidate> candidates;

  @override
  Future<List<SuggestionCandidate>> trendingCandidates() async => candidates;
}

SuggestionCandidate _candidate(String id, List<String> genres) =>
    SuggestionCandidate(
      sourceId: id,
      metadata: MetadataResult(
        barcode: 'tmdb:$id',
        barcodeType: 'TMDB',
        mediaType: MediaType.film,
        title: id,
        genres: genres,
      ),
    );

MediaItem _owned(String id, {double? rating, List<String> genres = const []}) =>
    MediaItem(
      id: id,
      barcode: id,
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: id,
      genres: genres,
      userRating: rating,
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );

void main() {
  WishlistSuggestionsUseCase usecase({
    required List<MediaItem> owned,
    required List<SuggestionCandidate> trending,
  }) {
    final repo = _MockMediaItemRepository();
    when(() => repo.watchByStatus(OwnershipStatus.owned))
        .thenAnswer((_) => Stream.value(owned));
    return WishlistSuggestionsUseCase(
      mediaRepository: repo,
      source: _FakeSource(trending),
    );
  }

  test('ranks trending titles by the genres the user loves', () async {
    final result = await usecase(
      owned: [
        _owned('a', rating: 5, genres: ['Horror', 'Drama']),
        _owned('b', rating: 5, genres: ['Horror']),
      ],
      trending: [
        _candidate('drama', ['Drama']),
        _candidate('horror', ['Horror']),
      ],
    ).suggest();

    expect(result.map((s) => s.title), ['horror', 'drama']);
    // Being new to the user is no reason to suggest a title, so the
    // genre is the only one given.
    expect(result.first.reasons.map((r) => r.label),
        ['Matches genres you like: Horror']);
  });

  test('leaves out titles that match nothing the user loves', () async {
    final result = await usecase(
      owned: [
        _owned('a', rating: 5, genres: ['Horror']),
        _owned('b', rating: 2, genres: ['Romance']),
      ],
      trending: [
        _candidate('romance', ['Romance']),
        _candidate('unknown', []),
      ],
    ).suggest();

    expect(result, isEmpty);
  });
}
