import 'dart:async';
import 'dart:io';

import 'package:dart_accuraterip/dart_accuraterip.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/core/services/secure_bookmark_service.dart';
import 'package:mymediascanner/core/utils/file_access.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/core/utils/flac_reader.dart';
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/core/utils/mp3_reader.dart';
import 'package:mymediascanner/domain/usecases/edit_rip_metadata_usecase.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:audio_defect_detector/audio_defect_detector.dart';
import 'package:mymediascanner/domain/usecases/analyse_rip_quality_usecase.dart';
import 'package:mymediascanner/domain/usecases/match_rips_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_rip_library_usecase.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stream of all non-deleted rip albums.
final allRipAlbumsProvider = StreamProvider<List<RipAlbum>>((ref) {
  return ref.watch(ripLibraryRepositoryProvider).watchAll();
});

/// Stream of the rip album linked to a specific media item.
final ripAlbumForItemProvider =
    StreamProvider.family<RipAlbum?, String>((ref, mediaItemId) {
  return ref.watch(ripLibraryRepositoryProvider).watchByMediaItemId(mediaItemId);
});

/// Tracks for a specific rip album.
final ripTracksProvider =
    FutureProvider.family<List<RipTrack>, String>((ref, ripAlbumId) {
  return ref.watch(ripLibraryRepositoryProvider).getTracksForAlbum(ripAlbumId);
});

/// Raw metadata tags read from an audio file (FLAC Vorbis Comments or MP3 ID3).
/// Keyed by file path. Returns all tag key-value pairs.
final trackRawTagsProvider =
    FutureProvider.family<Map<String, String>, String>((ref, filePath) async {
  final ext = filePath.toLowerCase();
  if (ext.endsWith('.flac')) {
    final meta = await FlacReader.readMetadata(filePath);
    return meta?.rawTags ?? {};
  } else if (ext.endsWith('.mp3')) {
    final meta = await Mp3Reader.readMetadata(filePath);
    if (meta == null) return {};
    // Build a tag map from Mp3Metadata fields
    return {
      if (meta.title != null) 'TITLE': meta.title!,
      if (meta.artist != null) 'ARTIST': meta.artist!,
      if (meta.albumArtist != null) 'ALBUMARTIST': meta.albumArtist!,
      if (meta.album != null) 'ALBUM': meta.album!,
      if (meta.trackNumber != null) 'TRACKNUMBER': meta.trackNumber.toString(),
      if (meta.totalTracks != null) 'TOTALTRACKS': meta.totalTracks.toString(),
      if (meta.discNumber != null) 'DISCNUMBER': meta.discNumber.toString(),
      if (meta.barcode != null) 'BARCODE': meta.barcode!,
    };
  }
  return {};
});

/// Set of media item IDs that have linked rip albums.
final rippedItemIdsProvider = StreamProvider<Set<String>>((ref) {
  return ref.watch(ripLibraryRepositoryProvider).watchRippedMediaItemIds();
});

/// The configured FLAC library root path, stored in SharedPreferences
/// (it is not a secret, and Keychain-backed secure storage does not
/// survive relaunches of ad-hoc-signed macOS debug builds).
const _ripLibraryPathKey = 'rip_library_path';

/// Security-scoped bookmark for the library root (sandboxed macOS only).
const _ripLibraryBookmarkKey = 'rip_library_bookmark';

/// Bridges to the platform's security-scoped bookmark support.
final secureBookmarkServiceProvider = Provider<SecureBookmarkService>((ref) {
  return MacosSecureBookmarkService();
});

final ripLibraryPathProvider =
    AsyncNotifierProvider<RipLibraryPathNotifier, String?>(
  RipLibraryPathNotifier.new,
);

class RipLibraryPathNotifier extends AsyncNotifier<String?> {
  SharedPreferences? _prefs;

  Future<SharedPreferences> get _instance async =>
      _prefs ??= await SharedPreferences.getInstance();

  @override
  Future<String?> build() async {
    final prefs = await _instance;
    var path = prefs.getString(_ripLibraryPathKey);
    if (path == null) {
      // Legacy migration: the path used to live in secure storage, but
      // Keychain-backed values do not survive relaunches on macOS debug
      // builds (the ad-hoc signature changes each rebuild and breaks
      // the ACL match) — and a folder path is not a secret anyway.
      final legacy = await ref
          .read(secureStorageProvider)
          .read(key: _ripLibraryPathKey);
      if (legacy != null) {
        await prefs.setString(_ripLibraryPathKey, legacy);
        path = legacy;
      }
    }
    if (path != null) unawaited(_deleteLegacyPath());
    return path;
  }

