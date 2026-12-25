// Widget tests for CollectionDetailPanel.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/domain/repositories/i_tag_repository.dart';
import 'package:mymediascanner/presentation/providers/metadata_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/screens/collection/collection_detail_panel.dart';

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

class MockMetadataRepository extends Mock implements IMetadataRepository {}

class MockTagRepository extends Mock implements ITagRepository {}

const _item = MediaItem(
  id: 'i1',
  barcode: '5055201813916',
  barcodeType: 'ean13',
  mediaType: MediaType.film,
  title: 'Blade Runner 2049',
  dateAdded: 0,
  dateScanned: 0,
  updatedAt: 0,
);

void main() {
  testWidgets('refreshing says when nothing was found', (tester) async {
    final metadataRepo = MockMetadataRepository();
    when(() => metadataRepo.lookupBarcode(
          any(),
          typeHint: MediaType.film,
        )).thenAnswer((_) async => const ScanResult.notFound(
          barcode: '5055201813916',
          barcodeType: 'ean13',
        ));
    final tagRepo = MockTagRepository();
    when(() => tagRepo.watchAll()).thenAnswer((_) => Stream.value([]));
    when(() => tagRepo.getTagIdsForMediaItem(any()))
        .thenAnswer((_) async => <String>[]);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        mediaItemRepositoryProvider
            .overrideWithValue(MockMediaItemRepository()),
        metadataRepositoryProvider.overrideWithValue(metadataRepo),
        tagRepositoryProvider.overrideWithValue(tagRepo),
        mediaItemProvider(_item.id).overrideWith((_) async => _item),
      ],
      child: const MaterialApp(
        home: Scaffold(body: CollectionDetailPanel(itemId: 'i1')),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Refresh metadata'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('No matching metadata found'), findsOneWidget);
  });
}
