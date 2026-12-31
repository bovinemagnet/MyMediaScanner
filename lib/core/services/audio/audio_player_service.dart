/// Audio player service wrapping just_audio for album-based gapless playback.
///
/// Provides a high-level API for playing albums (as ordered track lists) with
/// controls for seeking, volume, looping, and shuffling. Accepts an optional
/// [AudioPlayer] in the constructor for testing.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:collection';

import 'package:just_audio/just_audio.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';

/// Service that wraps [AudioPlayer] to provide album-based gapless playback.
class AudioPlayerService {
  /// Creates an [AudioPlayerService].
  ///
  /// If [player] is null, a real [AudioPlayer] is created.
  AudioPlayerService({AudioPlayer? player})
      : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  RipAlbum? _currentAlbum;
  List<RipTrack> _currentTracks = [];

  /// The currently loaded album, or null if nothing is loaded.
  RipAlbum? get currentAlbum => _currentAlbum;

  /// The tracks of the currently loaded album (unmodifiable).
  List<RipTrack> get currentTracks =>
      UnmodifiableListView<RipTrack>(_currentTracks);

  /// Whether the last track has played to its end.
  bool get hasFinished =>
      _player.processingState == ProcessingState.completed;

  /// Whether something is being played. The player still calls itself
  /// playing once the last track has ended.
  bool get isPlaying => _player.playing && !hasFinished;

  /// Stream of the current playback position.
  Stream<Duration> get positionStream => _player.positionStream;

  /// Stream of the current track duration.
  Stream<Duration?> get durationStream => _player.durationStream;

  /// Stream of the player state (playing + processing state).
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  /// Stream of the current track index within the playlist.
  Stream<int?> get currentIndexStream => _player.currentIndexStream;

  /// Stream of the current sequence state (track, index, list, etc.).
  Stream<SequenceState?> get sequenceStateStream =>
      _player.sequenceStateStream;

  /// Stream of playback events, useful for monitoring errors.
  /// Individual track load failures in a [ConcatenatingAudioSource] will
  /// emit errors here; the player auto-advances to the next track.
  Stream<PlaybackEvent> get playbackEventStream =>
      _player.playbackEventStream;

  /// Loads and plays an album from the given [tracks], starting at
  /// [startIndex].
  ///
  /// Builds a [ConcatenatingAudioSource] from the track file paths for
  /// gapless playback.
  Future<void> playAlbum({
    required RipAlbum album,
    required List<RipTrack> tracks,
    int startIndex = 0,
  }) async {
    _currentAlbum = album;
    _currentTracks = List<RipTrack>.from(tracks);

    final source = ConcatenatingAudioSource(
      useLazyPreparation: true,
      children: tracks.map(_sourceFor).toList(),
    );

    await _player.setAudioSource(source, initialIndex: startIndex);
    await _player.play();
  }

  /// Loads and plays a flat list of [tracks] that may span multiple albums.
  ///
  /// [album] is used only for metadata (e.g. now-playing display); the actual
  /// audio sources are built from the individual track file paths. Use this
  /// when playing a cross-album playlist.
  Future<void> playTracks({
    required RipAlbum album,
    required List<RipTrack> tracks,
    int startIndex = 0,
  }) async {
    _currentAlbum = album;
    _currentTracks = List<RipTrack>.from(tracks);

    final source = ConcatenatingAudioSource(
      useLazyPreparation: true,
      children: tracks.map(_sourceFor).toList(),
    );

    await _player.setAudioSource(source, initialIndex: startIndex);
    await _player.play();
  }

  /// A CUE track shares its audio file with the rest of the album, so it
  /// plays only its own span; any other track plays the whole file
  /// (#131).
  static AudioSource _sourceFor(RipTrack track) {
    final file = AudioSource.file(track.filePath, tag: track.title);
    if (track.startMs == null && track.endMs == null) return file;
    return ClippingAudioSource(
      child: file,
      start: track.startMs == null
          ? null
          : Duration(milliseconds: track.startMs!),
      end: track.endMs == null ? null : Duration(milliseconds: track.endMs!),
      tag: track.title,
    );
  }

  /// Resumes playback if paused, or plays the tracks again from the first
  /// if the last one has ended: the player would ignore a plain play then.
  Future<void> resume() async {
    final album = _currentAlbum;
    if (hasFinished && album != null) {
      return playTracks(album: album, tracks: _currentTracks);
    }
    await _player.play();
  }

  /// Pauses playback.
  Future<void> pause() async {
    await _player.pause();
  }

  /// Stops playback and clears the current album and tracks.
  Future<void> stop() async {
    await _player.stop();
    _currentAlbum = null;
    _currentTracks = [];
  }

  /// Seeks to the given [position] within the current track.
  Future<void> seek(Duration position) async {
    await _player.seek(position);
  }

  /// Seeks to a specific track [index] in the playlist, starting from the
  /// beginning of that track.
  Future<void> seekToIndex(int index) async {
    await _player.seek(Duration.zero, index: index);
  }

  /// Seeks to the next track in the playlist.
  Future<void> seekToNext() async {
    await _player.seekToNext();
  }

  /// Seeks to the previous track in the playlist.
  Future<void> seekToPrevious() async {
    await _player.seekToPrevious();
  }

  /// Sets the playback volume (0.0 to 1.0).
  Future<void> setVolume(double volume) async {
    await _player.setVolume(volume);
  }

  /// Sets the loop mode (off, one, all).
  Future<void> setLoopMode(LoopMode mode) async {
    await _player.setLoopMode(mode);
  }

  /// Enables or disables shuffle mode.
  Future<void> setShuffleEnabled(bool enabled) async {
    await _player.setShuffleModeEnabled(enabled);
  }

  /// Sets the playback speed (0.5 to 2.0).
  Future<void> setSpeed(double speed) async => await _player.setSpeed(speed);

  /// The current playback speed.
  double get speed => _player.speed;

  /// Disposes the underlying player and releases resources.
  Future<void> dispose() async {
    await _player.dispose();
  }
}
