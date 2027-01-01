/// The progress shown in the Rips library view while the tags of several
/// albums are being written.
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
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Writes each file only when [finishOne] is called.
class _HeldWriter implements MetaflacWriter {
  final _held = <Completer<void>>[];

  void finishOne({Object? error}) {
    final write = _held.removeAt(0);
    error == null ? write.complete() : write.completeError(error);
  }

  Future<void> _hold() {
    final write = Completer<void>();
    _held.add(write);
    return write.future;
  }

  @override
  Future<void> setTags(String filePath, Map<String, String> tags) => _hold();

  @override
  Future<void> removeTag(String filePath, String tagKey) => _hold();
}

void main() {
  late _HeldWriter writer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    writer = _HeldWriter();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Applies a genre to one album with two FLAC files and an MP3.
  Future<void> applyGenre(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(2400, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ));
    addTearDown(db.close);
    await db.customStatement('''
      INSERT INTO rip_albums (id, library_path, artist, album_title,
        track_count, total_size_bytes, last_scanned_at, updated_at, deleted)
      VALUES ('a', '/a', 'Artist', 'Title a', 3, 1, 1, 1, 0)''');
    for (final (n, name) in ['1.mp3', '2.flac', '3.flac'].indexed) {
      await db.customStatement('''
        INSERT INTO rip_tracks (id, rip_album_id, track_number, disc_number,
          title, file_path, file_size_bytes, updated_at)
        VALUES ('a$n', 'a', $n, 1, 'Track $n', '/a/$name', 1, 1)''');
    }
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        metaflacWriterProvider.overrideWithValue(writer),
        trackRawTagsProvider
            .overrideWith((ref, path) async => {'GENRE': 'Pop'}),
        playerStateProvider.overrideWith((ref) => const Stream.empty()),
        playbackPositionProvider.overrideWith((ref) => const Stream.empty()),
        playbackDurationProvider.overrideWith((ref) => const Stream.empty()),
        currentTrackIndexProvider.overrideWith((ref) => const Stream.empty()),
        albumCoverArtProvider.overrideWith((ref, id) async => null),
      ],
      child: const MaterialApp(home: Scaffold(body: RipLibraryView())),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Title a'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit Tags'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Genre'), 'Jazz');
    await tester.tap(find.text('Apply'));
    await settle(tester);
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);
  final progress = find.textContaining('Writing tags');

  double? bar(WidgetTester tester) => tester
      .widget<LinearProgressIndicator>(find.descendant(
        of: find.ancestor(of: progress, matching: find.byType(Column)).first,
        matching: find.byType(LinearProgressIndicator),
      ))
      .value;

  testWidgets('counts the files written, and goes when they all are',
      (tester) async {
    await applyGenre(tester);
    expect(find.text('Writing tags — 0/2 tracks'), findsOneWidget);
    expect(bar(tester), 0);

    writer.finishOne();
    await settle(tester);
    expect(find.text('Writing tags — 1/2 tracks'), findsOneWidget);
    expect(bar(tester), 0.5);

    writer.finishOne();
    await settle(tester);
    expect(progress, findsNothing);
    expect(find.textContaining('Tags updated on 2 tracks'), findsOneWidget);
  }, variant: desktop);

  testWidgets('goes after a failure too', (tester) async {
    await applyGenre(tester);
    writer.finishOne(error: Exception('disk full'));
    await settle(tester);
    expect(find.text('Writing tags — 1/2 tracks'), findsOneWidget);

    writer.finishOne();
    await settle(tester);
    expect(progress, findsNothing);
    expect(find.textContaining('disk full'), findsOneWidget);
  }, variant: desktop);

  testWidgets('is shown while an edit is undone', (tester) async {
    await applyGenre(tester);
    for (var i = 0; i < 2; i++) {
      writer.finishOne();
      await settle(tester);
    }
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(find.text('Writing tags — 0/2 tracks'), findsOneWidget);

    for (var i = 0; i < 2; i++) {
      writer.finishOne();
      await settle(tester);
    }
    expect(progress, findsNothing);
  }, variant: desktop);
}
