/// Provider for batch metadata editing across multiple rip albums.
///
/// Manages pending tag changes, original values (for undo), and the
/// apply/undo lifecycle.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/usecases/edit_rip_metadata_usecase.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';

part 'batch_metadata_edit_provider.freezed.dart';

/// Lifecycle status for a batch metadata edit operation.
enum BatchEditStatus { idle, previewing, applying, applied, error }

/// Holds state for a batch metadata edit operation.
@freezed
sealed class BatchMetadataEditState with _$BatchMetadataEditState {
  const factory BatchMetadataEditState({
    /// Current lifecycle status.
    @Default(BatchEditStatus.idle) BatchEditStatus status,

    /// How many of the tracks whose files are to be written have been dealt
    /// with, while status is [BatchEditStatus.applying]. Null until the
    /// tracks have been looked up.
    ({int done, int total})? progress,

    /// Map of trackId → (tagKey → newValue) for changes to be applied.
    @Default({}) Map<String, Map<String, String>> pendingChanges,

    /// Map of trackId → (tagKey → oldValue) for undo support.
    @Default({}) Map<String, Map<String, String>> originalValues,

    /// Map of albumId → the artist the library had before the changes, for
    /// the albums whose artist they changed.
    @Default({}) Map<String, String?> originalArtists,

    /// Number of tracks whose files are changed. Tags aren't written to MP3s,
    /// so those among [pendingChanges] are not counted.
    @Default(0) int affectedTrackCount,

    /// Number of albums those tracks belong to.
    @Default(0) int affectedAlbumCount,

    /// Error message if status is [BatchEditStatus.error].
    String? error,
  }) = _BatchMetadataEditState;
}

/// Notifier managing the batch metadata edit lifecycle.
class BatchMetadataEditNotifier extends Notifier<BatchMetadataEditState> {
  Future<void> _writing = Future.value();

  @override
  BatchMetadataEditState build() => const BatchMetadataEditState();

  /// Completes once no changes are being applied or undone.
  Future<void> get written => _writing;

  /// Prepares a batch edit with the given pending changes and original values.
  ///
  /// Wait for [written] first, before reading the original values: this
  /// replaces the changes being applied.
  ///
  /// Transitions to [BatchEditStatus.previewing] so the UI can show a preview
  /// before committing.
  void prepareBatchEdit({
    required Map<String, Map<String, String>> pendingChanges,
    required Map<String, Map<String, String>> originalValues,
    required int affectedTrackCount,
    required int affectedAlbumCount,
  }) {
    state = BatchMetadataEditState(
      status: BatchEditStatus.previewing,
      pendingChanges: pendingChanges,
      originalValues: originalValues,
      affectedTrackCount: affectedTrackCount,
      affectedAlbumCount: affectedAlbumCount,
    );
  }

  /// Stores the original tag values for undo support.
  void setOriginalValues(Map<String, Map<String, String>> originals) {
    state = state.copyWith(originalValues: originals);
  }

  /// Marks the operation as in progress.
  void markApplying() {
    state = state.copyWith(
      status: BatchEditStatus.applying,
      progress: null,
      error: null,
    );
  }

  /// Marks the operation as successfully applied.
  void markApplied() {
    state = state.copyWith(status: BatchEditStatus.applied);
  }

  /// Marks the operation as having encountered an error.
  void markError(String message) {
    state = state.copyWith(status: BatchEditStatus.error, error: message);
  }

  /// Applies the pending changes to all affected FLAC files.
  ///
  /// Uses [EditRipMetadataUseCase] (via [MetaflacWriter]) to write tags.
  /// Transitions to [BatchEditStatus.applied] on success, or
  /// [BatchEditStatus.error] if any writes fail.
  Future<void> applyChanges() {
    if (state.status == BatchEditStatus.applying) return _writing;
    return _writing = _applyChanges();
  }

