// Widget tests for CollectionScreen.
//
// Covers: empty state, list rendering, media-type filtering and search
// filtering.  All external dependencies are replaced with lightweight
// hand-written fakes so the tests remain fast and isolated.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_borrower_repository.dart';
import 'package:mymediascanner/domain/repositories/i_loan_repository.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/collection_rip_status_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/saved_searches_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/collection_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../_fakes/fake_file_picker.dart';

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

class MockLoanRepository extends Mock implements ILoanRepository {}

class MockBorrowerRepository extends Mock implements IBorrowerRepository {}

class MockRipLibraryRepository extends Mock implements IRipLibraryRepository {}

class MockMetadataRepository extends Mock implements IMetadataRepository {}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

int _ts = 1_000_000;

MediaItem _item({
  String id = 'i1',
  String title = 'Test Item',
  MediaType mediaType = MediaType.film,
}) {
  return MediaItem(
    id: id,
    barcode: '1234567890123',
    barcodeType: 'ean13',
    mediaType: mediaType,
    title: title,
    dateAdded: _ts++,
    dateScanned: _ts++,
    updatedAt: _ts++,
    ownershipStatus: OwnershipStatus.owned,
  );
}

/// Sets a desktop-sized viewport (1280×800) so [CollectionScreen]'s
/// desktop layout (`ScreenHeader`, `MasterDetailLayout`, grid) has room
/// to lay out without overflowing.
void _configureDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Sets a phone-sized viewport matching a Galaxy S9+ in logical pixels
/// (411.4×797.7dp) so [CollectionScreen]'s mobile `AppBar` branch is laid
/// out at a realistic narrow width.
void _configureMobileViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(411, 798);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Wraps [CollectionScreen] in a minimal GoRouter + ProviderScope so that
/// GoRouter-dependent code (context.go, etc.) does not throw.
Widget _wrap({
  required IMediaItemRepository mediaRepo,
  required ILoanRepository loanRepo,
  required IBorrowerRepository borrowerRepo,
  required IRipLibraryRepository ripRepo,
  IMetadataRepository? metadataRepo,
}) {
  final router = GoRouter(
    initialLocation: '/collection',
    routes: [
      GoRoute(
        path: '/collection',
        builder: (_, _) => const CollectionScreen(),
      ),
      GoRoute(
        path: '/collection/item/:id',
        builder: (_, state) =>
            Scaffold(body: Text('detail:${state.pathParameters['id']}')),
      ),
      GoRoute(
        path: '/scan',
        builder: (_, _) => const Scaffold(body: Text('scan')),
      ),
      GoRoute(
        path: '/shelves',
        builder: (_, _) => const Scaffold(body: Text('shelves')),
      ),
      GoRoute(
        path: '/wishlist',
        builder: (_, _) => const Scaffold(body: Text('wishlist')),
      ),
      GoRoute(
        path: '/collection/statistics',
        builder: (_, _) => const Scaffold(body: Text('statistics')),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      mediaItemRepositoryProvider.overrideWithValue(mediaRepo),
      loanRepositoryProvider.overrideWithValue(loanRepo),
      borrowerRepositoryProvider.overrideWithValue(borrowerRepo),
      ripLibraryRepositoryProvider.overrideWithValue(ripRepo),
      if (metadataRepo != null)
        metadataRepositoryProvider.overrideWithValue(metadataRepo),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void _stubEmpty(
  MockMediaItemRepository repo,
  MockLoanRepository loanRepo,
  MockRipLibraryRepository ripRepo,
) {
  when(() => repo.watchByStatus(OwnershipStatus.owned))
      .thenAnswer((_) => Stream.value(<MediaItem>[]));
  when(() => repo.watchAll(
        mediaType: any(named: 'mediaType'),
        searchQuery: any(named: 'searchQuery'),
        tagIds: any(named: 'tagIds'),
        sortBy: any(named: 'sortBy'),
        ascending: any(named: 'ascending'),
      )).thenAnswer((_) => Stream.value(<MediaItem>[]));
  when(() => loanRepo.watchActiveLoans())
      .thenAnswer((_) => Stream.value([]));
  when(() => loanRepo.watchAll()).thenAnswer((_) => Stream.value([]));
  when(() => ripRepo.watchRippedMediaItemIds())
      .thenAnswer((_) => Stream.value(<String>{}));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  setUpAll(() {
    registerFallbackValue(_item());
    registerFallbackValue(OwnershipStatus.owned);
  });

  group('CollectionScreen', () {
    late MockMediaItemRepository mediaRepo;
    late MockLoanRepository loanRepo;
    late MockBorrowerRepository borrowerRepo;
    late MockRipLibraryRepository ripRepo;

    setUp(() {
      // Mock SharedPreferences so any provider that reads it (e.g. the
      // split-ratio provider used by MasterDetailLayout) resolves
      // synchronously instead of hanging the platform channel.
      SharedPreferences.setMockInitialValues(<String, Object>{});
      mediaRepo = MockMediaItemRepository();
      loanRepo = MockLoanRepository();
      borrowerRepo = MockBorrowerRepository();
      ripRepo = MockRipLibraryRepository();
    });

    testWidgets(
      'renders the empty state when the collection is empty',
      (tester) async {
        _configureDesktopViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('No items yet'),
          findsOneWidget,
        );
      },
      // Force the desktop branch of CollectionScreen — the mobile branch
      // puts a SortSelector (DropdownButton in a Flexible) into
      // AppBar.actions where the unbounded width trips a layout assert.
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'says so when the filters match nothing in a non-empty library',
      (tester) async {
        _configureDesktopViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);
        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value([_item(title: 'Film One')]));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilterChip, 'Book'));
        await tester.pumpAndSettle();

        expect(find.text('Nothing matches your search or filters.'),
            findsOneWidget);
        expect(find.textContaining('No items yet'), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'renders a card per item when the list is non-empty',
      (tester) async {
        _configureDesktopViewport(tester);

        final items = [
          _item(id: 'i1', title: 'Film One'),
          _item(id: 'i2', title: 'Film Two'),
          _item(id: 'i3', title: 'Film Three'),
        ];

        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value(items));
        when(() => loanRepo.watchActiveLoans())
            .thenAnswer((_) => Stream.value([]));
        when(() => loanRepo.watchAll())
            .thenAnswer((_) => Stream.value([]));
        when(() => ripRepo.watchRippedMediaItemIds())
            .thenAnswer((_) => Stream.value(<String>{}));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Film One'), findsOneWidget);
        expect(find.text('Film Two'), findsOneWidget);
        expect(find.text('Film Three'), findsOneWidget);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'refreshing from the right-click menu says when nothing was found',
      (tester) async {
        _configureDesktopViewport(tester);
        final metadataRepo = MockMetadataRepository();
        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value([_item(title: 'Film One')]));
        when(() => loanRepo.watchActiveLoans())
            .thenAnswer((_) => Stream.value([]));
        when(() => loanRepo.watchAll())
            .thenAnswer((_) => Stream.value([]));
        when(() => ripRepo.watchRippedMediaItemIds())
            .thenAnswer((_) => Stream.value(<String>{}));
        when(() => metadataRepo.lookupBarcode(
              any(),
              typeHint: MediaType.film,
            )).thenAnswer((_) async => const ScanResult.notFound(
              barcode: '1234567890123',
              barcodeType: 'ean13',
            ));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            metadataRepo: metadataRepo,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Film One'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Refresh metadata'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('No matching metadata found'), findsOneWidget);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'filter-by-type restricts the visible items',
      (tester) async {
        _configureDesktopViewport(tester);

        // Three items: two films, one music album.
        final filmOne = _item(id: 'f1', title: 'Action Film', mediaType: MediaType.film);
        final filmTwo = _item(id: 'f2', title: 'Drama Film', mediaType: MediaType.film);
        final album = _item(id: 'm1', title: 'Rock Album', mediaType: MediaType.music);

        // The collection provider first loads all owned items …
        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value([filmOne, filmTwo, album]));
        // … then when a mediaType filter is active it calls watchAll (via
        // watchByStatus for the no-search branch, filtering in memory).
        // We stub watchAll defensively as well.
        when(() => mediaRepo.watchAll(
              mediaType: any(named: 'mediaType'),
              searchQuery: any(named: 'searchQuery'),
              tagIds: any(named: 'tagIds'),
              sortBy: any(named: 'sortBy'),
              ascending: any(named: 'ascending'),
            )).thenAnswer((_) => Stream.value([filmOne, filmTwo]));
        when(() => loanRepo.watchActiveLoans())
            .thenAnswer((_) => Stream.value([]));
        when(() => loanRepo.watchAll())
            .thenAnswer((_) => Stream.value([]));
        when(() => ripRepo.watchRippedMediaItemIds())
            .thenAnswer((_) => Stream.value(<String>{}));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        // Confirm all three items are initially visible.
        expect(find.text('Action Film'), findsOneWidget);
        expect(find.text('Rock Album'), findsOneWidget);

        // Tap the 'Film' filter chip.
        await tester.tap(find.text('Film').first);
        await tester.pumpAndSettle();

        // Only films should remain; music item filtered out.
        expect(find.text('Action Film'), findsOneWidget);
        expect(find.text('Drama Film'), findsOneWidget);
        expect(find.text('Rock Album'), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'search input filters by title',
      (tester) async {
        _configureDesktopViewport(tester);

        final items = [
          _item(id: 's1', title: 'Blade Runner'),
          _item(id: 's2', title: 'The Matrix'),
          _item(id: 's3', title: 'Blade II'),
        ];

        // Initial load uses watchByStatus.
        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value(items));

        // When a search query is present the collection provider calls
        // watchAll (the FTS path).  Return only the "Blade" results.
        when(() => mediaRepo.watchAll(
              mediaType: any(named: 'mediaType'),
              searchQuery: any(named: 'searchQuery'),
              tagIds: any(named: 'tagIds'),
              sortBy: any(named: 'sortBy'),
              ascending: any(named: 'ascending'),
            )).thenAnswer((invocation) {
          final query =
              invocation.namedArguments[const Symbol('searchQuery')] as String?;
          if (query != null && query.toLowerCase().contains('blade')) {
            return Stream.value([items[0], items[2]]);
          }
          return Stream.value(items);
        });

        when(() => loanRepo.watchActiveLoans())
            .thenAnswer((_) => Stream.value([]));
        when(() => loanRepo.watchAll())
            .thenAnswer((_) => Stream.value([]));
        when(() => ripRepo.watchRippedMediaItemIds())
            .thenAnswer((_) => Stream.value(<String>{}));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        // All three items initially present.
        expect(find.text('The Matrix'), findsOneWidget);
        expect(find.text('Blade Runner'), findsOneWidget);

        // Type a query into the SearchBar.
        await tester.enterText(find.byType(SearchBar), 'Blade');
        await tester.pumpAndSettle();

        // Only Blade items should be visible; The Matrix should be gone.
        expect(find.text('Blade Runner'), findsOneWidget);
        expect(find.text('Blade II'), findsOneWidget);
        expect(find.text('The Matrix'), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'search waits for typing to pause before querying',
      (tester) async {
        _configureDesktopViewport(tester);

        final items = [_item(id: 's1', title: 'Blade Runner')];
        when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
            .thenAnswer((_) => Stream.value(items));
        when(() => mediaRepo.watchAll(
              mediaType: any(named: 'mediaType'),
              searchQuery: any(named: 'searchQuery'),
              tagIds: any(named: 'tagIds'),
              sortBy: any(named: 'sortBy'),
              ascending: any(named: 'ascending'),
            )).thenAnswer((_) => Stream.value(items));
        when(() => loanRepo.watchActiveLoans())
            .thenAnswer((_) => Stream.value([]));
        when(() => loanRepo.watchAll()).thenAnswer((_) => Stream.value([]));
        when(() => ripRepo.watchRippedMediaItemIds())
            .thenAnswer((_) => Stream.value(<String>{}));

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        Future<void> typed(String text) =>
            tester.enterText(find.byType(SearchBar), text);
        int queriesFor(String q) => verify(() => mediaRepo.watchAll(
              mediaType: any(named: 'mediaType'),
              searchQuery: q,
              tagIds: any(named: 'tagIds'),
              sortBy: any(named: 'sortBy'),
              ascending: any(named: 'ascending'),
            )).callCount;
        void noQueriesFor(String q) => verifyNever(() => mediaRepo.watchAll(
              mediaType: any(named: 'mediaType'),
              searchQuery: q,
              tagIds: any(named: 'tagIds'),
              sortBy: any(named: 'sortBy'),
              ascending: any(named: 'ascending'),
            ));

        await typed('B');
        await tester.pump(const Duration(milliseconds: 100));
        await typed('Blade');
        await tester.pump(const Duration(milliseconds: 100));
        noQueriesFor('B');
        noQueriesFor('Blade');

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        noQueriesFor('B');
        expect(queriesFor('Blade'), 1);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'mobile AppBar lays out without overflowing on a phone-width screen',
      (tester) async {
        _configureMobileViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'mobile AppBar keeps its title visible alongside the actions',
      (tester) async {
        _configureMobileViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        // find.text alone is not enough: an ellipsised title still matches
        // even when the actions have squeezed it down to a few pixels.
        expect(find.text('Library'), findsOneWidget);
        expect(
          tester.getSize(find.text('Library')).width,
          greaterThan(50),
          reason: 'the title must have room to render, not be ellipsised away',
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'mobile AppBar exposes the secondary actions in an overflow menu',
      (tester) async {
        _configureMobileViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();

        expect(find.text('Fetch missing covers'), findsOneWidget);
        expect(find.text('Export collection'), findsOneWidget);
        expect(find.text('Statistics'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'exports with the system save dialog from the overflow menu',
      (tester) async {
        _configureMobileViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);
        final picker = installFakeFilePicker(tester);

        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();

        Future<void> exportAs(String format) async {
          await tester.tap(find.byType(PopupMenuButton<String>));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Export collection'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Export as $format'));
          await tester.pumpAndSettle();
        }

        // The user cancels the save dialog.
        await exportAs('CSV');
        expect(picker.lastSave?.name, endsWith('.csv'));
        expect(find.byType(SnackBar), findsNothing);

        picker.savePath = '/document/42';
        await exportAs('JSON');
        expect(picker.lastSave?.name, endsWith('.json'));
        expect(find.text('Collection exported'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    // Android 14+ lets users scale text to 200%; the AppBar and the grid
    // cards must still fit a 411dp phone.
    for (final scale in const [1.3, 1.6, 2.0]) {
      testWidgets(
        'lays out without overflow at textScale $scale',
        (tester) async {
          _configureMobileViewport(tester);
          _stubEmpty(mediaRepo, loanRepo, ripRepo);
          when(() => mediaRepo.watchByStatus(OwnershipStatus.owned))
              .thenAnswer((_) => Stream.value([
                    _item(
                      id: 'p1',
                      title: 'A Really Rather Long Film Title Indeed',
                    ),
                    _item(id: 'p2', title: 'Short'),
                  ]));

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: _wrap(
                mediaRepo: mediaRepo,
                loanRepo: loanRepo,
                borrowerRepo: borrowerRepo,
                ripRepo: ripRepo,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }

    group('search box', () {
      late ProviderContainer container;

      /// The search box's text.
      String boxText(WidgetTester tester) => tester
          .widget<EditableText>(find.descendant(
            of: find.byType(SearchBar),
            matching: find.byType(EditableText),
          ))
          .controller
          .text;

      Future<void> pump(WidgetTester tester) async {
        _configureDesktopViewport(tester);
        _stubEmpty(mediaRepo, loanRepo, ripRepo);
        SharedPreferences.setMockInitialValues({
          'saved_searches_v1': [
            for (final (name, search) in [
              ('Blades', 'Blade'),
              ('Everything', null),
            ])
              jsonEncode(SavedSearch(
                name: name,
                filter: (
                  mediaType: null,
                  search: search,
                  sortBy: 'title',
                  ascending: true,
                  lentOnly: false,
                  rippedOnly: false,
                  ripStatusFilter: RipStatusFilter.all,
                  minYear: null,
                  maxYear: null,
                  minRating: null,
                  selectedGenres: const <String>{},
                  selectedTags: const <String>{},
                ),
              ).toJson()),
          ],
        });
        await tester.pumpWidget(
          _wrap(
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
          ),
        );
        await tester.pumpAndSettle();
        container = ProviderScope.containerOf(
          tester.element(find.byType(CollectionScreen)),
        );
      }

      Future<void> applySaved(WidgetTester tester, String name) async {
        await tester.tap(find.byIcon(Icons.tune));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(name));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }

      testWidgets('shows the text of an applied saved search', (tester) async {
        await pump(tester);

        await applySaved(tester, 'Blades');

        expect(boxText(tester), 'Blade');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('empties for a saved search without text', (tester) async {
        await pump(tester);
        await tester.enterText(find.byType(SearchBar), 'Matrix');
        await tester.pump(const Duration(seconds: 1));

        await applySaved(tester, 'Everything');

        expect(boxText(tester), isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('typing just before a filter is applied does not undo it',
          (tester) async {
        await pump(tester);
        await tester.enterText(find.byType(SearchBar), 'Matrix');

        // Before the typing pause is over.
        container.read(collectionFilterProvider.notifier).setSearch('Blade');
        await tester.pump(const Duration(seconds: 1));

        expect(container.read(collectionFilterProvider).search, 'Blade');
        expect(boxText(tester), 'Blade');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('keeps what is being typed when another filter changes',
          (tester) async {
        await pump(tester);
        await tester.enterText(find.byType(SearchBar), 'Matrix');

        container.read(collectionFilterProvider.notifier).toggleLentOnly();
        await tester.pump();
        expect(boxText(tester), 'Matrix');

        await tester.pump(const Duration(seconds: 1));
        expect(container.read(collectionFilterProvider).search, 'Matrix');
        expect(boxText(tester), 'Matrix');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    });
  });
}
