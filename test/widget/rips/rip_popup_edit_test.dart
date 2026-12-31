/// Editing an album in the pop-up the Rips library view opens when the
/// window is too narrow for the side panel.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection, Value;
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
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_detail_dialog.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Future<void> pumpView(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(800, 1000)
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

  List<String?> fields(WidgetTester tester) => [
        for (final f
            in tester.widgetList<TextFormField>(find.byType(TextFormField)))
          f.controller?.text,
      ];

  Future<RipAlbumsTableData> row(String id) =>
      (db.select(db.ripAlbumsTable)..where((t) => t.id.equals(id)))
          .getSingle();

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('finishes saving when closed meanwhile', (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await edit(tester);
    final written = <String>[];
    final firstWrite = Completer<void>();
    when(() => writer.setTags(any(), any())).thenAnswer((i) async {
      written.add('${i.positionalArguments[0]} ${i.positionalArguments[1]}');
      if (written.length == 1) await firstWrite.future;
    });
    await tester.enterText(find.byType(TextFormField).at(2), 'New one');
    await tester.enterText(find.byType(TextFormField).at(3), 'New two');
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    // Past the closing animation, after which the pop-up is disposed.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RipAlbumDetailDialog), findsNothing);
    firstWrite.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(written,
        ['/a/1.flac {TITLE: New one}', '/a/2.flac {TITLE: New two}']);
  }, variant: desktop);

  testWidgets('says so when a save fails after it was closed',
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await edit(tester);
    final write = Completer<void>();
    when(() => writer.setTags(any(), any())).thenAnswer((_) => write.future);
    await tester.enterText(find.byType(TextFormField).at(3), 'New two');
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RipAlbumDetailDialog), findsNothing);
    write.completeError(Exception('disk full'));
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('disk full'), findsOneWidget);
  }, variant: desktop);

  testWidgets('keeps a link made while it was open', (tester) async {
    await pumpView(tester);
    await db.customStatement('''
      INSERT INTO media_items (id, barcode, barcode_type, media_type, title,
        date_added, date_scanned, updated_at)
      VALUES ('m', '1', 'ean13', 'music', 'The CD', 1, 1, 1)''');
    await open(tester, 'a');
    await tester.tap(find.text('Link to collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The CD'));
    await tester.pumpAndSettle();
    expect((await row('a')).mediaItemId, 'm');

    await edit(tester);
    await tester.enterText(find.byType(TextFormField).first, 'New artist');
    await save(tester);

    final a = await row('a');
    expect(a.artist, 'New artist');
    expect(a.mediaItemId, 'm');
    expect(find.text('Linked to collection item'), findsOneWidget);
  }, variant: desktop);

  testWidgets('shows what was saved, and can change it back',
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await edit(tester);
    await tester.enterText(find.byType(TextFormField).first, 'New artist');
    await save(tester);
    expect(
        find.descendant(
            of: find.byType(RipAlbumDetailDialog),
            matching: find.text('New artist')),
        findsOneWidget);

    await edit(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Artist a');
    await save(tester);

    expect((await row('a')).artist, 'Artist a');
    verify(() => writer.setTags('/a/1.flac', {'ALBUMARTIST': 'Artist a'}))
        .called(1);
  }, variant: desktop);

  testWidgets('starts editing from what a rescan found meanwhile',
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await (db.update(db.ripAlbumsTable)..where((t) => t.id.equals('a')))
        .write(const RipAlbumsTableCompanion(artist: Value('Rescanned')));
    await tester.pumpAndSettle();
    await edit(tester);

    expect(fields(tester).first, 'Rescanned');
  }, variant: desktop);
}