  /// Deletes the secure-storage copy of the path, which earlier versions
  /// left behind when they migrated it. Not worth reporting if it fails,
  /// as it is tried again on the next launch.
  Future<void> _deleteLegacyPath() async {
    try {
      await ref.read(secureStorageProvider).delete(key: _ripLibraryPathKey);
    } on Exception catch (e) {
      debugPrint('Could not delete the old rip library path: $e');
    }
  }

  /// Stores a manually typed path. A typed path carries no sandbox
  /// grant, so any bookmark for a previous folder is dropped.
  Future<void> setPath(String path) async {
    final prefs = await _instance;
    final previous = prefs.getString(_ripLibraryPathKey);
    if (previous != path) {
      await prefs.remove(_ripLibraryBookmarkKey);
    }
    await prefs.setString(_ripLibraryPathKey, path);
    ref.invalidateSelf();
  }

  /// Stores a path the user chose in the native folder picker and
  /// captures a security-scoped bookmark while the picker's grant is
  /// still live, so the folder stays readable after an app restart.
  Future<void> setPickedPath(String path) async {
    final prefs = await _instance;
    final service = ref.read(secureBookmarkServiceProvider);
    if (service.isAvailable) {
      final bookmark = await service.createBookmark(path);
      if (bookmark != null) {
        await prefs.setString(_ripLibraryBookmarkKey, bookmark);
      } else {
        await prefs.remove(_ripLibraryBookmarkKey);
      }
    }
    await prefs.setString(_ripLibraryPathKey, path);
    ref.invalidateSelf();
  }
}

/// Whether the app can read the rip library folder.
enum RipLibraryAccess {
  available,

  /// Not there: its drive is unplugged, or it was moved or deleted.
  missing,

  /// There, but the app may not read it. On macOS the grant that came with
  /// choosing the folder is gone, or the path was typed.
  denied,
}

/// Whether the rip library folder can be read right now. Available when no
/// folder has been chosen, as there is nothing to report.
final ripLibraryAccessProvider =
    AsyncNotifierProvider<RipLibraryAccessNotifier, RipLibraryAccess>(
  RipLibraryAccessNotifier.new,
);

class RipLibraryAccessNotifier extends AsyncNotifier<RipLibraryAccess> {
  bool _allowMounting = true;

  @override
  Future<RipLibraryAccess> build() async {
    final allowMounting = _allowMounting;
    _allowMounting = true;

    final service = ref.watch(secureBookmarkServiceProvider);
    // Notice a drive being connected or ejected, but don't mount one the
    // user has just ejected. A check that may mount and is still running
    // starts over as it was: the event may be about another drive.
    var checking = true;
    final volumes = service.volumesChanged.listen((_) {
      _allowMounting = checking && allowMounting;
      ref.invalidateSelf();
    });
    ref.onDispose(volumes.cancel);

    try {
      final path = await ref.watch(ripLibraryPathProvider.future);
      if (path == null || path.isEmpty) return RipLibraryAccess.available;
      final access = await _probe(path);
      if (access == RipLibraryAccess.available || !service.isAvailable) {
        return access;
      }
      await _restore(service, allowMounting: allowMounting);
      // Checked rather than taken from the bookmark, which follows a folder
      // that was renamed or moved while the stored path does not.
      return await _probe(path);
    } finally {
      checking = false;
    }
  }

  /// Checks again, mounting the folder's volume if macOS can.
  /// Returns whether the folder can now be read.
  Future<bool> retry() async {
    ref.invalidateSelf();
    return await future == RipLibraryAccess.available;
  }

