import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_tag_repository.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/screens/export/static_export_screen.dart';

import '../../../../_fakes/fake_file_picker.dart';

class _MockTagRepository extends Mock implements ITagRepository {}

class _MockMediaItemRepository extends Mock implements IMediaItemRepository {}

/// Phones refuse to let the app write into most folders, so they save the
/// site as one zip file with the system's save dialog.
void main() {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const phones = TargetPlatformVariant(
      {TargetPlatform.android, TargetPlatform.iOS});
  const item = MediaItem(
    id: 'a',
    barcode: '1',
    barcodeType: 'EAN13',
    mediaType: MediaType.film,
    title: 'Alien',
    dateAdded: 0,
    dateScanned: 0,
    updatedAt: 0,
  );

  /// Exports with [library] in the database. With [before] given, a hidden
  /// screen, such as Home, last saw the library holding that instead.
  Future<void> pumpAndExport(WidgetTester tester, String button,
      {List<MediaItem> library = const [item],
      List<MediaItem>? before}) async {
    final home = Directory.systemTemp.createTempSync('mms_export_screen_');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider, (_) async => home.path);
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      home.deleteSync(recursive: true);
    });
    final tags = _MockTagRepository();
    when(tags.getTagNamesByMediaItemId).thenAnswer((_) async => {});
    final changes = StreamController<List<MediaItem>>.broadcast();
    addTearDown(changes.close);
    var current = before ?? library;
    final items = _MockMediaItemRepository();
    when(() => items.watchByStatus(OwnershipStatus.owned))
        .thenAnswer((_) => Stream.multi((listener) {
              listener.add(current);
              final changed = changes.stream.listen(listener.add);
              listener.onCancel = changed.cancel;
            }));
    Widget app({required bool homeVisible}) => ProviderScope(
          overrides: [
            mediaItemRepositoryProvider.overrideWithValue(items),
            tagRepositoryProvider.overrideWithValue(tags),
          ],
          child: MaterialApp(
            home: Column(children: [
              if (before != null)
                TickerMode(
                  enabled: homeVisible,
                  child: Consumer(builder: (_, ref, _) {
                    ref.watch(ownedItemsProvider);
                    return const SizedBox.shrink();
                  }),
                ),
              const Expanded(child: StaticExportScreen()),
            ]),
          ),
        );
    await tester.pumpWidget(app(homeVisible: true));
    await tester.pump();
    await tester.pumpWidget(app(homeVisible: false));
    changes.add(current = library);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text(button));
      await tester.pump();
      for (var i = 0;
          i < 300 && find.text('Exporting…').evaluate().isNotEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    expect(find.text('Exporting…'), findsNothing);
  }

  testWidgets('a phone saves the site as a zip file', (tester) async {
    final picker = installFakeFilePicker(tester)..savePath = '/document/42';
    await pumpAndExport(tester, 'Export as a zip file');

    expect(picker.lastSave?.name,
        matches(r'^mymediascanner_export_\d+\.zip$'));
    final zip = ZipDecoder().decodeBytes(picker.lastSave!.bytes!);
    expect(zip.files.map((f) => f.name),
        unorderedEquals(['index.html', 'items/a.html']));
    expect(find.text('Export complete'), findsOneWidget);
    // Android has nothing to open a page inside a zip file with.
    expect(find.text('Open index.html'), findsNothing);
  }, variant: phones);

  testWidgets('exports the library as it is now, not as Home last saw it',
      (tester) async {
    final picker = installFakeFilePicker(tester)..savePath = '/document/42';
    await pumpAndExport(tester, 'Export as a zip file', before: [
      item.copyWith(id: 'deleted', title: 'Deleted since'),
    ]);

    final zip = ZipDecoder().decodeBytes(picker.lastSave!.bytes!);
    expect(zip.files.map((f) => f.name),
        unorderedEquals(['index.html', 'items/a.html']));
  }, variant: phones);

  testWidgets('says nothing when the save dialog is cancelled on a phone',
      (tester) async {
    final picker = installFakeFilePicker(tester);
    await pumpAndExport(tester, 'Export as a zip file');

    expect(picker.lastSave, isNotNull);
    expect(find.text('Export complete'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  }, variant: phones);

  testWidgets('a desktop writes the site into the chosen folder',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('mms_export_folder_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final picker = installFakeFilePicker(tester)..directoryPath = folder.path;
    await pumpAndExport(tester, 'Choose folder and export');

    expect(picker.lastSave, isNull);
    expect(File('${folder.path}/index.html').existsSync(), isTrue);
    expect(find.text('Open index.html'), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());
}
