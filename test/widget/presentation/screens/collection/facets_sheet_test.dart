// Widget tests for the collection facets sheet.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/tag_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/facets_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

MediaItem _item(String id, MediaType type, List<String> genres) => MediaItem(
      id: id,
      barcode: '123$id',
      barcodeType: 'ean13',
      mediaType: type,
      title: 'Item $id',
      genres: genres,
      dateAdded: 1,
      dateScanned: 1,
      updatedAt: 1,
      ownershipStatus: OwnershipStatus.owned,
    );

void main() {
  late MockMediaItemRepository repo;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = MockMediaItemRepository();
    when(() => repo.watchByStatus(OwnershipStatus.owned)).thenAnswer(
      (_) => Stream.value([
        _item('1', MediaType.film, ['Drama']),
        _item('2', MediaType.film, ['Comedy']),
        _item('3', MediaType.music, ['Jazz']),
      ]),
    );
    container = ProviderContainer(overrides: [
      mediaItemRepositoryProvider.overrideWithValue(repo),
      tagNamesByMediaItemIdProvider.overrideWith((_) => Stream.value({
            '1': ['Signed', 'gift'],
            '3': ['Boxed'],
            'wishlist-item': ['Someday'],
          })),
    ]);
    addTearDown(container.dispose);
  });

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFacetsSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('choosing a genre keeps the other genres on offer',
      (tester) async {
    await openSheet(tester);
    expect(find.widgetWithText(FilterChip, 'Comedy'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Drama'));
    await tester.pumpAndSettle();

    expect(container.read(collectionFilterProvider).selectedGenres, {'Drama'});
    expect(find.widgetWithText(FilterChip, 'Comedy'), findsOneWidget);
  });

  testWidgets('a year range does not hide genres outside it', (tester) async {
    container
        .read(collectionFilterProvider.notifier)
        .setYearRange(minYear: 2000, maxYear: 2010);
    await openSheet(tester);

    // None of the items has a year, so the filtered collection is empty.
    expect(find.widgetWithText(FilterChip, 'Drama'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Comedy'), findsOneWidget);
  });

  testWidgets('genres follow the media type filter', (tester) async {
    container
        .read(collectionFilterProvider.notifier)
        .setMediaType(MediaType.music);
    await openSheet(tester);

    expect(find.widgetWithText(FilterChip, 'Jazz'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Drama'), findsNothing);
  });

  testWidgets('a selected genre stays visible when no item has it',
      (tester) async {
    container
        .read(collectionFilterProvider.notifier)
        .setSelectedGenres({'Western'});
    await openSheet(tester);

    expect(find.widgetWithText(FilterChip, 'Western'), findsOneWidget);
  });

  testWidgets('offers the tags on owned items, ignoring case when sorting',
      (tester) async {
    await openSheet(tester);

    double left(String tag) =>
        tester.getTopLeft(find.widgetWithText(FilterChip, tag)).dx;
    expect(left('Boxed'), lessThan(left('gift')));
    expect(left('gift'), lessThan(left('Signed')));
    expect(find.widgetWithText(FilterChip, 'Someday'), findsNothing);
  });

  testWidgets('choosing a tag filters by it and keeps the others on offer',
      (tester) async {
    await openSheet(tester);

    await tester.tap(find.widgetWithText(FilterChip, 'Signed'));
    await tester.pumpAndSettle();

    expect(container.read(collectionFilterProvider).selectedTags, {'Signed'});
    expect(find.widgetWithText(FilterChip, 'Boxed'), findsOneWidget);
  });

  testWidgets('tags follow the media type filter', (tester) async {
    container
        .read(collectionFilterProvider.notifier)
        .setMediaType(MediaType.music);
    await openSheet(tester);

    expect(find.widgetWithText(FilterChip, 'Boxed'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Signed'), findsNothing);
  });

  testWidgets('a selected tag stays visible when no item has it',
      (tester) async {
    container.read(collectionFilterProvider.notifier).toggleTag('Sold');
    await openSheet(tester);

    expect(find.widgetWithText(FilterChip, 'Sold'), findsOneWidget);
  });

  testWidgets('Clear facets empties the year boxes', (tester) async {
    await openSheet(tester);
    final from = find.widgetWithText(TextFormField, 'From year');
    final to = find.widgetWithText(TextFormField, 'To year');
    await tester.enterText(from, '1990');
    await tester.enterText(to, '1999');
    await tester.pump();
    expect(container.read(collectionFilterProvider).minYear, 1990);
    expect(container.read(collectionFilterProvider).maxYear, 1999);

    await tester.ensureVisible(find.text('Clear facets'));
    await tester.tap(find.text('Clear facets'));
    await tester.pumpAndSettle();

    expect(container.read(collectionFilterProvider).minYear, isNull);
    expect(container.read(collectionFilterProvider).maxYear, isNull);
    expect(find.text('1990'), findsNothing);
    expect(find.text('1999'), findsNothing);

    // The emptied boxes still work.
    await tester.enterText(from, '2001');
    await tester.pump();
    expect(container.read(collectionFilterProvider).minYear, 2001);
    expect(container.read(collectionFilterProvider).maxYear, isNull);
  });
}