  /// On sandboxed macOS, re-arms the security-scoped grant captured when
  /// the user last picked the folder, which ends with the process. A
  /// bookmark that fails is kept, as it works again once an unplugged
  /// drive is back.
  Future<void> _restore(
    SecureBookmarkService service, {
    required bool allowMounting,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final bookmark = prefs.getString(_ripLibraryBookmarkKey);
    if (bookmark == null) return;
    final String? current;
    try {
      current = await service
          .startAccess(bookmark, allowMounting: allowMounting)
          .timeout(fileAccessTimeout);
    } on TimeoutException {
      return;
    }
    if (current != null &&
        current != bookmark &&
        // Not if the user has chosen another folder meanwhile.
        prefs.getString(_ripLibraryBookmarkKey) == bookmark) {
      // macOS flagged the blob as stale and issued a fresh one.
      await prefs.setString(_ripLibraryBookmarkKey, current);
    }
  }

  Future<RipLibraryAccess> _probe(String path) async {
    try {
      await Directory(path).list().isEmpty.timeout(fileAccessTimeout);
      return RipLibraryAccess.available;
    } on PathAccessException {
      return RipLibraryAccess.denied;
    } on FileSystemException {
      return RipLibraryAccess.missing;
    } on TimeoutException {
      return RipLibraryAccess.missing;
    }
  }
}

/// Scan state for the rip library scanner.
enum RipScanStatus { idle, scanning, complete }

class RipScanState {
  const RipScanState({
    this.status = RipScanStatus.idle,
    this.albumsScanned = 0,
    this.totalDirectories = 0,
    this.currentDirectory = '',
    this.matchedCount = 0,
    this.error,
  });

  final RipScanStatus status;
  final int albumsScanned;
  final int totalDirectories;
  final String currentDirectory;
  final int matchedCount;
  final String? error;

  RipScanState copyWith({
    RipScanStatus? status,
    int? albumsScanned,
    int? totalDirectories,
    String? currentDirectory,
    int? matchedCount,
    String? error,
  }) =>
      RipScanState(
        status: status ?? this.status,
        albumsScanned: albumsScanned ?? this.albumsScanned,
        totalDirectories: totalDirectories ?? this.totalDirectories,
        currentDirectory: currentDirectory ?? this.currentDirectory,
        matchedCount: matchedCount ?? this.matchedCount,
        error: error,
      );
}

final ripScanNotifierProvider =
    NotifierProvider<RipScanNotifier, RipScanState>(RipScanNotifier.new);

class RipScanNotifier extends Notifier<RipScanState> {
  @override
  RipScanState build() => const RipScanState();

  Future<void> startScan(String rootPath) async {
    if (state.status == RipScanStatus.scanning) return;

    state = const RipScanState(status: RipScanStatus.scanning);

    // Resolve the cover cache directory up front; on platforms or in
    // tests where the channel is unavailable, scan without artwork.
    String? coverCacheDir;
    try {
      final supportDir = await getApplicationSupportDirectory();
      coverCacheDir = '${supportDir.path}/rip_covers';
    } catch (_) {
      coverCacheDir = null;
    }

    try {
      final scanUseCase = ScanRipLibraryUseCase(
        repository: ref.read(ripLibraryRepositoryProvider),
      );

      await for (final progress
          in scanUseCase.execute(rootPath, coverCacheDir: coverCacheDir)) {
        state = state.copyWith(
          albumsScanned: progress.albumsScanned,
          totalDirectories: progress.totalDirectories,
          currentDirectory: progress.currentDirectory,
        );
      }

      // Run matching after scan
      final matchUseCase = MatchRipsUseCase(
        ripRepository: ref.read(ripLibraryRepositoryProvider),
        mediaItemRepository: ref.read(mediaItemRepositoryProvider),
      );
      final matchedCount = await matchUseCase.execute();

      state = state.copyWith(
        status: RipScanStatus.complete,
        matchedCount: matchedCount,
      );

      // Invalidate rip-related providers so UI updates
      ref.invalidate(rippedItemIdsProvider);
      ref.invalidate(ripTracksProvider);
      ref.invalidate(trackRawTagsProvider);
    } on FileSystemException catch (e) {
      // EPERM (1) is the sandboxed-macOS denial; EACCES (13) is a
      // plain filesystem permission problem. Either way the fix is to
      // (re-)grant access through the folder picker, so say that
      // instead of dumping the raw exception.
      const eperm = 1;
      const eacces = 13;
      final code = e.osError?.errorCode;
      final denied = code == eperm || code == eacces;
      state = state.copyWith(
        status: RipScanStatus.complete,
        error: denied
            ? 'Permission to read "$rootPath" was denied. Use '
                'Choose folder… next to the library path in Settings — '
                'choosing it there gives the app access to it.'
            : e.toString(),
      );
    } catch (e) {
      state = state.copyWith(
        status: RipScanStatus.complete,
        error: e.toString(),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Audio Quality Analysis providers (Phase B)
// ---------------------------------------------------------------------------

/// Secure storage key for the flac binary path override.
const _flacBinaryPathKey = 'flac_binary_path';

/// Secure storage key for click detection threshold.
const _clickSensitivityKey = 'click_detection_sensitivity';

/// Provider for the FLAC decoder instance.
final flacDecoderProvider = Provider<FlacDecoder>((ref) {
  final pathOverride =
      ref.watch(flacBinaryPathOverrideProvider).value;
  return FlacDecoder(
      binaryPath: (pathOverride != null && pathOverride.isNotEmpty)
          ? pathOverride
          : null);
});

/// Provider for the AccurateRip HTTP client.
///
/// The `dart_accuraterip` package has zero HTTP dependencies; we
/// supply a fetcher closure that runs the request through Dio, so
/// connection timeouts and the rest of the app's HTTP configuration
/// continue to apply.
final accurateRipClientProvider = Provider<AccurateRipClient>((ref) {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 15),
    responseType: ResponseType.bytes,
  ));
  return AccurateRipClient(
    fetch: (uri) async {
      final response = await dio.getUri<List<int>>(uri);
      if (response.statusCode == 404 || response.data == null) {
        return Uint8List(0);
      }
      return Uint8List.fromList(response.data!);
    },
  );
});

/// FLAC binary path override, stored in secure storage.
final flacBinaryPathOverrideProvider =
    AsyncNotifierProvider<FlacBinaryPathNotifier, String?>(
  FlacBinaryPathNotifier.new,
);

class FlacBinaryPathNotifier extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async {
    final storage = ref.watch(secureStorageProvider);
    return storage.read(key: _flacBinaryPathKey);
  }

