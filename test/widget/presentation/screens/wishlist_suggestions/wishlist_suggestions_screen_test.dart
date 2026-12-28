import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/recommendation.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/usecases/record_film_collection_usecase.dart';
import 'package:mymediascanner/domain/usecases/save_media_item_usecase.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/series_provider.dart';
import 'package:mymediascanner/presentation/screens/wishlist_suggestions/wishlist_suggestions_screen.dart';

class MockSaveMediaItemUseCase extends Mock implements SaveMediaItemUseCase {}

class MockRecordFilmCollectionUseCase extends Mock
    implements RecordFilmCollectionUseCase {}

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

WishlistSuggestion _suggestion({
  String id = 'tt001',
  String title = 'Interstellar',
  int? year = 2014,
  MediaType mediaType = MediaType.film,
  Map<String, dynamic> extraMetadata = const {},
}) =>
    WishlistSuggestion(
      externalId: id,
      mediaType: mediaType,
      extraMetadata: extraMetadata,
      title: title,
      year: year,
      source: 'tmdb',
      score: 0.9,
      reasons: const [
        RecommendationReason(label: 'Sci-Fi', weight: 1.0),
      ],
    );

MediaItem _mediaItem() => const MediaItem(
      id: 'mi1',
      barcode: 'tt001',
      barcodeType: 'TMDB',
      mediaType: MediaType.film,
      title: 'Interstellar',
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
      ownershipStatus: OwnershipStatus.wishlist,
    );

Widget _wrap({
  required List<WishlistSuggestion> suggestions,
  required SaveMediaItemUseCase saveUseCase,
  RecordFilmCollectionUseCase? recordFilmCollection,
}) {
  if (recordFilmCollection == null) {
    recordFilmCollection = MockRecordFilmCollectionUseCase();
    when(() => recordFilmCollection!(any())).thenAnswer((_) async {});
  }
  return ProviderScope(
    overrides: [
      // Override the FutureProvider to return a fixed list synchronously.
      wishlistSuggestionsProvider.overrideWith(
        (ref) async => suggestions,
      ),
      saveMediaItemUseCaseProvider.overrideWithValue(saveUseCase),
      recordFilmCollectionUseCaseProvider
          .overrideWithValue(recordFilmCollection),
    ],
    child: const MaterialApp(
      home: WishlistSuggestionsScreen(),
    ),
  );
}

