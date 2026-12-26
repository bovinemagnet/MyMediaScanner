// Widget tests for ItemDetailScreen.
//
// Complements the purchase-info and purchase-info-persistence tests that
// already live in this directory.  These tests cover:
//   1. Basic smoke test — title, subtitle and cover area render.
//   2. Star-rating edit writes through the repository.
//   3. Delete button shows a confirmation dialog; confirming calls softDelete.
//   4. Source-API badge renders when sourceApis is populated (provenance feature).
//
// Lending flow (test 4 from the spec) is skipped — the BorrowerPickerDialog
// pulls BorrowerRepositoryImpl through several provider layers that require a
// live Drift DAO; isolating them without refactoring production code is
// disproportionate for a widget test.  The flow is covered by the integration
// tests in integration_test/.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/domain/entities/borrower.dart';
import 'package:mymediascanner/domain/entities/loan.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_borrower_repository.dart';
import 'package:mymediascanner/domain/repositories/i_loan_repository.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/repositories/i_tag_repository.dart';
import 'package:mymediascanner/presentation/providers/metadata_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/item_detail/item_detail_screen.dart';

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

class MockLoanRepository extends Mock implements ILoanRepository {}

class MockBorrowerRepository extends Mock implements IBorrowerRepository {}

class MockRipLibraryRepository extends Mock implements IRipLibraryRepository {}

class MockTagRepository extends Mock implements ITagRepository {}

class MockMetadataRepository extends Mock implements IMetadataRepository {}

class _LostAccess extends RipLibraryAccessNotifier {
  @override
  Future<RipLibraryAccess> build() async => RipLibraryAccess.missing;
}

class _FakeAnalysis extends QualityAnalysisNotifier {
  final analysed = <String>[];

