/// What the Rips screens do with data that nothing has loaded before.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/queue_item.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/playlist_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/playlist_detail.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_detail_dialog.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingActions extends PlaybackActionNotifier {
  final played = <String>[];

  @override
  Future<void> playAlbum({
    required RipAlbum album,
    required List<RipTrack> tracks,
    int startIndex = 0,
  }) async =>
      played.add('${album.id}: ${tracks.map((t) => t.id).join(', ')}');

  @override
  Future<void> playPlaylist(List<QueueItem> items) async =>
      played.add('playlist: ${items.map((i) => i.track.id).join(', ')}');
}

const _albumA = RipAlbum(
  id: 'a',
  libraryPath: '/a',
  artist: 'Artist a',
  albumTitle: 'Title a',
  trackCount: 1,
  totalSizeBytes: 1,
  lastScannedAt: 1,
  updatedAt: 1,
);

void main() {
  late _RecordingActions actions;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    Map<String, Object> preferences = const {},
    Duration delayForAlbumA = Duration.zero,
  }) async {
    SharedPreferences.setMockInitialValues(preferences);
    tester.view
      ..physicalSize = const Size(2400, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Letters in the test font are wide enough to overflow the menus.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = AppDatabase(DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ));
    addTearDown(db.close);
    for (final id in ['a', 'b']) {
      await db.customStatement('''
        INSERT INTO rip_albums (id, library_path, artist, album_title,
          track_count, total_size_bytes, last_scanned_at, updated_at, deleted)
        VALUES ('$id', '/$id', 'Artist $id', 'Title $id', 1, 1, 1, 1, 0)''');
      await db.customStatement('''
        INSERT INTO rip_tracks (id, rip_album_id, track_number, disc_number,
          title, file_path, file_size_bytes, updated_at)
        VALUES ('track-$id', '$id', 1, 1, 'Song $id', '/$id/1.flac', 1, 1)''');
    }
    await db.customStatement('''
      INSERT INTO playlists (id, name, created_at, updated_at, deleted)
      VALUES ('p', 'Favourites', 1, 1, 0)''');
    await db.customStatement('''
      INSERT INTO playlist_tracks (id, playlist_id, rip_track_id, sort_order,
        added_at)
      VALUES ('pt', 'p', 'track-b', 1, 1)''');
    actions = _RecordingActions();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playbackActionProvider.overrideWith(() => actions),
        playerStateProvider.overrideWith((ref) => const Stream.empty()),
        playbackPositionProvider.overrideWith((ref) => const Stream.empty()),
        playbackDurationProvider.overrideWith((ref) => const Stream.empty()),
        currentTrackIndexProvider.overrideWith((ref) => const Stream.empty()),
        albumCoverArtProvider.overrideWith((ref, id) async => null),
        ripTracksProvider.overrideWith((ref, id) async {
          if (id == 'a') await Future<void>.delayed(delayForAlbumA);
          return ref.watch(ripLibraryRepositoryProvider).getTracksForAlbum(id);
        }),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byWidget(child)));
  }

  /// Also waits for the database, which draws nothing meanwhile and needs
  /// real time to close a stream.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  /// Starts in the table, with auto play on. The table, unlike the grid,
  /// doesn't load the tracks of each album.
  Future<void> pumpTable(WidgetTester tester,
      {Duration delayForAlbumA = Duration.zero}) async {
    final container = await pump(tester, const RipLibraryView(),
        preferences: {'rip_view_mode': 'table'},
        delayForAlbumA: delayForAlbumA);
    container.read(playOnSelectProvider.notifier).toggle();
    await tester.pumpAndSettle();
  }

  Future<void> showTable(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.table_rows));
    await tester.pumpAndSettle();
  }

  testWidgets('auto play starts an album on the first click in the table',
      (tester) async {
    await pumpTable(tester);

    await tester.tap(find.text('Title a'));
    await tester.pumpAndSettle();

    expect(actions.played, ['a: track-a']);
  }, variant: desktop);

  testWidgets('auto play only starts the last of two albums clicked quickly',
      (tester) async {
    await pumpTable(tester,
        delayForAlbumA: const Duration(milliseconds: 500));

    await tester.tap(find.text('Title a'));
    await tester.tap(find.text('Title b'));
    await settle(tester);

    expect(actions.played, ['b: track-b']);
  }, variant: desktop);

  testWidgets('an album can be added to a playlist from the table',
      (tester) async {
    final container = await pump(tester, const RipLibraryView());
    await showTable(tester);

    await tester.tapAt(tester.getCenter(find.text('Title a')),
        buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Playlist...'));
    await settle(tester);
    await tester.tap(find.text('Favourites'));
    await tester.pumpAndSettle();

    final tracks =
        await container.read(playlistDaoProvider).getTracksForPlaylist('p');
    expect(tracks.map((t) => t.ripTrackId), ['track-b', 'track-a']);
  }, variant: desktop);

  testWidgets('a track can be added to a playlist from the album pop-up',
      (tester) async {
    final container =
        await pump(tester, const RipAlbumDetailDialog(album: _albumA));

    await tester.tap(find.byTooltip('Track actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Playlist...'));
    await settle(tester);
    await tester.tap(find.text('Favourites'));
    await tester.pumpAndSettle();

    final tracks =
        await container.read(playlistDaoProvider).getTracksForPlaylist('p');
    expect(tracks.map((t) => t.ripTrackId), ['track-b', 'track-a']);
  });

  testWidgets('a playlist plays when nothing else shows the albums',
      (tester) async {
    await pump(tester, const PlaylistDetail(playlistId: 'p'));

    await tester.tap(find.text('Play All'));
    await tester.pumpAndSettle();

    expect(actions.played, ['playlist: track-b']);
  });
}
