// Tests that wishlist suggestions are ranked by the user's taste (#193)
// and leave out titles the user already has or wants (#195).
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

SuggestionCandidate _candidate(
  String id,
  List<String> genres, {
  MediaType mediaType = MediaType.film,
}) =>
    SuggestionCandidate(
      sourceId: id,
      metadata: MetadataResult(
        barcode: 'tmdb:$id',
        barcodeType: 'TMDB',
        mediaType: mediaType,
        title: id,
        genres: genres,
        extraMetadata: {
          'tmdb_id': int.tryParse(id),
          'media_type': mediaType == MediaType.tv ? 'tv' : 'movie',
        },
      ),
    );

MediaItem _owned(
  String id, {
  double? rating,
  List<String> genres = const [],
  int? tmdbId,
}) =>
    MediaItem(
      id: id,
      barcode: id,
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      extraMetadata: {'tmdb_id': ?tmdbId},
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
    List<MediaItem> wishlist = const [],
    required List<SuggestionCandidate> trending,
  }) {
    final repo = _MockMediaItemRepository();
    when(() => repo.watchByStatus(OwnershipStatus.owned))
        .thenAnswer((_) => Stream.value(owned));
    when(() => repo.watchByStatus(OwnershipStatus.wishlist))
        .thenAnswer((_) => Stream.value(wishlist));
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

  group('titles the user already has or wants', () {
    final loved = _owned('loved', rating: 5, genres: ['Horror']);

    test('passes on the media type and TMDB details', () async {
      final result = await usecase(
        owned: [loved],
        trending: [
          _candidate('1396', ['Horror'], mediaType: MediaType.tv),
        ],
      ).suggest();

      expect(result.single.mediaType, MediaType.tv);
      expect(result.single.extraMetadata,
          {'tmdb_id': 1396, 'media_type': 'tv'});
    });

    test('leaves out titles already on the wishlist', () async {
      final result = await usecase(
        owned: [loved],
        wishlist: [_owned('wanted', tmdbId: 348)],
        trending: [
          _candidate('348', ['Horror']),
          _candidate('679', ['Horror']),
        ],
      ).suggest();

      expect(result.map((s) => s.title), ['679']);
    });

    test('leaves out titles added before their TMDB ID was stored', () async {
      // Always saved as a film, whatever it was, with the ID only in the
      // barcode.
      final result = await usecase(
        owned: [loved, _owned('tmdb:348')],
        wishlist: [_owned('tmdb:1396')],
        trending: [
          _candidate('348', ['Horror']),
          _candidate('1396', ['Horror'], mediaType: MediaType.tv),
        ],
      ).suggest();

      expect(result, isEmpty);
    });

    test('keeps a TV series with the same TMDB ID as an owned film',
        () async {
      // TMDB numbers films and TV separately.
      final result = await usecase(
        owned: [loved, _owned('film', tmdbId: 1396)],
        trending: [
          _candidate('1396', ['Horror']),
          _candidate('1396', ['Horror'], mediaType: MediaType.tv),
        ],
      ).suggest();

      expect(result.map((s) => s.mediaType), [MediaType.tv]);
    });
  });
}