  @override
  Future<void> analyse(
    String ripAlbumId, {
    FlacDecoder? decoderOverride,
  }) async =>
      analysed.add(ripAlbumId);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const _kItemId = 'detail-item-1';

const _baseItem = MediaItem(
  id: _kItemId,
  barcode: '5055201813916',
  barcodeType: 'ean13',
  mediaType: MediaType.film,
  title: 'Blade Runner 2049',
  subtitle: 'Director\'s Cut',
  dateAdded: 0,
  dateScanned: 0,
  updatedAt: 0,
);

/// Creates a router that hosts [ItemDetailScreen] at `/collection/item/:id`
/// with a collection route so that delete can navigate back.
GoRouter _router(String itemId) => GoRouter(
      initialLocation: '/collection/item/$itemId',
      routes: [
        GoRoute(
          path: '/collection',
          builder: (_, _) => const Scaffold(body: Text('collection')),
          routes: [
            GoRoute(
              path: 'item/:id',
              builder: (_, state) =>
                  ItemDetailScreen(itemId: state.pathParameters['id']!),
              routes: [
                GoRoute(
                  path: 'edit',
                  builder: (_, _) => const Scaffold(body: Text('edit')),
                ),
              ],
            ),
          ],
        ),
      ],
    );

Widget _wrap({
  required MediaItem item,
  required IMediaItemRepository mediaRepo,
  required ILoanRepository loanRepo,
  required IBorrowerRepository borrowerRepo,
  required IRipLibraryRepository ripRepo,
  required ITagRepository tagRepo,
  IMetadataRepository? metadataRepo,
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: [
      mediaItemRepositoryProvider.overrideWithValue(mediaRepo),
      loanRepositoryProvider.overrideWithValue(loanRepo),
      borrowerRepositoryProvider.overrideWithValue(borrowerRepo),
      ripLibraryRepositoryProvider.overrideWithValue(ripRepo),
      tagRepositoryProvider.overrideWithValue(tagRepo),
      if (metadataRepo != null)
        metadataRepositoryProvider.overrideWithValue(metadataRepo),
      // Seed the item directly so tests do not depend on repository.getById
      // being called at build time.
      mediaItemProvider(item.id).overrideWith((_) async => item),
      ...overrides,
    ],
    child: MaterialApp.router(routerConfig: _router(item.id)),
  );
}

void _stubLendingProviders(
  MockLoanRepository loanRepo,
  MockBorrowerRepository borrowerRepo,
) {
  when(() => loanRepo.watchActiveLoanForItem(any()))
      .thenAnswer((_) => Stream.value(null));
  when(() => loanRepo.watchLoansForItem(any()))
      .thenAnswer((_) => Stream.value(<Loan>[]));
  when(() => borrowerRepo.watchAll())
      .thenAnswer((_) => Stream.value(<Borrower>[]));
}

void _stubNoRip(MockRipLibraryRepository ripRepo) {
  when(() => ripRepo.watchByMediaItemId(any()))
      .thenAnswer((_) => Stream.value(null));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  setUpAll(() {
    registerFallbackValue(_baseItem);
    registerFallbackValue(
      const Loan(
        id: 'l1',
        mediaItemId: _kItemId,
        borrowerId: 'b1',
        lentAt: 0,
        updatedAt: 0,
      ),
    );
    registerFallbackValue(
      const Borrower(id: 'b1', name: 'Alice', updatedAt: 0),
    );
  });

  group('ItemDetailScreen', () {
    late MockMediaItemRepository mediaRepo;
    late MockLoanRepository loanRepo;
    late MockBorrowerRepository borrowerRepo;
    late MockRipLibraryRepository ripRepo;
    late MockTagRepository tagRepo;

    setUp(() {
      mediaRepo = MockMediaItemRepository();
      loanRepo = MockLoanRepository();
      borrowerRepo = MockBorrowerRepository();
      ripRepo = MockRipLibraryRepository();
      tagRepo = MockTagRepository();
      // TagChips watches allTagsProvider and tagIdsForItemProvider; stub
      // both to return empty so the widget renders without hitting the DB.
      when(() => tagRepo.watchAll()).thenAnswer((_) => Stream.value([]));
      when(() => tagRepo.getTagIdsForMediaItem(any()))
          .thenAnswer((_) async => <String>[]);
    });

    // -----------------------------------------------------------------------
    // 1. Smoke test
    // -----------------------------------------------------------------------
    testWidgets(
      'renders title, subtitle and cover area',
      (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);

        await tester.pumpWidget(
          _wrap(
            item: _baseItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
          ),
        );
        await tester.pumpAndSettle();

        // Title appears both in the AppBar and in the body.
        expect(find.text('Blade Runner 2049'), findsWidgets);
        // Subtitle appears once in the body.
        expect(find.text("Director's Cut"), findsOneWidget);
        // Cover area — no URL supplied so the placeholder icon renders.
        expect(find.byIcon(Icons.image_not_supported), findsOneWidget);
      },
    );

    testWidgets(
      'Check Quality leaves an album that is out of reach alone (#170)',
      (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        when(() => ripRepo.watchByMediaItemId(any()))
            .thenAnswer((_) => Stream.value(const RipAlbum(
                  id: 'rip-1',
                  libraryPath: 'Artist/Album',
                  trackCount: 1,
                  totalSizeBytes: 1,
                  lastScannedAt: 1,
                  updatedAt: 1,
                )));
        final analysis = _FakeAnalysis();

        await tester.pumpWidget(
          _wrap(
            item: _baseItem.copyWith(mediaType: MediaType.music),
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
            overrides: [
              ripLibraryAccessProvider.overrideWith(_LostAccess.new),
              qualityAnalysisNotifierProvider.overrideWith(() => analysis),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Check Quality'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Check Quality'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Still can’t open the rip library folder'),
            findsOneWidget);
        expect(analysis.analysed, isEmpty);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    // -----------------------------------------------------------------------
    // 2. Star-rating edit writes through the repository
    // -----------------------------------------------------------------------
    testWidgets(
      'star rating edit saves through the repository',
      (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);

        // UpdateRatingUseCase calls getById then update.
        when(() => mediaRepo.getById(_kItemId))
            .thenAnswer((_) async => _baseItem);
        when(() => mediaRepo.update(any())).thenAnswer((_) async {});

        await tester.pumpWidget(
          _wrap(
            item: _baseItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
          ),
        );
        await tester.pumpAndSettle();

        // The star rating widget renders five GestureDetector-wrapped Icons.
        // We locate the star border icons (unrated stars) and tap the third
        // one (index 2) to set a rating of 3.0.
        //
        // The ItemDetailScreen body is a SingleChildScrollView so the widget
        // may be outside the visible area; ensureVisible scrolls it into view.
        //
        // stars_border icons: initial rating is 0 so all five are star_border.
        final allStarBorders = find.byIcon(Icons.star_border);
        await tester.ensureVisible(allStarBorders.at(2));
        await tester.tap(allStarBorders.at(2));
        await tester.pumpAndSettle();

        final captured =
            verify(() => mediaRepo.update(captureAny())).captured.single
                as MediaItem;
        expect(captured.id, _kItemId);
        expect(captured.userRating, 3.0);
      },
    );

    // -----------------------------------------------------------------------
    // 3. Delete button → confirmation dialog → softDelete
    // -----------------------------------------------------------------------
    testWidgets(
      'delete button shows a confirmation dialog and calls softDelete when confirmed',
      (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);
        when(() => mediaRepo.softDelete(_kItemId)).thenAnswer((_) async {});

        await tester.pumpWidget(
          _wrap(
            item: _baseItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
          ),
        );
        await tester.pumpAndSettle();

        // Tap the delete icon in the AppBar.
        await tester.tap(find.byIcon(Icons.delete_outline));
        await tester.pumpAndSettle();

        // Dialog should now be visible.
        expect(find.text('Delete item?'), findsOneWidget);

        // Confirm deletion.
        await tester.tap(find.text('Delete').last);
        await tester.pumpAndSettle();

        verify(() => mediaRepo.softDelete(_kItemId)).called(1);
      },
    );

    // -----------------------------------------------------------------------
    // Refresh metadata says whether anything was found (#195)
    // -----------------------------------------------------------------------
    for (final (name, scanResult, message) in [
      (
        'a match',
        const ScanResult.single(
          metadata: MetadataResult(
            barcode: '5055201813916',
            barcodeType: 'ean13',
            title: 'Blade Runner 2049',
          ),
          isDuplicate: true,
        ),
        'Metadata refreshed',
      ),
      (
        'no match',
        const ScanResult.notFound(
          barcode: '5055201813916',
          barcodeType: 'ean13',
        ),
        'No matching metadata found',
      ),
    ]) {
      testWidgets('refreshing with $name says "$message"', (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);
        final metadataRepo = MockMetadataRepository();
        when(() => metadataRepo.lookupBarcode(
              any(),
              typeHint: MediaType.film,
            )).thenAnswer((_) async => scanResult);
        when(() => mediaRepo.update(any())).thenAnswer((_) async {});

        await tester.pumpWidget(
          _wrap(
            item: _baseItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
            metadataRepo: metadataRepo,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Refresh metadata'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.text(message), findsOneWidget);
      });
    }

    // -----------------------------------------------------------------------
    // 4. Lend button / loan creation — exercised elsewhere
    //
    // Covered by test/widget/presentation/screens/item_detail/widgets/
    // borrower_picker_dialog_test.dart, which mocks the loan/borrower repos
    // and verifies: listing borrowers, tap-to-create-loan dismissing the
    // dialog and calling loanRepo.createLoan, and the "Add new borrower"
    // button opening the form.  Driving the flow from this screen's Lend
    // button would require live Drift DAOs, so the picker is tested in
    // isolation.
    // -----------------------------------------------------------------------

    // -----------------------------------------------------------------------
    // 5. Source-API badge renders when sourceApis is populated
    // -----------------------------------------------------------------------
    testWidgets(
      'renders source badge when sourceApis is present',
      (tester) async {
        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);

        const musicItem = MediaItem(
          id: _kItemId,
          barcode: '0602527522609',
          barcodeType: 'ean13',
          mediaType: MediaType.music,
          title: 'OK Computer',
          dateAdded: 0,
          dateScanned: 0,
          updatedAt: 0,
          sourceApis: ['MusicBrainz'],
        );

        await tester.pumpWidget(
          _wrap(
            item: musicItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('MusicBrainz'), findsOneWidget);
      },
    );

    // -----------------------------------------------------------------------
    // AppBar crowding on a phone-width screen
    // -----------------------------------------------------------------------

    testWidgets(
      'AppBar title keeps its width on a phone when the item has no cover',
      (tester) async {
        // A cover-less item shows the extra "Fetch cover art" action, which
        // is the worst case: five IconButtons plus the back button leave the
        // title barely any room on a 411dp phone.
        tester.view.physicalSize = const Size(411, 798);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        _stubLendingProviders(loanRepo, borrowerRepo);
        _stubNoRip(ripRepo);

        await tester.pumpWidget(
          _wrap(
            item: _baseItem,
            mediaRepo: mediaRepo,
            loanRepo: loanRepo,
            borrowerRepo: borrowerRepo,
            ripRepo: ripRepo,
            tagRepo: tagRepo,
          ),
        );
        await tester.pumpAndSettle();

        final titleFinder = find.descendant(
          of: find.byType(AppBar),
          matching: find.text(_baseItem.title),
        );
        expect(titleFinder, findsOneWidget);
        expect(
          tester.getSize(titleFinder).width,
          greaterThan(150),
          reason: 'the actions must not squeeze the title off the toolbar',
        );
        expect(tester.takeException(), isNull);
      },
    );

    // Android 14+ lets users scale text to 200%. At that size the purchase
    // and location sections overflowed their rows.
    for (final scale in const [1.3, 1.6, 2.0]) {
      testWidgets(
        'lays out without overflow at textScale $scale',
        (tester) async {
          tester.view.physicalSize = const Size(411, 798);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          _stubLendingProviders(loanRepo, borrowerRepo);
          _stubNoRip(ripRepo);

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: _wrap(
                item: _baseItem,
                mediaRepo: mediaRepo,
                loanRepo: loanRepo,
                borrowerRepo: borrowerRepo,
                ripRepo: ripRepo,
                tagRepo: tagRepo,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
