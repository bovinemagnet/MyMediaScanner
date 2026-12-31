/// Widget tests for [PlayAlbumButton] and [InlinePlayerControls].
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/playback_widgets.dart';

const _album = RipAlbum(
  id: 'album-1',
  libraryPath: '/music/test',
  trackCount: 0,
  totalSizeBytes: 0,
  lastScannedAt: 0,
  updatedAt: 0,
);

class _NowPlaying extends NowPlayingNotifier {
  @override
  NowPlayingState build() => const NowPlayingState(album: _album);
}

class _RecordingActions extends PlaybackActionNotifier {
  final calls = <String>[];

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> resume() async => calls.add('resume');
}

void main() {
  late _RecordingActions actions;

  Future<void> pump(WidgetTester tester, PlayerState state) async {
    actions = _RecordingActions();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        nowPlayingProvider.overrideWith(_NowPlaying.new),
        playbackActionProvider.overrideWith(() => actions),
        playerStateProvider.overrideWith((ref) => Stream.value(state)),
        playbackPositionProvider
            .overrideWith((ref) => Stream.value(Duration.zero)),
        playbackDurationProvider
            .overrideWith((ref) => Stream.value(Duration.zero)),
        currentTrackIndexProvider.overrideWith((ref) => Stream.value(0)),
        albumCoverArtProvider.overrideWith((ref, _) async => null),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: Column(children: [
            PlayAlbumButton(album: _album),
            InlinePlayerControls(album: _album),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  for (final (name, state, tooltip, call, inlineIcon) in [
    (
      'playing',
      PlayerState(true, ProcessingState.ready),
      'Pause',
      'pause',
      Icons.pause,
    ),
    (
      'paused',
      PlayerState(false, ProcessingState.ready),
      'Resume',
      'resume',
      Icons.play_arrow,
    ),
    // The player still calls itself playing once the last track has ended.
    (
      'finished',
      PlayerState(true, ProcessingState.completed),
      'Play album',
      'resume',
      Icons.play_arrow,
    ),
  ]) {
    testWidgets('an album that is $name offers $tooltip', (tester) async {
      await pump(tester, state);

      expect(find.byIcon(inlineIcon), findsOneWidget);
      await tester.tap(find.byTooltip(tooltip));
      expect(actions.calls, [call]);
    });
  }
}