  Future<void> setPath(String path) async {
    await ref.read(secureStorageProvider).write(
          key: _flacBinaryPathKey,
          value: path,
        );
    ref.invalidateSelf();
  }
}

/// Click detection sensitivity, stored in secure storage.
final clickDetectionSensitivityProvider =
    AsyncNotifierProvider<ClickDetectionSensitivityNotifier, Sensitivity>(
  ClickDetectionSensitivityNotifier.new,
);

class ClickDetectionSensitivityNotifier extends AsyncNotifier<Sensitivity> {
  @override
  Future<Sensitivity> build() async {
    final storage = ref.watch(secureStorageProvider);
    final String? stored;
    try {
      stored = await storage.read(key: _clickSensitivityKey);
    } catch (_) {
      // An analysis waits for this, and can do without it.
      return Sensitivity.medium;
    }
    return Sensitivity.values
            .where((s) => s.name == stored)
            .firstOrNull ??
        Sensitivity.medium;
  }

  Future<void> setSensitivity(Sensitivity value) async {
    await ref.read(secureStorageProvider).write(
          key: _clickSensitivityKey,
          value: value.name,
        );
    ref.invalidateSelf();
  }
}

/// State for the quality analysis process.
enum QualityAnalysisStatus { idle, analysing, complete }

class QualityAnalysisState {
  const QualityAnalysisState({
    this.status = QualityAnalysisStatus.idle,
    this.currentTrack = 0,
    this.totalTracks = 0,
    this.currentStep = '',
    this.error,
  });

  final QualityAnalysisStatus status;
  final int currentTrack;
  final int totalTracks;
  final String currentStep;
  final String? error;

  QualityAnalysisState copyWith({
    QualityAnalysisStatus? status,
    int? currentTrack,
    int? totalTracks,
    String? currentStep,
    String? error,
  }) =>
      QualityAnalysisState(
        status: status ?? this.status,
        currentTrack: currentTrack ?? this.currentTrack,
        totalTracks: totalTracks ?? this.totalTracks,
        currentStep: currentStep ?? this.currentStep,
        error: error,
      );
}

/// Notifier managing audio quality analysis per album.
final qualityAnalysisNotifierProvider =
    NotifierProvider<QualityAnalysisNotifier, QualityAnalysisState>(
  QualityAnalysisNotifier.new,
);

class QualityAnalysisNotifier extends Notifier<QualityAnalysisState> {
  @override
  QualityAnalysisState build() => const QualityAnalysisState();

