// Tests for the CSV, JSON and valuation report exports.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/presentation/providers/collection_provider.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/statistics_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/statistics_screen.dart';

import '../../../../_fakes/fake_file_picker.dart';

class _MockMediaItemRepository extends Mock implements IMediaItemRepository {}

class _FakeInsights extends DebouncedInsightsNotifier {
  @override
  Future<InsightsData> build() async => const InsightsData(
        totalItems: 1,
        byMediaType: {MediaType.film: 1},
        byYear: {},
        byGenre: {},
        averageRating: null,
        ratedCount: 0,
        monthlyGrowth: {},
        activeLoansCount: 0,
        overdueCount: 0,
        totalLoansAllTime: 0,
        topBorrowers: {},
        mostBorrowedItems: {},
        totalRipAlbums: 0,
        matchedRipAlbums: 0,
        unmatchedRipAlbums: 0,
        totalRipSizeBytes: 0,
        musicItemsWithRips: 0,
        totalMusicItems: 0,
        totalValue: 12.5,
        topValueItems: [
          (
            id: 'a',
            title: 'Amélie',
            mediaType: MediaType.film,
            pricePaid: 12.5
          ),
        ],
        valueByMediaType: {MediaType.film: 12.5},
      );
}

class _FailingFilePicker extends FakeFilePicker {
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async =>
      throw PlatformException(code: 'disk full');
}

/// Phones keep the app's own documents folder out of the user's sight, so
/// they save exports with the system's save dialog instead.
void main() {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const phones = TargetPlatformVariant(
      {TargetPlatform.android, TargetPlatform.iOS});
  const collection = Key('collection-export-actions');
  const valuation = Key('valuation-report-actions');
  const exports = [
    (card: collection, button: 'Export CSV',
        name: r'my_media_collection_\d+\.csv'),
    (card: collection, button: 'Export JSON',
        name: r'my_media_collection_\d+\.json'),
    (card: valuation, button: 'Export CSV',
        name: r'valuation_report_\d+\.csv'),
    (card: valuation, button: 'Export HTML',
        name: r'valuation_report_\d+\.html'),
  ];
  const item = MediaItem(
    id: 'a',
    barcode: '1',
    barcodeType: 'EAN13',
    mediaType: MediaType.film,
    title: 'Amélie',
    pricePaid: 12.5,
    dateAdded: 0,
    dateScanned: 0,
    updatedAt: 0,
  );
  late Directory documents;

  setUp(() =>
      documents = Directory.systemTemp.createTempSync('mms_exports_'));
  tearDown(() => documents.deleteSync(recursive: true));

  Finder buttonOf(({Key card, String button, String name}) export) =>
      find.descendant(
        of: find.byKey(export.card),
        matching: find.ancestor(
          of: find.text(export.button),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).enabled;

  Future<void> pumpAndExport(WidgetTester tester,
      ({Key card, String button, String name}) export) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider, (_) async => documents.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null));
    final repository = _MockMediaItemRepository();
    when(repository.watchAll).thenAnswer((_) => Stream.value([item]));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        insightsProvider.overrideWith(_FakeInsights.new),
        collectionProvider.overrideWith((_) => Stream.value(const [])),
        ownedItemsProvider.overrideWith((_) => Stream.value([item])),
        mediaItemRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MaterialApp(home: StatisticsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(buttonOf(export));
      await tester.pump();
      for (var i = 0; i < 300 && !enabled(tester, buttonOf(export)); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(enabled(tester, buttonOf(export)), isTrue);
  }

  for (final export in exports) {
    final kind = export.card == collection ? 'collection' : 'valuation';
    final label = '$kind: ${export.button}';
    final done =
        export.card == collection ? 'Collection exported' : 'Report saved';

    testWidgets('$label on a phone saves with the system dialog',
        (tester) async {
      final picker = installFakeFilePicker(tester)..savePath = '/document/42';
      await pumpAndExport(tester, export);

      expect(picker.lastSave?.name, matches('^${export.name}\$'));
      expect(utf8.decode(picker.lastSave!.bytes!), contains('Amélie'));
      expect(find.text(done), findsOneWidget);
      expect(documents.listSync(), isEmpty);
    }, variant: phones);

    testWidgets('$label on a phone says nothing when cancelled',
        (tester) async {
      final picker = installFakeFilePicker(tester);
      await pumpAndExport(tester, export);

      expect(picker.lastSave, isNotNull);
      expect(find.text(done), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('Saved to'), findsNothing);
    }, variant: phones);

    testWidgets('$label on a phone reports a failed save', (tester) async {
      installFakeFilePicker(tester);
      FilePicker.platform = _FailingFilePicker();
      await pumpAndExport(tester, export);

      expect(find.textContaining('disk full'), findsOneWidget);
      expect(find.text(done), findsNothing);
    }, variant: phones);

    testWidgets('$label on a computer writes to the documents folder',
        (tester) async {
      await pumpAndExport(tester, export);

      final file = documents.listSync().single as File;
      expect(file.path, matches('/${export.name}\$'));
      expect(file.readAsStringSync(), contains('Amélie'));
      expect(find.textContaining(' to ${file.path}'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
