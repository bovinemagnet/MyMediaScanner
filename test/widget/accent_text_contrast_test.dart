/// Accent text and icons can be read on every screen.
///
/// Runs the whole app with sample data. Light Popcorn and Kinetic have the
/// faintest accents, and between them both layouts the themes use; whether the
/// colours themselves suit every theme is for `readable_colours_test.dart`.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/app.dart';
import 'package:mymediascanner/app/router.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration_test/helpers/mock_secure_storage.dart';
import '../../integration_test/helpers/seed_data.dart';
import '../helpers/app_fonts.dart';
import '../helpers/contrast.dart';

class _NoKeys extends ApiKeysNotifier {
  @override
  Future<Map<String, String?>> build() async => {};
}

class _NoServer extends PostgresConfigNotifier {
  @override
  Future<PostgresConfig?> build() async => null;
}

/// The text and icons on screen painted in the theme's accent that are too
/// faint, with how faint they are.
Map<String, String> _faintAccents(WidgetTester tester) {
  final faint = <String, String>{};
  for (final element in find.byType(RichText).evaluate()) {
    final text = (element.renderObject! as RenderParagraph).text;
    final accent = Theme.of(element).colorScheme.primary;
    // A fainter tint of it is decoration.
    if (text.style?.color != accent) continue;

    final icon = element.findAncestorWidgetOfExactType<Icon>();
    final large = icon != null || (text.style?.fontSize ?? 14) >= 24;
    final behind = paintedBehind(element);
    final measured = contrast(accent, behind);
    if (measured < (large ? 3 : 4.5)) {
      faint['${icon?.icon ?? text.toPlainText()}'] =
          measured.toStringAsFixed(1);
    }
  }
  return faint;
}

void main() {
  setUpAll(loadAppFonts);

  for (final family in [ThemeFamily.popcorn, ThemeFamily.kinetic]) {
    for (final (platform, size) in [
      (TargetPlatform.macOS, const Size(1500, 4000)),
      (TargetPlatform.android, const Size(420, 4000)),
    ]) {
      testWidgets('light ${family.name}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        late final AppDatabase db;
        late final String item, shelf;
        await tester.runAsync(() async {
          db = AppDatabase.forTesting(NativeDatabase.memory());
          final items = await seedMediaItems(db);
          item = items.first;
          await (db.update(db.mediaItemsTable)
                ..where((row) => row.id.equals(item)))
              .write(const MediaItemsTableCompanion(userRating: Value(4)));
          shelf = (await seedShelves(db)).first;
          final album = await seedRipAlbum(db, mediaItemId: items[2]);
          await seedPlaylist(db, name: 'Mix', ripAlbumId: album);
        });

        router.go('/');
        await tester.pumpWidget(ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            secureStorageProvider.overrideWithValue(createMockSecureStorage()),
            apiKeysProvider.overrideWith(_NoKeys.new),
            postgresConfigProvider.overrideWith(_NoServer.new),
          ],
          child: const App(),
        ));
        final choice =
            ProviderScope.containerOf(tester.element(find.byType(App)))
                .read(themeChoiceProvider.notifier);
        await choice.setFamily(family);
        await choice.setBrightness(ThemeBrightness.light);

        final faint = <String, Map<String, String>>{};
        // Each with something it shows once it has loaded.
        for (final MapEntry(key: route, value: landmark) in {
          '/': 'Abbey Road',
          '/collection': 'Abbey Road',
          '/collection/statistics': '5 media types tracked',
          '/collection/add-manual': 'Save to Collection',
          '/collection/item/$item': 'New Tag',
          '/collection/item/$item/edit': 'Save Changes',
          '/shelves': 'Favourites',
          '/shelves/$shelf': 'No items in this shelf yet.',
          '/batch': 'Start Scanning',
          '/batch/history': 'Batch History',
          '/insights': '5 media types tracked',
          '/settings': 'Sync History',
          '/settings/postgres': 'Save',
          '/settings/sync-log': 'Sync History',
          '/settings/about': 'FEATURES',
          '/settings/borrowers': 'Borrowers',
          '/settings/import': 'Choose file…',
          '/settings/labels': 'No locations defined yet.',
          '/settings/export': 'Export collection',
          '/settings/trash': 'Trash',
          '/settings/dedupe': 'Find duplicates',
          '/settings/backup': 'Create backup',
          // On a phone one needs a camera and the other isn't offered.
          if (platform == TargetPlatform.macOS) ...{
            '/scan': 'ISBN',
            '/rips': 'Kind of Blue',
          },
          '/wishlist': 'Wishlist',
          '/locations': 'New location',
          '/series': 'Series',
          '/wishlist-suggestions': 'Wishlist suggestions',
        }.entries) {
          router.go(route);
          // Not pumpAndSettle, as some of these show a progress indicator.
          // At least a few times, for the page before to go.
          var loaded = false;
          for (var i = 0; i < 8 || (!loaded && i < 250); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 150));
            loaded = find.text(landmark).evaluate().isNotEmpty;
          }
          if (!loaded) faint[route] = {'never showed': landmark};
          final found = _faintAccents(tester);
          if (found.isNotEmpty) (faint[route] ??= {}).addAll(found);
        }

        // Lets the app's timers run out.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));

        expect(faint, isEmpty);
      }, variant: TargetPlatformVariant.only(platform));
    }
  }
}
