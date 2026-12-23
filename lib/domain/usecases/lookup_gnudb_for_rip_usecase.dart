/// Orchestrates the GnuDB lookup flow for a single rip album.
///
/// The use case:
///
/// 1. Parses the album's CUE sheet to obtain per-track INDEX 01 offsets.
/// 2. Combines those with the length of each file to compute the LBA
///    frame offsets and leadout, from which the CDDB Disc ID is derived.
/// 3. Persists the Disc ID on the rip album.
/// 4. Checks the candidate cache (keyed by disc id) for a recent
///    response before hitting the network.
/// 5. Queries GnuDB. On single match, reads full metadata and returns it.
///    On multi match, reads each candidate (capped) and returns them.
///    On no-match or error, returns the corresponding sealed result.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';

import 'package:dart_cue/dart_cue.dart';
import 'package:mymediascanner/core/gnudb/cddb_disc_id_calculator.dart';
import 'package:mymediascanner/core/gnudb/cue_track_offsets.dart';
import 'package:mymediascanner/core/utils/flac_reader.dart';
import 'package:mymediascanner/domain/entities/gnudb_disc.dart';
import 'package:mymediascanner/domain/entities/gnudb_query_result.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_gnudb_candidate_cache.dart';
import 'package:mymediascanner/domain/repositories/i_gnudb_service.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';

export 'package:mymediascanner/domain/entities/gnudb_disc.dart'
    show GnudbCandidate;

/// Sealed result of [LookupGnudbForRipUseCase.execute].
sealed class GnudbLookupResult {
  const GnudbLookupResult();
}

class GnudbLookupSingle extends GnudbLookupResult {
  const GnudbLookupSingle(this.candidate);
  final GnudbCandidate candidate;
}

class GnudbLookupMulti extends GnudbLookupResult {
  const GnudbLookupMulti(this.candidates);
  final List<GnudbCandidate> candidates;
}

class GnudbLookupNoMatch extends GnudbLookupResult {
  const GnudbLookupNoMatch();
}

class GnudbLookupError extends GnudbLookupResult {
  const GnudbLookupError(this.message);
  final String message;
}

/// Maximum number of candidates we'll read from GnuDB on a multi-match.
const int _maxMultiCandidates = 5;

/// Pregap, in frames, conventionally added to track offsets to yield LBA.
const int _pregapFrames = 150;

/// Orchestrator for GnuDB metadata lookups keyed off a rip album's CUE.
class LookupGnudbForRipUseCase {
  LookupGnudbForRipUseCase({
    required this._api,
    required this._cache,
    required this._repository,
    required this._rootPath,
    CueFrameOffsetsLoader? loader,
    AudioFrameCounter? frameCounter,
  })  : _loader = loader ?? _defaultLoader,
        _frameCounter = frameCounter ?? _defaultFrameCounter;

  final IGnudbService _api;
  final IGnudbCandidateCache _cache;
  final IRipLibraryRepository _repository;
  final String _rootPath;
  final CueFrameOffsetsLoader _loader;
  final AudioFrameCounter _frameCounter;

  static Future<List<CueTrackOffset>> _defaultLoader(String path) async {
    final sheet = await parseCueFile(path);
    if (sheet == null) {
      throw FormatException('$path is missing or empty');
    }
    return cueTrackOffsets(sheet);
  }

  static Future<int?> _defaultFrameCounter(String path) async {
    final metadata = await FlacReader.readMetadata(path);
    final samples = metadata?.totalSamples;
    final sampleRate = metadata?.sampleRate;
    if (samples == null || sampleRate == null) return null;
    return samples * CddbDiscIdCalculator.framesPerSecond ~/ sampleRate;
  }

