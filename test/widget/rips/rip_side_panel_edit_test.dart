/// Editing an album in the side panel of the Rips library view.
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
      ..physicalSize = const Size(2400, 1200)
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

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('shows the details of the album now selected', (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await open(tester, 'b');
    await edit(tester);

    expect(
        fields(tester), ['Artist b', 'Title b', 'Track b1', 'Track b2']);
  }, variant: desktop);

  testWidgets("does not write one album's details over another",
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await open(tester, 'b');
    await edit(tester);
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    verifyNever(() => writer.setTags(any(), any()));
    final b = await (db.select(db.ripAlbumsTable)
          ..where((t) => t.id.equals('b')))
        .getSingle();
    expect(b.artist, 'Artist b');
  }, variant: desktop);

  testWidgets('drops unsaved edits when another album is selected',
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await edit(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Changed');
    await open(tester, 'b');

    expect(find.text('Save Changes'), findsNothing);
    await edit(tester);
    expect(fields(tester).first, 'Artist b');
  }, variant: desktop);

  testWidgets('shows what a rescan found since the album was selected',
      (tester) async {
    await pumpView(tester);
    await open(tester, 'a');
    await (db.update(db.ripAlbumsTable)..where((t) => t.id.equals('a')))
        .write(const RipAlbumsTableCompanion(artist: Value('Rescanned')));
    await tester.pumpAndSettle();
    await edit(tester);

    expect(fields(tester).first, 'Rescanned');
  }, variant: desktop);

  testWidgets('finishes saving when another album is selected meanwhile',
      (tester) async {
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
    await tester.tap(find.text('Title b').first);
    await tester.pump(const Duration(milliseconds: 500));
    firstWrite.complete();
    await tester.pumpAndSettle();

    expect(written,
        ['/a/1.flac {TITLE: New one}', '/a/2.flac {TITLE: New two}']);
    expect(tester.takeException(), isNull);
  }, variant: desktop);
}
