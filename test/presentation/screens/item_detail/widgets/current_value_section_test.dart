// Widget tests for CurrentValueSection.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/remote/api/discogs/discogs_api.dart';
import 'package:mymediascanner/data/remote/api/pricecharting/pricecharting_api.dart';
import 'package:mymediascanner/domain/entities/marketplace_price.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/repositories/i_current_value_source.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/usecases/lookup_current_value_usecase.dart';
import 'package:mymediascanner/presentation/providers/metadata_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/screens/item_detail/widgets/current_value_section.dart';

class _MockSource extends Mock implements ICurrentValueSource {}

class _MockRepo extends Mock implements IMediaItemRepository {}

class _MockPriceChartingApi extends Mock implements PriceChartingApi {}

const _game = MediaItem(
  id: 'game-1',
  barcode: '045496830434',
  barcodeType: 'UPC-A',
  mediaType: MediaType.game,
  title: 'Game',
  dateAdded: 1700000000,
  dateScanned: 1700000000,
  updatedAt: 1700000000,
);

MediaItem _music({
  Map<String, dynamic>? meta,
  double? currentValue,
  int? currentValueAsOf,
  double? pricePaid,
}) {
  return MediaItem(
    id: 'item-1',
    barcode: 'b1',
    barcodeType: 'EAN-13',
    mediaType: MediaType.music,
    title: 'Album',
    extraMetadata: meta ?? const {},
    currentValue: currentValue,
    currentValueAsOf: currentValueAsOf,
    pricePaid: pricePaid,
    dateAdded: 1700000000,
    dateScanned: 1700000000,
    updatedAt: 1700000000,
  );
}

Widget _wrap(Widget child, {DiscogsApi? api}) {
  return ProviderScope(
    overrides: [
      discogsApiProvider.overrideWithValue(api),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  group('CurrentValueSection', () {
    testWidgets('shows "Not yet fetched" placeholder when no currentValue',
        (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(
            item: _music(meta: const {'discogs_release_id': 1})),
      ));
      await tester.pumpAndSettle();

      expect(find.text('CURRENT VALUE'), findsOneWidget);
      expect(find.text('Not yet fetched'), findsOneWidget);
    });

    testWidgets('renders formatted currentValue when present', (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(
          item: _music(
            meta: const {'discogs_release_id': 1},
            currentValue: 42.0,
            currentValueAsOf: 1700000000000,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('42'), findsOneWidget);
      expect(find.textContaining('Checked'), findsOneWidget);
    });

    testWidgets(
        'shows unsupported-media notice when item lacks Discogs release id',
        (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(item: _music()),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('currently available for music items'),
          findsOneWidget);
    });

    testWidgets('renders value delta badge when both prices are known',
        (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(
          item: _music(
            meta: const {'discogs_release_id': 1},
            pricePaid: 20.0,
            currentValue: 25.0,
            currentValueAsOf: 1700000000000,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('value-delta-badge')), findsOneWidget);
      expect(find.textContaining('+25.0%'), findsOneWidget);
    });

    testWidgets('omits delta badge when pricePaid is null', (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(
          item: _music(
            meta: const {'discogs_release_id': 1},
            currentValue: 25.0,
            currentValueAsOf: 1700000000000,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('value-delta-badge')), findsNothing);
    });

    testWidgets('shows Settings hint when Discogs is not configured',
        (tester) async {
      await tester.pumpWidget(_wrap(
        CurrentValueSection(
            item: _music(meta: const {'discogs_release_id': 1})),
        // api is null by default in override above
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('Add a Discogs token'), findsOneWidget);
    });

    group('looking up a game', () {
      /// Shows the stored game, as the item screens do, and looks it up.
      ///
      /// With [leaveFirst] the section is gone before the answer arrives.
      Future<void> lookUp(
        WidgetTester tester,
        double? value, {
        bool leaveFirst = false,
      }) async {
        final shown = ValueNotifier(true);
        addTearDown(shown.dispose);
        registerFallbackValue(_game);
        var stored = _game;
        final repo = _MockRepo();
        when(() => repo.getById('game-1')).thenAnswer((_) async => stored);
        when(() => repo.update(any())).thenAnswer((i) async {
          stored = i.positionalArguments.first as MediaItem;
        });
        final source = _MockSource();
        when(() => source.supportsPriceCharting).thenReturn(true);
        when(() => source.lookupGamePrice(
              productId: any(named: 'productId'),
              barcode: any(named: 'barcode'),
              fetchedAt: any(named: 'fetchedAt'),
            )).thenAnswer((_) async {
          await Future<void>.delayed(const Duration(seconds: 1));
          return value == null
              ? null
              : MarketplacePrice(
                  value: value,
                  currency: 'USD',
                  numForSale: 0,
                  source: 'pricecharting',
                  fetchedAt: 1700000000000,
                );
        });

        await tester.pumpWidget(ProviderScope(
          overrides: [
            discogsApiProvider.overrideWithValue(null),
            priceChartingApiProvider
                .overrideWithValue(_MockPriceChartingApi()),
            mediaItemRepositoryProvider.overrideWithValue(repo),
            lookupCurrentValueUseCaseProvider.overrideWithValue(
                LookupCurrentValueUseCase(source: source, repository: repo)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: shown,
                builder: (_, isShown, _) => !isShown
                    ? const SizedBox()
                    : Consumer(builder: (_, ref, _) {
                        final item =
                            ref.watch(mediaItemProvider('game-1')).value;
                        return item == null
                            ? const SizedBox()
                            : CurrentValueSection(item: item);
                      }),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.text('Not yet fetched'), findsOneWidget);

        await tester.tap(find.text('Look up'));
        await tester.pump();
        shown.value = !leaveFirst;
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        shown.value = true;
        await tester.pumpAndSettle();
      }

      testWidgets('shows the new price and where it is from', (tester) async {
        await lookUp(tester, 429.95);

        expect(find.text(r'$429.95'), findsOneWidget);
        expect(find.text('Price from PriceCharting, in US dollars.'),
            findsOneWidget);
        expect(find.textContaining('Discogs'), findsNothing);
      });

      testWidgets('shows the new price on returning to the page',
          (tester) async {
        await lookUp(tester, 429.95, leaveFirst: true);

        expect(find.text(r'$429.95'), findsOneWidget);
      });

      testWidgets('suggests checking the token when there is no price',
          (tester) async {
        await lookUp(tester, null);

        expect(find.textContaining('No price found on PriceCharting'),
            findsOneWidget);
        expect(find.textContaining('token'), findsOneWidget);
      });
    });
  });
}
