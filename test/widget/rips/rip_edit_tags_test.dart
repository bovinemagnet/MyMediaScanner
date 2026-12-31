/// The tags shown while editing an album follow the files, and only the ones
/// that were edited are written. Covers the side panel of the Rips library
/// view and the pop-up that replaces it in a narrow window.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockWriter extends Mock implements MetaflacWriter {}

void main() {
  late AppDatabase db;
  late _MockWriter writer;

  /// The tags in each file, by path.
  late Map<String, Map<String, String>> files;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    writer = _MockWriter();
    files = {
      for (final id in ['a', 'b'])
        for (final n in [1, 2])
          '/$id/$n.flac': {
            'ALBUMARTIST': 'Artist $id',
            'ALBUM': 'Title $id',
            'TITLE': 'Track $id$n',
            'GENRE': 'Pop',
          },
    };
    when(() => writer.setTags(any(), any())).thenAnswer((i) async {
      files[i.positionalArguments[0]]!
          .addAll(i.positionalArguments[1] as Map<String, String>);
    });
    when(() => writer.removeTag(any(), any())).thenAnswer((i) async {
      files[i.positionalArguments[0]]!.remove(i.positionalArguments[1]);
    });
  });

  Future<void> pumpView(WidgetTester tester, Size size) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db = AppDatabase(DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ));
    addTearDown(db.close);
    for (final id in ['a', 'b']) {
      await db.customStatement('''
        INSERT INTO rip_albums (id, library_path, artist, album_title,
          track_count, total_size_bytes, last_scanned_at, updated_at, deleted)
        VALUES ('$id', '/$id', 'Artist $id', 'Title $id', 2, 1, 1, 1, 0)''');
      for (final n in [1, 2]) {
        await db.customStatement('''
          INSERT INTO rip_tracks (id, rip_album_id, track_number, disc_number,
            title, file_path, file_size_bytes, updated_at)
          VALUES ('$id$n', '$id', $n, 1, 'Track $id$n', '/$id/$n.flac', 1,
            1)''');
      }
    }
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        metaflacWriterProvider.overrideWithValue(writer),
        trackRawTagsProvider.overrideWith((ref, path) async => {...files[path]!}),
        playerStateProvider.overrideWith((ref) => const Stream.empty()),
        playbackPositionProvider.overrideWith((ref) => const Stream.empty()),
        playbackDurationProvider.overrideWith((ref) => const Stream.empty()),
        currentTrackIndexProvider.overrideWith((ref) => const Stream.empty()),
        albumCoverArtProvider.overrideWith((ref, id) async => null),
      ],
      child: const MaterialApp(home: Scaffold(body: RipLibraryView())),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String id) async {
    await tester.tap(find.text('Title $id').first);
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Edit metadata'));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  /// Shows the tags of the first track.
  Future<void> showTags(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Show all tags').first);
    await tester.pumpAndSettle();
  }

  Finder tag(String label) => find.widgetWithText(TextFormField, label);

  String? textOf(WidgetTester tester, String label) =>
      tester.widget<TextFormField>(tag(label)).controller?.text;

  Future<void> enterTag(
      WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(tag(label));
    await tester.enterText(tag(label), text);
  }

  for (final (name, size) in [
    ('side panel', const Size(2400, 1200)),
    ('pop-up', const Size(800, 1000)),
  ]) {
    group(name, () {
      testWidgets('shows the tags written by an artist edit',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await showTags(tester);
        await tester.enterText(find.byType(TextFormField).at(0), 'New artist');
        await save(tester);
        await edit(tester);
        await showTags(tester);

        expect(textOf(tester, 'Album Artist'), 'New artist');
      }, variant: desktop);

      testWidgets('leaves a tag alone that was not edited', (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await showTags(tester);
        // Another program changes the file, and a scan reads it again.
        files['/a/1.flac']!['GENRE'] = 'Rock';
        ProviderScope.containerOf(tester.element(find.byType(RipLibraryView)))
            .invalidate(trackRawTagsProvider);
        await tester.pumpAndSettle();
        await enterTag(tester, 'Composer', 'Bach');
        await save(tester);

        expect(files['/a/1.flac'], containsPair('COMPOSER', 'Bach'));
        expect(files['/a/1.flac'], containsPair('GENRE', 'Rock'));
      }, variant: desktop);

      testWidgets('can clear a tag', (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await showTags(tester);
        await enterTag(tester, 'Genre', '');
        await save(tester);

        expect(files['/a/1.flac'], isNot(contains('GENRE')));
      }, variant: desktop);

      testWidgets('can change a tag back while something else failed',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await showTags(tester);
        await tester.enterText(find.byType(TextFormField).at(0), 'New artist');
        await enterTag(tester, 'Genre', 'Jazz');
        final second = files['/a/2.flac']!;
        files['/a/2.flac'] = Map.unmodifiable(second);
        await save(tester);
        expect(files['/a/1.flac'], containsPair('GENRE', 'Jazz'));
        expect(find.text('Save Changes'), findsOneWidget);

        files['/a/2.flac'] = second;
        await enterTag(tester, 'Genre', 'Pop');
        await save(tester);
        expect(files['/a/1.flac'], containsPair('GENRE', 'Pop'));
      }, variant: desktop);
    });
  }
}
