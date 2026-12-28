// Tests that refreshing an item's metadata puts it in its series, which is
// how items saved before collections were recorded join one (#205).
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/domain/repositories/i_metadata_repository.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/series_provider.dart';

class _MockMetadataRepository extends Mock implements IMetadataRepository {}

void main() {
  test('refreshing a saved film adds it to its collection', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final metadata = _MockMetadataRepository();
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      metadataRepositoryProvider.overrideWithValue(metadata),
    ]);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    when(() => metadata.lookupBarcode('123', typeHint: MediaType.film))
        .thenAnswer(
      (_) async => const ScanResult.single(
        metadata: MetadataResult(
          barcode: '123',
          barcodeType: 'ean13',
          title: 'The Matrix Reloaded',
          seriesExternalId: 'tmdb:2344',
          seriesName: 'The Matrix Collection',
          seriesPosition: 2,
          seriesTotalCount: 4,
        ),
        isDuplicate: true,
      ),
    );
    const item = MediaItem(
      id: 'i1',
      barcode: '123',
      barcodeType: 'ean13',
      mediaType: MediaType.film,
      title: 'The Matrix Reloaded',
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );
    await container.read(mediaItemRepositoryProvider).save(item);

    await container.read(refreshMetadataUseCaseProvider).execute(item);

    final entry = (await container
            .read(seriesRepositoryProvider)
            .watchAllWithCounts()
            .first)
        .single;
    expect(entry.series.name, 'The Matrix Collection');
    expect(entry.ownedCount, 1);
    expect(entry.totalCount, 4);
    final saved =
        await container.read(mediaItemRepositoryProvider).getById('i1');
    expect(saved!.seriesId, entry.series.id);
    expect(saved.seriesPosition, 2);
  });
}
