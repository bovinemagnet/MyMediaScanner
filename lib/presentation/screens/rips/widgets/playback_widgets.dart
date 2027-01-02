/// Shared playback widgets for rip album views.
///
/// Provides [PlayAlbumButton], [InlinePlayerControls], and the
/// [formatPlaybackDuration] helper used by both the detail dialog
/// and the master-detail side panel.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/presentation/providers/audio_player_provider.dart';
import 'package:mymediascanner/presentation/providers/playback_speed_provider.dart';
import 'package:mymediascanner/presentation/providers/queue_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/speed_control_popup.dart';

/// Formats a [Duration] as `m:ss`.
String formatPlaybackDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Formats a duration in milliseconds as `m:ss`, or an empty string
/// when [ms] is null.
String formatPlaybackDurationMs(int? ms) {
  if (ms == null) return '';
  return formatPlaybackDuration(Duration(milliseconds: ms));
}

/// Play/pause button for a rip album.
///
/// Shows pause when the album is currently playing, play otherwise.
/// Tapping loads and plays the album if it is not already loaded.
class PlayAlbumButton extends ConsumerWidget {
  /// Creates a [PlayAlbumButton].
  const PlayAlbumButton({super.key, required this.album});

  /// The album this button controls.
  final RipAlbum album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowPlaying = ref.watch(nowPlayingProvider);
    final hasFinished = ref.watch(playerStateProvider).value?.processingState ==
        ProcessingState.completed;
    final isThisAlbum = nowPlaying.album?.id == album.id;
    final isPlaying = ref.watch(isPlayingProvider);

    if (isThisAlbum && isPlaying) {
      return IconButton(
        icon: Icon(Icons.pause_circle,
            size: 28, color: accentTextColour(context)),
        tooltip: 'Pause',
        onPressed: () =>
            ref.read(playbackActionProvider.notifier).pause(),
      );
    }

    if (isThisAlbum && !isPlaying) {
      return IconButton(
        icon: Icon(Icons.play_circle,
            size: 28, color: accentTextColour(context)),
        tooltip: hasFinished ? 'Play album' : 'Resume',
        onPressed: () =>
            ref.read(playbackActionProvider.notifier).resume(),
      );
    }

    return IconButton(
      icon: Icon(Icons.play_circle,
          size: 28, color: accentTextColour(context)),
      tooltip: 'Play album',
      onPressed: () {
        final tracks = ref.read(ripTracksProvider(album.id)).value ?? [];
        if (tracks.isNotEmpty) {
          ref.read(playbackActionProvider.notifier).playAlbum(
                album: album,
                tracks: tracks,
              );
        }
      },
    );
  }
}

/// Inline player controls with seek bar, transport buttons, volume,
/// repeat mode, and shuffle toggle.
///
/// Only visible when the given [album] is the currently playing album.
class InlinePlayerControls extends ConsumerWidget {
  /// Creates [InlinePlayerControls].
  const InlinePlayerControls({super.key, required this.album});

  /// The album whose playback this widget controls.
  final RipAlbum album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowPlaying = ref.watch(nowPlayingProvider);
    if (nowPlaying.album?.id != album.id) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isPlaying = ref.watch(isPlayingProvider);
    final position = ref.watch(playbackPositionProvider).value ?? Duration.zero;
    final duration =
        ref.watch(playbackDurationProvider).value ?? Duration.zero;
    final currentIndex = ref.watch(currentTrackIndexProvider).value ?? 0;
    final loopMode = ref.watch(loopModeProvider);
    final shuffleEnabled = ref.watch(shuffleEnabledProvider);
    final volume = ref.watch(volumeProvider);
    final speed = ref.watch(playbackSpeedProvider);

