/// Failures while saving an album's details, in the side panel of the Rips
/// library view and in the pop-up that replaces it in a narrow window.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/contrast.dart';

class _MockWriter extends Mock implements MetaflacWriter {}

void main() {
  late AppDatabase db;
  late _MockWriter writer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    writer = _MockWriter();
    when(() => writer.setTags(any(), any())).thenAnswer((_) async {});
    when(() => writer.removeTag(any(), any())).thenAnswer((_) async {});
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
        trackRawTagsProvider.overrideWith((ref, path) async => {}),
        playerStateProvider.overrideWith((ref) => const Stream.empty()),
        playbackPositionProvider.overrideWith((ref) => const Stream.empty()),
        playbackDurationProvider.overrideWith((ref) => const Stream.empty()),
        currentTrackIndexProvider.overrideWith((ref) => const Stream.empty()),
        albumCoverArtProvider.overrideWith((ref, id) async => null),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: RipLibraryView()),
      ),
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

  void failOn(String tag) =>
      when(() => writer.setTags(any(), any())).thenAnswer((i) async {
        if ((i.positionalArguments[1] as Map).containsKey(tag)) {
          throw Exception('disk full');
        }
      });

  final field = find.byType(TextFormField);
  final saveButton = find.text('Save Changes');
  final message = find.textContaining('disk full');

  for (final (name, size) in [
    ('side panel', const Size(2400, 1200)),
    ('pop-up', const Size(800, 1000)),
  ]) {
    group(name, () {
      testWidgets('reports a failure although a later title is saved',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        failOn('ALBUMARTIST');
        await tester.enterText(field.at(0), 'New artist');
        await tester.enterText(field.at(2), 'New one');
        await save(tester);

        expect(message, findsOneWidget);
        expect(paintedContrast(tester, message), greaterThanOrEqualTo(4.5));
        expect(saveButton, findsOneWidget);
        verify(() => writer.setTags('/a/1.flac', {'TITLE': 'New one'}))
            .called(1);
      }, variant: desktop);

      testWidgets('writes the files when saved again after a failure',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        failOn('ALBUMARTIST');
        await tester.enterText(field.at(0), 'New artist');
        await save(tester);
        clearInteractions(writer);
        when(() => writer.setTags(any(), any())).thenAnswer((_) async {});
        await save(tester);

        for (final n in [1, 2]) {
          verify(() =>
                  writer.setTags('/a/$n.flac', {'ALBUMARTIST': 'New artist'}))
              .called(1);
        }
        expect(saveButton, findsNothing);
      }, variant: desktop);

      testWidgets('can go back to the old details after a failure',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        failOn('ALBUMARTIST');
        await tester.enterText(field.at(0), 'New artist');
        await save(tester);
        when(() => writer.setTags(any(), any())).thenAnswer((_) async {});
        await tester.enterText(field.at(0), 'Artist a');
        await save(tester);

        for (final n in [1, 2]) {
          verify(() =>
                  writer.setTags('/a/$n.flac', {'ALBUMARTIST': 'Artist a'}))
              .called(1);
        }
        final a = await (db.select(db.ripAlbumsTable)
              ..where((t) => t.id.equals('a')))
            .getSingle();
        expect(a.artist, 'Artist a');
      }, variant: desktop);

      testWidgets('keeps the old details when no file could be written',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        failOn('ALBUMARTIST');
        await tester.enterText(field.at(0), 'New artist');
        await save(tester);
        expect(message, findsOneWidget);

        final a = await (db.select(db.ripAlbumsTable)
              ..where((t) => t.id.equals('a')))
            .getSingle();
        expect(a.artist, 'Artist a');
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        // The side panel and the cards show it in capitals.
        expect(find.textContaining(RegExp('new artist', caseSensitive: false)),
            findsNothing);
        expect(find.textContaining(RegExp('artist a', caseSensitive: false)),
            findsWidgets);
      }, variant: desktop);

      testWidgets('does not report an earlier failure again', (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        failOn('ALBUMARTIST');
        await tester.enterText(field.at(0), 'New artist');
        await save(tester);
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle(const Duration(seconds: 5));
        expect(message, findsNothing);
        await edit(tester);
        await save(tester);

        expect(message, findsNothing);
        expect(saveButton, findsNothing);
      }, variant: desktop);

      testWidgets('keeps what was typed when a tag could not be written',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await tester.tap(find.byTooltip('Show all tags').first);
        await tester.pumpAndSettle();
        final genre = find.widgetWithText(TextFormField, 'Genre');
        await tester.ensureVisible(genre);
        await tester.enterText(genre, 'Jazz');
        failOn('GENRE');
        await save(tester);

        expect(message, findsOneWidget);
        expect(find.widgetWithText(TextFormField, 'Jazz'), findsOneWidget);
      }, variant: desktop);

      testWidgets('cannot be discarded or saved again during a save',
          (tester) async {
        await pumpView(tester, size);
        await open(tester, 'a');
        await edit(tester);
        await tester.tap(find.byTooltip('Show all tags').first);
        await tester.pumpAndSettle();
        final genre = find.widgetWithText(TextFormField, 'Genre');
        await tester.ensureVisible(genre);
        await tester.enterText(genre, 'Jazz');
        final write = Completer<void>();
        when(() => writer.setTags(any(), any()))
            .thenAnswer((_) => write.future);
        await tester.tap(saveButton);
        await tester.pump();
        await tester.pump();

        expect(saveButton, findsNothing);
        expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, 'Discard'))
                .onPressed,
            isNull);
        write.complete();
        await tester.pumpAndSettle();
        expect(find.byTooltip('Edit metadata'), findsOneWidget);
      }, variant: desktop);
    });
  }

  testWidgets('saves both albums when their saves overlap', (tester) async {
    await pumpView(tester, const Size(2400, 1200));
    final written = <String>[];
    final genreWrite = Completer<void>();
    final titleWrite = Completer<void>();
    when(() => writer.setTags(any(), any())).thenAnswer((i) async {
      final tags = i.positionalArguments[1] as Map;
      written.add('${i.positionalArguments[0]} $tags');
      if (tags.containsKey('GENRE')) await genreWrite.future;
      if (tags.containsValue('New b')) await titleWrite.future;
    });

    // Album a waits on its first track's genre, with a title still to save.
    await open(tester, 'a');
    await edit(tester);
    await tester.enterText(field.at(3), 'New a');
    await tester.tap(find.byTooltip('Show all tags').first);
    await tester.pumpAndSettle();
    final genre = find.widgetWithText(TextFormField, 'Genre');
    await tester.ensureVisible(genre);
    await tester.enterText(genre, 'Jazz');
    await tester.tap(saveButton);
    await tester.pump();
    await tester.pump();

    // Album b is busy with a title when album a comes to its own.
    await tester.tap(find.text('Title b').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('Edit metadata'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(field.at(2), 'New b');
    await tester.tap(saveButton);
    await tester.pump();
    genreWrite.complete();
    await tester.pump();
    await tester.pump();
    titleWrite.complete();
    await tester.pumpAndSettle();

    expect(written, [
      '/a/1.flac {GENRE: Jazz}',
      '/b/1.flac {TITLE: New b}',
      '/a/2.flac {TITLE: New a}',
    ]);
  }, variant: desktop);
}