  Future<void> _applyChanges() async {
    markApplying();

    try {
      final useCase = EditRipMetadataUseCase(
        repository: ref.read(ripLibraryRepositoryProvider),
        writer: ref.read(metaflacWriterProvider),
      );

      // Build a pre-computed lookup: trackId → RipTrack.
      // Iterates albums once up front so the per-change loop is O(1).
      // Query the repository directly — a synchronous `.value` read of
      // ripTracksProvider returns null for any album whose detail view
      // was never opened, which made existing tracks look deleted.
      final repo = ref.read(ripLibraryRepositoryProvider);
      final allAlbums = await repo.getAllNonDeleted();
      final trackLookup = <String, RipTrack>{};
      for (final album in allAlbums) {
        final tracks = await repo.getTracksForAlbum(album.id);
        for (final track in tracks) {
          trackLookup[track.id] = track;
        }
      }

      final errors = <String>[];
      final artists = _AlbumArtists();
      final files = _FileProgress(state.pendingChanges.keys, trackLookup);
      state = state.copyWith(progress: files.progress);

      for (final entry in state.pendingChanges.entries) {
        final trackId = entry.key;
        final tags = entry.value;
        final artist = tags['ALBUMARTIST'];

        try {
          final track = trackLookup[trackId];
          if (track == null) {
            // Track was deleted (or its album invalidated) between
            // batch-prep and apply. Surface this as an explicit error
            // so the caller's "applied to N tracks" count is honest;
            // silently skipping made the UI claim success while the
            // mutation never reached the file.
            errors.add(
                '$trackId: track no longer exists in the rip library');
            continue;
          }
          if (artist != null) artists.add(track, artist);
          // Apply TITLE separately if present, others via setTags.
          final titleValue = tags['TITLE'];
          final otherTags = Map<String, String>.from(tags)
            ..remove('TITLE');

          if (titleValue != null) {
            await useCase.editTrackTitle(
                track: track, title: titleValue);
          }

          if (otherTags.isNotEmpty &&
              track.filePath.toLowerCase().endsWith('.flac')) {
            await ref
                .read(metaflacWriterProvider)
                .setTags(track.filePath, otherTags);
            artists.written(track);
          }
        } catch (e) {
          artists.failed(trackLookup[trackId]);
          errors.add('$trackId: $e');
        } finally {
          files.finished(trackId);
          state = state.copyWith(progress: files.progress);
        }
      }

      // Also after a failure, as the other files were written.
      ref.invalidate(trackRawTagsProvider);
      final originalArtists = await _updateArtists(artists.changed);
      state = state.copyWith(originalArtists: originalArtists);

      if (errors.isNotEmpty) {
        markError(
            'Failed to update ${errors.length} track(s):\n${errors.join('\n')}');
        return;
      }

      markApplied();
      ref.invalidate(allRipAlbumsProvider);
      ref.invalidate(ripTracksProvider);
    } catch (e) {
      markError(e.toString());
    }
  }

  /// Undoes [edit], as it was once applied, by re-writing its original values.
  ///
  /// Not simply the current state, as another edit may have been prepared
  /// since.
  Future<void> undoChanges(BatchMetadataEditState edit) {
    if (state.status == BatchEditStatus.applying) return _writing;
    return _writing = _undoChanges(edit);
  }