    final trackTitle = currentIndex < nowPlaying.tracks.length
        ? (nowPlaying.tracks[currentIndex].title ??
            'Track ${nowPlaying.tracks[currentIndex].trackNumber}')
        : 'Unknown';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AlbumCoverArt(albumId: album.id, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    trackTitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: accentTextColour(context),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Seek bar
            Row(
              children: [
                Text(
                  formatPlaybackDuration(position),
                  style: theme.textTheme.bodySmall,
                ),
                Expanded(
                  child: Slider(
                    value: duration.inMilliseconds > 0
                        ? position.inMilliseconds
                            .clamp(0, duration.inMilliseconds)
                            .toDouble()
                        : 0,
                    max: duration.inMilliseconds > 0
                        ? duration.inMilliseconds.toDouble()
                        : 1,
                    onChanged: (value) {
                      ref.read(playbackActionProvider.notifier).seek(
                            Duration(milliseconds: value.toInt()),
                          );
                    },
                  ),
                ),
                Text(
                  formatPlaybackDuration(duration),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            // Transport controls
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Shuffle toggle
                IconButton(
                  icon: Icon(
                    Icons.shuffle,
                    size: 20,
                    color: shuffleEnabled ? accentTextColour(context) : null,
                  ),
                  tooltip: shuffleEnabled ? 'Shuffle on' : 'Shuffle off',
                  onPressed: () => ref
                      .read(playbackActionProvider.notifier)
                      .setShuffleEnabled(!shuffleEnabled),
                ),
                IconButton(
                  icon: const Icon(Icons.skip_previous),
                  onPressed: () =>
                      ref.read(playbackActionProvider.notifier).seekToPrevious(),
                ),
                IconButton(
                  icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow,
                      size: 36),
                  onPressed: () => ref
                      .read(playbackActionProvider.notifier)
                      .togglePlayPause(),
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next),
                  onPressed: () =>
                      ref.read(playbackActionProvider.notifier).seekToNext(),
                ),
                // Repeat mode toggle
                IconButton(
                  icon: Icon(
                    loopMode == LoopMode.one ? Icons.repeat_one : Icons.repeat,
                    size: 20,
                    color: loopMode != LoopMode.off ? accentTextColour(context) : null,
                  ),
                  tooltip: _loopModeLabel(loopMode),
                  onPressed: () {
                    final next = _nextLoopMode(loopMode);
                    ref
                        .read(playbackActionProvider.notifier)
                        .setLoopMode(next);
                  },
                ),
                // Queue toggle
                IconButton(
                  icon: Icon(
                    Icons.queue_music,
                    size: 20,
                    color: ref.watch(queueVisibleProvider)
                        ? accentTextColour(context)
                        : null,
                  ),
                  tooltip: ref.watch(queueVisibleProvider)
                      ? 'Hide queue'
                      : 'Show queue',
                  onPressed: () =>
                      ref.read(queueVisibleProvider.notifier).toggle(),
                ),
              ],
            ),
            // Volume slider + speed button
            Row(
              children: [
                Icon(
                  volume > 0 ? Icons.volume_up : Icons.volume_off,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
                Expanded(
                  child: Slider(
                    value: volume,
                    min: 0,
                    max: 1,
                    onChanged: (value) =>
                        ref.read(playbackActionProvider.notifier).setVolume(value),
                  ),
                ),
                // Speed button
                _SpeedButton(speed: speed),
              ],
            ),
          ],
        ),
      ),
    );
  }

  LoopMode _nextLoopMode(LoopMode current) {
    switch (current) {
      case LoopMode.off:
        return LoopMode.all;
      case LoopMode.all:
        return LoopMode.one;
      case LoopMode.one:
        return LoopMode.off;
    }
  }

  String _loopModeLabel(LoopMode mode) {
    switch (mode) {
      case LoopMode.off:
        return 'Repeat off';
      case LoopMode.all:
        return 'Repeat all';
      case LoopMode.one:
        return 'Repeat one';
    }
  }
}

/// Speed button that opens the [SpeedControlPopup] via a dialog.
///
/// Shows the current speed as text — subtle at 1.0×, highlighted cyan
/// when the speed differs from normal.
class _SpeedButton extends ConsumerWidget {
  const _SpeedButton({required this.speed});

  final double speed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final isModified = (speed - 1.0).abs() > 0.01;
    final label = '${speed.toStringAsFixed(speed == speed.roundToDouble() ? 1 : 2)}×';

    return Tooltip(
      message: 'Playback speed',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => showDialog<void>(
          context: context,
          barrierColor: Colors.transparent,
          builder: (_) => const Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            child: SpeedControlPopup(),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: isModified
                ? colors.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isModified
                      ? accentTextColour(context)
                      : colors.onSurfaceVariant,
                  fontWeight:
                      isModified ? FontWeight.bold : FontWeight.normal,
                ),
          ),
        ),
      ),
    );
  }
}

/// Displays album cover art loaded from directory images or embedded FLAC
/// metadata. Shows a placeholder icon when no cover art is available.
class AlbumCoverArt extends ConsumerWidget {
  /// Creates an [AlbumCoverArt] widget.
  const AlbumCoverArt({super.key, required this.albumId, this.size = 48});

  /// The album ID to load cover art for.
  final String albumId;

  /// The width and height of the cover art image.
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverAsync = ref.watch(albumCoverArtProvider(albumId));
    final colors = Theme.of(context).colorScheme;

    return coverAsync.when(
      data: (Uint8List? bytes) {
        if (bytes == null) {
          return _placeholder(colors);
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _placeholder(colors),
          ),
        );
      },
      loading: () => SizedBox(width: size, height: size),
      error: (_, _) => SizedBox(width: size, height: size),
    );
  }

  Widget _placeholder(ColorScheme colors) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(
        Icons.album,
        size: size * 0.6,
        color: colors.onSurfaceVariant,
      ),
    );
  }
}