void main() {
  late MockSaveMediaItemUseCase saveUseCase;

  setUp(() {
    saveUseCase = MockSaveMediaItemUseCase();
  });

  setUpAll(() {
    registerFallbackValue(
      const MetadataResult(
        barcode: 'tt001',
        barcodeType: 'TMDB',
        mediaType: MediaType.film,
        title: 'Interstellar',
        sourceApis: ['tmdb'],
      ),
    );
    registerFallbackValue(OwnershipStatus.owned);
  });

  testWidgets('renders suggestion cards from the provider', (tester) async {
    await tester.pumpWidget(_wrap(
      suggestions: [
        _suggestion(id: 'tt001', title: 'Interstellar', year: 2014),
        _suggestion(id: 'tt002', title: 'Arrival', year: 2016),
      ],
      saveUseCase: saveUseCase,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.text('Arrival'), findsOneWidget);
    // Reason chip should appear for each suggestion.
    expect(find.text('Sci-Fi'), findsAtLeastNWidgets(1));
  });

  testWidgets('tapping Wishlist button calls save use case', (tester) async {
    when(() => saveUseCase.execute(
          any(),
          ownershipStatus: any(named: 'ownershipStatus'),
        )).thenAnswer((_) async => _mediaItem());

    await tester.pumpWidget(_wrap(
      suggestions: [_suggestion(id: 'tt001', title: 'Interstellar')],
      saveUseCase: saveUseCase,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wishlist'));
    await tester.pumpAndSettle();

    final captured = verify(() => saveUseCase.execute(
          captureAny(),
          ownershipStatus: captureAny(named: 'ownershipStatus'),
        )).captured;

    final savedMetadata = captured[0] as MetadataResult;
    expect(savedMetadata.title, 'Interstellar');

    final status = captured[1] as OwnershipStatus;
    expect(status, OwnershipStatus.wishlist);
  });

  testWidgets('looks up the collection of the saved item without waiting',
      (tester) async {
    final record = MockRecordFilmCollectionUseCase();
    when(() => record(any())).thenAnswer((_) => Completer<void>().future);
    when(() => saveUseCase.execute(
          any(),
          ownershipStatus: any(named: 'ownershipStatus'),
        )).thenAnswer((_) async => _mediaItem());
    await tester.pumpWidget(_wrap(
      suggestions: [_suggestion()],
      saveUseCase: saveUseCase,
      recordFilmCollection: record,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wishlist'));
    await tester.pump();

    verify(() => record('mi1')).called(1);
    expect(find.text('Interstellar added to wishlist'), findsOneWidget);
  });

  group('while the list reloads after an addition', () {
    late Completer<List<WishlistSuggestion>> reload;

    Future<void> pumpScreen(WidgetTester tester) async {
      reload = Completer();
      var loads = 0;
      final record = MockRecordFilmCollectionUseCase();
      when(() => record(any())).thenAnswer((_) async {});
      await tester.pumpWidget(ProviderScope(
        overrides: [
          wishlistSuggestionsProvider.overrideWith((ref) async => loads++ == 0
              ? [
                  _suggestion(),
                  _suggestion(id: 'tt002', title: 'Arrival'),
                ]
              : await reload.future),
          saveMediaItemUseCaseProvider.overrideWithValue(saveUseCase),
          recordFilmCollectionUseCaseProvider.overrideWithValue(record),
        ],
        child: const MaterialApp(home: WishlistSuggestionsScreen()),
      ));
      await tester.pumpAndSettle();
    }

    Finder buttonFor(String title) => find.descendant(
          of: find.widgetWithText(ListTile, title),
          matching: find.byType(FilledButton),
        );
    bool enabled(WidgetTester tester, String title) =>
        tester.widget<FilledButton>(buttonFor(title)).enabled;

    testWidgets('the added title cannot be added again', (tester) async {
      when(() => saveUseCase.execute(
            any(),
            ownershipStatus: any(named: 'ownershipStatus'),
          )).thenAnswer((_) async => _mediaItem());
      await pumpScreen(tester);

      // Twice before a frame is drawn, and once after.
      final button = tester.getCenter(buttonFor('Interstellar'));
      await tester.tapAt(button);
      await tester.tapAt(button);
      await tester.pump();
      await tester.tapAt(button);
      await tester.pump();

      verify(() => saveUseCase.execute(
            any(),
            ownershipStatus: any(named: 'ownershipStatus'),
          )).called(1);
      expect(enabled(tester, 'Interstellar'), isFalse);
      expect(enabled(tester, 'Arrival'), isTrue);
    });

    testWidgets('a title still listed afterwards stays disabled',
        (tester) async {
      when(() => saveUseCase.execute(
            any(),
            ownershipStatus: any(named: 'ownershipStatus'),
          )).thenAnswer((_) async => _mediaItem());
      await pumpScreen(tester);

      // Arrival was added after this reload had started.
      await tester.tap(buttonFor('Arrival'));
      await tester.pump();
      reload.complete([_suggestion(id: 'tt002', title: 'Arrival')]);
      await tester.pumpAndSettle();

      expect(find.text('Interstellar'), findsNothing);
      expect(enabled(tester, 'Arrival'), isFalse);
    });

    testWidgets('a title that could not be saved can be tried again',
        (tester) async {
      when(() => saveUseCase.execute(
            any(),
            ownershipStatus: any(named: 'ownershipStatus'),
          )).thenAnswer((_) async => throw StateError('disk full'));
      await pumpScreen(tester);

      await tester.tap(buttonFor('Interstellar'));
      await tester.pump();

      expect(find.textContaining('Could not add Interstellar'), findsOneWidget);
      expect(enabled(tester, 'Interstellar'), isTrue);
    });
  });

  testWidgets('saves a TV series as TV, with its TMDB ID', (tester) async {
    when(() => saveUseCase.execute(
          any(),
          ownershipStatus: any(named: 'ownershipStatus'),
        )).thenAnswer((_) async => _mediaItem());

    await tester.pumpWidget(_wrap(
      suggestions: [
        _suggestion(
          id: 'tmdb:1396',
          title: 'Breaking Bad',
          mediaType: MediaType.tv,
          extraMetadata: const {'tmdb_id': 1396, 'media_type': 'tv'},
        ),
      ],
      saveUseCase: saveUseCase,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wishlist'));
    await tester.pumpAndSettle();

    final saved = verify(() => saveUseCase.execute(
          captureAny(),
          ownershipStatus: any(named: 'ownershipStatus'),
        )).captured.single as MetadataResult;
    expect(saved.mediaType, MediaType.tv);
    expect(saved.extraMetadata, {'tmdb_id': 1396, 'media_type': 'tv'});
  });

  testWidgets(
    'mobile AppBar offers a way back to the dashboard',
    (tester) async {
      // Reached from the dashboard recommendations section, and its own
      // shell branch — so nothing to pop and no automatic back button.
      final router = GoRouter(
        initialLocation: '/wishlist-suggestions',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('dashboard')),
          ),
          GoRoute(
            path: '/wishlist-suggestions',
            builder: (_, _) => const WishlistSuggestionsScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            wishlistSuggestionsProvider.overrideWith((ref) async => const []),
            saveMediaItemUseCaseProvider.overrideWithValue(saveUseCase),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final back = find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.arrow_back),
      );
      expect(back, findsOneWidget);

      await tester.tap(back);
      await tester.pumpAndSettle();

      expect(find.text('dashboard'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
