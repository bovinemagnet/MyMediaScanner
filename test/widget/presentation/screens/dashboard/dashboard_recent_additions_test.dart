// Recent Additions shows the newest items whatever the library is showing.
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
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/media_item_card.dart';
import 'package:mymediascanner/presentation/screens/dashboard/dashboard_screen.dart';

const _emptyStats = CollectionStatistics(
  totalItems: 0,
  byMediaType: {},
  byYear: {},
  byGenre: {},
  averageRating: null,
  ratedCount: 0,
);

class _MockMediaItemRepository extends Mock implements IMediaItemRepository {}

MediaItem _item(String title, MediaType type, int added) => MediaItem(
      id: title,
      barcode: title,
      barcodeType: 'ean13',
      mediaType: type,
      title: title,
      dateAdded: added,
      dateScanned: added,
      updatedAt: added,
      ownershipStatus: OwnershipStatus.owned,
    );

void main() {
  testWidgets('Recent Additions ignores the library filters and sort order',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _MockMediaItemRepository();
    // Newest first, as the database returns them.
    when(() => repo.watchByStatus(OwnershipStatus.owned))
        .thenAnswer((_) => Stream.value([
              _item('Zodiac', MediaType.film, 3),
              _item('Dune', MediaType.book, 2),
              _item('Alien', MediaType.film, 1),
            ]));
    when(repo.watchInProgress).thenAnswer((_) => Stream.value(const []));

    final container = ProviderContainer(overrides: [
      mediaItemRepositoryProvider.overrideWithValue(repo),
      statisticsProvider.overrideWith((ref) async => _emptyStats),
      topRecommendationsProvider.overrideWithValue(const AsyncValue.data([])),
    ]);
    addTearDown(container.dispose);
    container.read(collectionFilterProvider.notifier)
      ..setMediaType(MediaType.film)
      ..setSort('title', ascending: true);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: DashboardScreen()),
    ));
    await tester.pumpAndSettle();

    expect(
      tester
          .widgetList<MediaItemCard>(find.byType(MediaItemCard))
          .map((card) => card.item.title),
      ['Zodiac', 'Dune', 'Alien'],
    );
  });
}