  /// Length in frames of the raw disc image at [path], or null when it is
  /// missing or is not a whole number of sectors.
  static Future<int?> _imageFrames(String path, int sectorBytes) async {
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.file) return null;
    return stat.size % sectorBytes == 0 ? stat.size ~/ sectorBytes : null;
  }

  /// Runs a GnuDB lookup for [album] using its CUE and the audio files
  /// that [tracks] point to.
  Future<GnudbLookupResult> execute({
    required RipAlbum album,
    required List<RipTrack> tracks,
  }) async {
    if (album.cueFilePath == null) {
      return const GnudbLookupError('Album has no CUE sheet');
    }
    if (tracks.isEmpty) {
      return const GnudbLookupError('Album has no tracks');
    }
    // Multi-disc albums are looked up against whatever the resolved CUE
    // represents (typically disc 1 of the set). When the CUE genuinely
    // describes the merged set, the computed disc ID won't match any
    // GnuDB release and the caller will see a normal "no match" result.

    // Tracks must be ordered by track number for correct offset assembly.
    final ordered = [...tracks]..sort(
        (a, b) => a.trackNumber.compareTo(b.trackNumber));

    final List<CueTrackOffset> cueOffsets;
    try {
      final resolvedCuePath = _resolveCuePath(album.cueFilePath!);
      cueOffsets = await _loader(resolvedCuePath);
    } on FormatException catch (e) {
      return GnudbLookupError('Failed to parse CUE sheet: ${e.message}');
    } catch (e) {
      return GnudbLookupError('Failed to parse CUE sheet: $e');
    }

    if (cueOffsets.isEmpty) {
      return const GnudbLookupError('CUE sheet contains no audio tracks');
    }
    if (cueOffsets.length != ordered.length) {
      return GnudbLookupError(
          'CUE has ${cueOffsets.length} tracks but album has ${ordered.length}');
    }

    final _DiscLayout layout;
    try {
      layout = await _buildLayout(cueOffsets, ordered);
    } on FormatException catch (e) {
      return GnudbLookupError(e.message);
    }
    final discId = CddbDiscIdCalculator.calculate(
      frameOffsets: layout.lbaOffsets,
      leadoutFrame: layout.leadoutFrame,
    );

    await _repository.updateGnudbDiscId(album.id, discId);

    // Cache fast path.
    final cached = await _readCached(discId);
    if (cached != null) return cached;

    final query = await _api.query(
      discId: discId,
      frameOffsets: layout.lbaOffsets,
      totalSeconds: layout.totalSeconds,
    );

    switch (query) {
      case GnudbQueryNoMatch():
        return const GnudbLookupNoMatch();
      case GnudbQueryError(:final code, :final message):
        return GnudbLookupError(
            'GnuDB server returned $code: $message');
      case GnudbQuerySingle(:final match):
        final disc = await _api.read(
            category: match.category, discId: match.discId);
        if (disc == null) {
          return const GnudbLookupError('GnuDB read returned no data');
        }
        final candidate = GnudbCandidate(
          discId: match.discId,
          category: match.category,
          disc: disc,
        );
        await _cache.write(discId, [candidate]);
        return GnudbLookupSingle(candidate);
      case GnudbQueryMulti(:final matches):
        if (matches.isEmpty) return const GnudbLookupNoMatch();
        final candidates = <GnudbCandidate>[];
        for (final m in matches.take(_maxMultiCandidates)) {
          final disc = await _api.read(
              category: m.category, discId: m.discId);
          if (disc != null) {
            candidates.add(GnudbCandidate(
              discId: m.discId,
              category: m.category,
              disc: disc,
            ));
          }
        }
        if (candidates.isEmpty) {
          return const GnudbLookupNoMatch();
        }
        await _cache.write(discId, candidates);
        return GnudbLookupMulti(candidates);
    }
  }

  String _resolveCuePath(String cueRelativePath) {
    // Match the rip scanner's semantics: paths are stored relative to the
    // library root, with forward slashes for stable on-disk records.
    if (cueRelativePath.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(cueRelativePath)) {
      return cueRelativePath;
    }
    final sep = _rootPath.endsWith('/') || _rootPath.endsWith(r'\') ? '' : '/';
    return '$_rootPath$sep$cueRelativePath';
  }

  /// Places every track on the disc using the exact length of each audio
  /// file. Track durations are no use here: a scan leaves the last track
  /// of every FILE without one, and they are rounded to milliseconds
  /// (#158).
  ///
  /// Throws a [FormatException] when a file cannot be read or ends before
  /// one of its tracks starts, or when the tracks are out of order.
  Future<_DiscLayout> _buildLayout(
      List<CueTrackOffset> cueOffsets, List<RipTrack> ordered) async {
    final lbaOffsets = <int>[];
    var precedingFrames = 0;

    var i = 0;
    while (i < cueOffsets.length) {
      final cueFile = cueOffsets[i].filePath;
      final audioPath = ordered[i].filePath;
      final sectorBytes = cueOffsets[i].sectorBytes;
      final fileFrames = sectorBytes == null
          ? await _frameCounter(audioPath)
          : await _imageFrames(audioPath, sectorBytes);
      if (fileFrames == null) {
        throw FormatException('Could not read the length of $audioPath as a '
            '${sectorBytes == null ? 'FLAC file' : 'disc image'}');
      }
      for (; i < cueOffsets.length && cueOffsets[i].filePath == cueFile; i++) {
        if (cueOffsets[i].sectorBytes != sectorBytes) {
          throw FormatException(
              '$audioPath holds tracks with different sector sizes');
        }
        final offset = cueOffsets[i].inFileFrameOffset;
        if (offset >= fileFrames) {
          throw FormatException('$audioPath ends before track '
              '${cueOffsets[i].trackNumber} starts');
        }
        precedingFrames += cueOffsets[i].gapFrames;
        final lbaOffset = _pregapFrames + precedingFrames + offset;
        if (lbaOffsets.isNotEmpty && lbaOffset <= lbaOffsets.last) {
          throw FormatException('Track ${cueOffsets[i].trackNumber} does not '
              'start after the track before it in the CUE sheet');
        }
        lbaOffsets.add(lbaOffset);
      }
      precedingFrames += fileFrames;
    }

    final leadoutFrame = _pregapFrames + precedingFrames;
    return _DiscLayout(
      lbaOffsets: lbaOffsets,
      leadoutFrame: leadoutFrame,
      totalSeconds: leadoutFrame ~/ CddbDiscIdCalculator.framesPerSecond,
    );
  }

  Future<GnudbLookupResult?> _readCached(String discId) async {
    final candidates = await _cache.read(discId);
    if (candidates == null) return null;
    if (candidates.isEmpty) return const GnudbLookupNoMatch();
    if (candidates.length == 1) return GnudbLookupSingle(candidates.first);
    return GnudbLookupMulti(candidates);
  }
}

/// Allows tests to inject an in-memory CUE offsets source.
typedef CueFrameOffsetsLoader = Future<List<CueTrackOffset>> Function(
    String resolvedPath);

/// Returns the length of the audio file at a path in CD frames (1/75 s),
/// or null when it cannot be read.
typedef AudioFrameCounter = Future<int?> Function(String filePath);

class _DiscLayout {
  const _DiscLayout({
    required this.lbaOffsets,
    required this.leadoutFrame,
    required this.totalSeconds,
  });
  final List<int> lbaOffsets;
  final int leadoutFrame;
  final int totalSeconds;
}