  /// Run the quality analysis pipeline for [ripAlbumId].
  ///
  /// [decoderOverride] lets callers (typically the bulk-analysis path)
  /// substitute a different [FlacDecoder] for the duration of this call,
  /// e.g. the system `flac` CLI on desktop where it is much faster than
  /// the pure-Dart fallback. When omitted, the standard
  /// [flacDecoderProvider] is used.
  Future<void> analyse(
    String ripAlbumId, {
    FlacDecoder? decoderOverride,
  }) async {
    if (state.status == QualityAnalysisStatus.analysing) return;

    state = const QualityAnalysisState(
        status: QualityAnalysisStatus.analysing);

    try {
      // Wait for it, as only Settings reads it otherwise.
      final sensitivity =
          await ref.read(clickDetectionSensitivityProvider.future);

      final useCase = AnalyseRipQualityUseCase(
        repository: ref.read(ripLibraryRepositoryProvider),
        flacDecoder: decoderOverride ?? ref.read(flacDecoderProvider),
        accurateRipClient: ref.read(accurateRipClientProvider),
        sensitivity: sensitivity,
      );

      var failedTracks = 0;
      await for (final progress in useCase.execute(ripAlbumId)) {
        failedTracks = progress.failedTracks;
        state = state.copyWith(
          currentTrack: progress.currentTrack,
          totalTracks: progress.totalTracks,
          currentStep: progress.currentStep,
        );
      }

      // Decode failures are non-fatal per track, but completing silently
      // leaves the user staring at unchanged "?" statuses — say what
      // happened instead.
      state = state.copyWith(
        status: QualityAnalysisStatus.complete,
        error: failedTracks > 0
            ? '$failedTracks of ${state.totalTracks} tracks could not be '
                'decoded, so their quality was not analysed.'
            : null,
      );

      // Invalidate track data so UI refreshes
      ref.invalidate(ripTracksProvider);
    } catch (e) {
      state = state.copyWith(
        status: QualityAnalysisStatus.complete,
        error: e.toString(),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Metadata editing providers
// ---------------------------------------------------------------------------

/// Provider for the [MetaflacWriter] instance.
///
/// Uses the pure-Dart `dart_metaflac` package, so no external binary is
/// required.
final metaflacWriterProvider =
    Provider<MetaflacWriter>((ref) => const MetaflacWriter());

/// State for rip metadata editing operations.
enum RipMetadataEditStatus { idle, saving, saved, error }

class RipMetadataEditState {
  const RipMetadataEditState({
    this.status = RipMetadataEditStatus.idle,
    this.error,
  });

  final RipMetadataEditStatus status;
  final String? error;

  RipMetadataEditState copyWith({
    RipMetadataEditStatus? status,
    String? error,
  }) =>
      RipMetadataEditState(
        status: status ?? this.status,
        error: error,
      );
}

/// Notifier managing rip metadata editing (writing tags to FLAC files).
final ripMetadataEditNotifierProvider =
    NotifierProvider<RipMetadataEditNotifier, RipMetadataEditState>(
  RipMetadataEditNotifier.new,
);

class RipMetadataEditNotifier extends Notifier<RipMetadataEditState> {
  Future<void> _lastSave = Future.value();

  @override
  RipMetadataEditState build() => const RipMetadataEditState();

  /// Returns what went wrong, or null if everything was saved.
  Future<String?> saveAlbumMetadata({
    required RipAlbum album,
    required List<RipTrack> tracks,
    String? artist,
    String? albumTitle,
  }) =>
      _save((useCase) async {
        try {
          await useCase.editAlbumMetadata(
            album: album,
            tracks: tracks,
            artist: artist,
            albumTitle: albumTitle,
          );
        } finally {
          // Some of the files may have been written even if it failed.
          for (final track in tracks) {
            ref.invalidate(trackRawTagsProvider(track.filePath));
          }
        }
        ref.invalidate(allRipAlbumsProvider);
      });

  /// Returns what went wrong, or null if the title was saved.
  Future<String?> saveTrackTitle({
    required RipTrack track,
    required String? title,
  }) =>
      _save((useCase) async {
        await useCase.editTrackTitle(track: track, title: title);
        ref.invalidate(ripTracksProvider(track.ripAlbumId));
        ref.invalidate(trackRawTagsProvider(track.filePath));
      });

  /// Runs [save] once the saves before it have finished, as another album's
  /// may still be running.
  Future<String?> _save(Future<void> Function(EditRipMetadataUseCase) save) {
    final result = _lastSave.then((_) async {
      state = const RipMetadataEditState(status: RipMetadataEditStatus.saving);
      try {
        await save(EditRipMetadataUseCase(
          repository: ref.read(ripLibraryRepositoryProvider),
          writer: ref.read(metaflacWriterProvider),
        ));
        state = const RipMetadataEditState(status: RipMetadataEditStatus.saved);
        return null;
      } catch (e) {
        state = RipMetadataEditState(
          status: RipMetadataEditStatus.error,
          error: e.toString(),
        );
        return e.toString();
      }
    });
    _lastSave = result;
    return result;
  }

  void reset() {
    state = const RipMetadataEditState();
  }
}