  Future<void> _undoChanges(BatchMetadataEditState edit) async {
    if (edit.originalValues.isEmpty) return;
    markApplying();

    try {
      final errors = <String>[];
      final artists = _AlbumArtists();
      final originalArtists = edit.originalArtists;
      final useCase = EditRipMetadataUseCase(
        repository: ref.read(ripLibraryRepositoryProvider),
        writer: ref.read(metaflacWriterProvider),
      );

      // Build a pre-computed lookup: trackId → RipTrack. Queried from the
      // repository for the same reason as in applyChanges — a provider
      // `.value` read is null for albums never opened in the detail view.
      final repo = ref.read(ripLibraryRepositoryProvider);
      final allAlbums = await repo.getAllNonDeleted();
      final trackLookup = <String, RipTrack>{};
      for (final album in allAlbums) {
        final tracks = await repo.getTracksForAlbum(album.id);
        for (final track in tracks) {
          trackLookup[track.id] = track;
        }
      }

      final files = _FileProgress(edit.originalValues.keys, trackLookup);
      state = state.copyWith(progress: files.progress);

      for (final entry in edit.originalValues.entries) {
        final trackId = entry.key;
        final origTags = entry.value;

        try {
          final track = trackLookup[trackId];
          if (track != null) {
              if (originalArtists.containsKey(track.ripAlbumId)) {
                artists.add(track, originalArtists[track.ripAlbumId]);
              }
              final titleValue = origTags['TITLE'];
              final otherTags = Map<String, String>.from(origTags)
                ..remove('TITLE');

              if (titleValue != null) {
                await useCase.editTrackTitle(
                    track: track, title: titleValue);
              }

              if (otherTags.isNotEmpty &&
                  track.filePath.toLowerCase().endsWith('.flac')) {
                await ref
                    .read(metaflacWriterProvider)
                    .setTags(track.filePath, otherTags);
                if (otherTags.containsKey('ALBUMARTIST')) {
                  artists.written(track);
                }
              }

              // Tags the file didn't have before.
              final added = edit.pendingChanges[trackId]?.keys
                      .where((key) => !origTags.containsKey(key))
                      .toList() ??
                  const [];
              if (track.filePath.toLowerCase().endsWith('.flac')) {
                for (final key in added) {
                  await ref
                      .read(metaflacWriterProvider)
                      .removeTag(track.filePath, key);
                  if (key == 'ALBUMARTIST') artists.written(track);
                }
              }
          }
        } catch (e) {
          artists.failed(trackLookup[trackId]);
          errors.add('$trackId: $e');
        } finally {
          files.finished(trackId);
          state = state.copyWith(progress: files.progress);
        }
      }

      // Also after a failure, as the other files were written.
      ref.invalidate(trackRawTagsProvider);
      await _updateArtists(artists.changed);

      if (errors.isNotEmpty) {
        markError(
            'Undo failed for ${errors.length} track(s):\n${errors.join('\n')}');
        return;
      }

      reset();
      ref.invalidate(allRipAlbumsProvider);
      ref.invalidate(ripTracksProvider);
    } catch (e) {
      markError(e.toString());
    }
  }

  /// Gives albums in the library the [artists] now in their files, and
  /// returns the ones they had.
  Future<Map<String, String?>> _updateArtists(
      Map<String, String?> artists) async {
    final before = <String, String?>{};
    if (artists.isEmpty) return before;
    final repo = ref.read(ripLibraryRepositoryProvider);
    await repo.runInTransaction(() async {
      // Read again, as writing the files can take a while: updateAlbum writes
      // the whole album back, so an old copy would undo a link made since.
      for (final album in await repo.getAllNonDeleted()) {
        if (!artists.containsKey(album.id)) continue;
        before[album.id] = album.artist;
        await repo.updateAlbum(album.copyWith(
          artist: artists[album.id],
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));
      }
    });
    return before;
  }

  /// Resets state back to idle, discarding any pending or applied changes.
  void reset() {
    state = const BatchMetadataEditState();
  }
}

/// Keeps track of which albums get a new artist while their files are written.
class _AlbumArtists {
  final _artists = <String, String?>{};
  final _written = <String>{};
  final _failed = <String>{};

  void add(RipTrack track, String? artist) =>
      _artists[track.ripAlbumId] = artist;

  void written(RipTrack track) => _written.add(track.ripAlbumId);

  void failed(RipTrack? track) {
    if (track != null) _failed.add(track.ripAlbumId);
  }

  /// Without the albums none of whose files could be written. Albums with no
  /// files to write, as tags aren't written to MP3s, are included.
  Map<String, String?> get changed => {
        for (final MapEntry(key: id, value: artist) in _artists.entries)
          if (_written.contains(id) || !_failed.contains(id)) id: artist,
      };
}

/// Counts the tracks whose files are written, which MP3s are not.
class _FileProgress {
  _FileProgress(Iterable<String> trackIds, Map<String, RipTrack> tracks)
      : _left = {
          for (final id in trackIds)
            if (tracks[id]?.filePath.toLowerCase().endsWith('.flac') ?? false)
              id,
        } {
    _total = _left.length;
  }

  final Set<String> _left;
  late final int _total;

  void finished(String trackId) => _left.remove(trackId);

  ({int done, int total}) get progress =>
      (done: _total - _left.length, total: _total);
}

/// Provider for the batch metadata edit state and notifier.
final batchMetadataEditProvider =
    NotifierProvider<BatchMetadataEditNotifier, BatchMetadataEditState>(
        () => BatchMetadataEditNotifier());
