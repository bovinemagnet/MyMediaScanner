/// Use case for analysing the audio quality of ripped FLAC tracks.
///
/// Implements a three-tier analysis pipeline:
/// 1. Parse rip log files (cheapest)
/// 2. Query AccurateRip database
/// 3. Statistical defect detection — clicks, pops, clipping, and
///    dropouts via [package:audio_defect_detector] (most expensive)
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dart_accuraterip/dart_accuraterip.dart' as ar;
import 'package:audio_defect_detector/audio_defect_detector.dart' as add;
import 'package:dart_rip_log/dart_rip_log.dart' as rl;
import 'package:mymediascanner/core/utils/file_access.dart' as file_access;
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/core/utils/flac_reader.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';

/// Progress update emitted during quality analysis.
class QualityAnalysisProgress {
  const QualityAnalysisProgress({
    required this.currentTrack,
    required this.totalTracks,
    required this.currentStep,
    this.failedTracks = 0,
  });

  final int currentTrack;
  final int totalTracks;
  final String currentStep;

  /// Number of tracks that could not be analysed (e.g. decode failures).
  ///
  /// Carried on every event so the final one always holds the total;
  /// callers surface it to the user instead of completing silently.
  final int failedTracks;
}

/// Signature for executing a CPU-bound computation off the main thread.
///
/// Defaults to [Isolate.run]; tests inject a synchronous runner so they
/// can drive the FLAC-decode, AccurateRip, and click-detection paths
/// without spinning up real isolates (closures captured in tests reach
/// into mocks that are not isolate-safe).
typedef IsolateRunner = Future<R> Function<R>(
    FutureOr<R> Function() computation);

/// Signature for reading FLAC metadata from a file path.
///
/// Defaults to [FlacReader.readMetadata]; tests inject a fake that
/// returns synthetic [FlacMetadata] for known fake paths so they can
/// drive the AccurateRip query path (which requires non-zero per-track
/// sample counts) without writing real FLAC files to disk.
typedef FlacMetadataReader = Future<FlacMetadata?> Function(String filePath);

/// Signature for the audio defect detection step.
///
/// Defaults to a thin wrapper around [add.analysePcm]; tests inject a
/// fake that returns a curated [add.AnalysisResult] so the per-DefectType
/// partition can be verified deterministically without having to craft
/// PCM data that produces clicks/pops/clipping/dropouts in the real
/// detector.
typedef DefectDetector = add.AnalysisResult Function(
  Uint8List pcmData, {
  required add.PcmFormat format,
  required add.DetectorConfig config,
});

/// Samples per channel in one CD sector (1/75 s).
const int _samplesPerSector = 588;

/// Analyses the audio quality of all tracks in a rip album.
class AnalyseRipQualityUseCase {
  AnalyseRipQualityUseCase({
    required this._repository,
    required this._flacDecoder,
    required ar.AccurateRipClient accurateRipClient,
    this.sensitivity = add.Sensitivity.medium,
    IsolateRunner? isolateRunner,
    FlacMetadataReader? flacMetadataReader,
    DefectDetector? defectDetector,
    Future<bool> Function(String path)? canReadFile,
  })  : _arClient = accurateRipClient,
        _isolateRunner = isolateRunner ?? _defaultIsolateRunner,
        _metadataReader = flacMetadataReader ?? FlacReader.readMetadata,
        _defectDetector = defectDetector ?? _defaultDefectDetector,
        _canReadFile = canReadFile ?? file_access.canReadFile;

  static Future<R> _defaultIsolateRunner<R>(
          FutureOr<R> Function() computation) =>
      Isolate.run(computation);

  static add.AnalysisResult _defaultDefectDetector(
    Uint8List pcmData, {
    required add.PcmFormat format,
    required add.DetectorConfig config,
  }) =>
      add.analysePcm(pcmData, format: format, config: config);

  final IRipLibraryRepository _repository;
  final FlacDecoder _flacDecoder;
  final ar.AccurateRipClient _arClient;
  final add.Sensitivity sensitivity;
  final IsolateRunner _isolateRunner;
  final FlacMetadataReader _metadataReader;
  final DefectDetector _defectDetector;
  final Future<bool> Function(String path) _canReadFile;

  /// Execute the analysis pipeline for the given album.
  ///
  /// Yields [QualityAnalysisProgress] updates as each track is processed.
  Stream<QualityAnalysisProgress> execute(String ripAlbumId) async* {
    final tracks = await _repository.getTracksForAlbum(ripAlbumId);
    if (tracks.isEmpty) return;

    // Track results are buffered and written in one transaction when the
    // album is done or the analysis stops early: every commit re-runs the
    // library-wide track streams, so one commit per track made a batch
    // analysis crawl on a large library. The buffer holds plain values,
    // not closures, so nothing in this generator's frames captures the
    // repository for the isolate closures below to drag along.
    final pending = <_QualityWrite>[];
    try {
      yield* _analyse(tracks, pending);
    } finally {
      if (pending.isNotEmpty) await _flush(pending);
    }
  }

  /// Writes [pending] in order, in one transaction. Order matters: a later
  /// write may refine a track that the rip-log step already wrote.
  Future<void> _flush(List<_QualityWrite> pending) {
    final repository = _repository;
    return repository.runInTransaction(() async {
      for (final w in pending) {
        await repository.updateTrackQuality(
          w.trackId,
          arStatus: w.arStatus,
          arConfidence: w.arConfidence,
          arCrcV1: w.arCrcV1,
          arCrcV2: w.arCrcV2,
          peakLevel: w.peakLevel,
          trackQuality: w.trackQuality,
          copyCrc: w.copyCrc,
          clickCount: w.clickCount,
          popCount: w.popCount,
          clippingCount: w.clippingCount,
          dropoutCount: w.dropoutCount,
          defectConfidence: w.defectConfidence,
          ripLogSource: w.ripLogSource,
          qualityCheckedAt: w.qualityCheckedAt,
        );
      }
    });
  }

  Stream<QualityAnalysisProgress> _analyse(
    List<RipTrack> tracks,
    List<_QualityWrite> pending,
  ) async* {

    final totalTracks = tracks.length;

    // Rip logs and AccurateRip know single discs, so both are matched per
    // disc of the album (#165, #187). Tracks come ordered by disc and track.
    final discs = <int, List<RipTrack>>{};
    for (final track in tracks) {
      (discs[track.discNumber] ??= []).add(track);
    }

    // Step 1: Try to parse the rip log files
    yield QualityAnalysisProgress(
      currentTrack: 0,
      totalTracks: totalTracks,
      currentStep: 'Parsing log',
    );

    final logResults = await _matchLogs(discs.values.toList());
    final now = DateTime.now().millisecondsSinceEpoch;

    // Apply log results where tracks were accurately ripped
    final tracksNeedingAnalysis = <RipTrack>[];
    for (final track in tracks) {
      final logResult = logResults[track.id];

      if (logResult != null &&
          logResult.accurateRipStatus == rl.AccurateRipStatus.verified) {
        pending.add(_QualityWrite(
          track.id,
          arStatus: 'verified',
          arConfidence: logResult.accurateRipConfidence,
          arCrcV1: logResult.accurateRipCrcV1,
          arCrcV2: logResult.accurateRipCrcV2,
          peakLevel: logResult.peakLevel,
          trackQuality: logResult.trackQuality,
          copyCrc: logResult.copyCrc,
          ripLogSource: logResult.logFormat.name.toUpperCase(),
          qualityCheckedAt: now,
        ));
      } else if (logResult != null) {
        // Log exists but track not verified — still save log data, continue
        pending.add(_QualityWrite(
          track.id,
          peakLevel: logResult.peakLevel,
          trackQuality: logResult.trackQuality,
          copyCrc: logResult.copyCrc,
          ripLogSource: logResult.logFormat.name.toUpperCase(),
        ));
        tracksNeedingAnalysis.add(track);
      } else {
        tracksNeedingAnalysis.add(track);
      }
    }

    if (tracksNeedingAnalysis.isEmpty) return;

    // Step 2: Check flac availability
    final flacAvailable = await _flacDecoder.isAvailable();
    if (!flacAvailable) {
      // Cannot decode — mark all remaining as not_checked
      for (final track in tracksNeedingAnalysis) {
        pending.add(_QualityWrite(
          track.id,
          arStatus: 'not_checked',
          qualityCheckedAt: now,
        ));
      }
      return;
    }

    // Query AccurateRip once for each disc that still needs analysis
    final arResults = <int, ar.AccurateRipDiscResult?>{};
    for (final track in tracksNeedingAnalysis) {
      final discNumber = track.discNumber;
      if (arResults.containsKey(discNumber)) continue;
      arResults[discNumber] = null;

      final sampleCounts = await _readSampleCounts(discs[discNumber]!);
      if (sampleCounts.contains(0)) continue;

      yield QualityAnalysisProgress(
        currentTrack: 0,
        totalTracks: totalTracks,
        currentStep: 'Checking AccurateRip',
      );

      try {
        final discId =
            ar.AccurateRipDiscId.fromTrackSampleCounts(sampleCounts);
        arResults[discNumber] = await _arClient.queryDisc(discId);
      } catch (_) {
        // AccurateRip query failed — continue with click detection
      }
    }

    // Process each track that needs analysis
    final pcmReader = _TrackPcmReader(_flacDecoder, _metadataReader);
    var failedTracks = 0;
    for (var i = 0; i < tracksNeedingAnalysis.length; i++) {
      final track = tracksNeedingAnalysis[i];
      final disc = discs[track.discNumber]!;
      final discIndex = disc.indexOf(track);
      final isFirst = discIndex == 0;
      final isLast = discIndex == disc.length - 1;

      yield QualityAnalysisProgress(
        currentTrack: i + 1,
        totalTracks: totalTracks,
        currentStep: 'Decoding track ${track.trackNumber}',
      );

      final Uint8List pcmData;
      final add.PcmFormat format;
      try {
        // Decode without _isolateRunner: the decoder already runs in its
        // own isolate. Wrapping it in another _isolateRunner created the
        // closure inside this async* frame, which dragged the
        // generator's _AsyncCompleter into the isolate spawn message —
        // an unsendable object — so every decode failed instantly.
        (pcmData, format) =
            await pcmReader.read(track, _imageSpan(track, disc));
      } catch (_) {
        // Decode failed — stamp the track so re-analysis stays possible
        // and count the failure so it reaches the UI via the final
        // progress event rather than vanishing silently.
        failedTracks++;
        // A file out of reach (its drive unplugged, say) tells us nothing about
        // the rip, so leave the track as it was, still to be analysed.
        if (!await _canReadFile(track.filePath)) continue;
        pending.add(_QualityWrite(
          track.id,
          arStatus: 'not_checked',
          qualityCheckedAt: now,
        ));
        continue;
      }

      // Compute AR CRCs in isolate
      yield QualityAnalysisProgress(
        currentTrack: i + 1,
        totalTracks: totalTracks,
        currentStep: 'Computing checksums for track ${track.trackNumber}',
      );

      final crcResults = await _isolateRunner(() {
        final v1 = ar.computeArV1(pcmData,
            isFirstTrack: isFirst, isLastTrack: isLast);
        final v2 = ar.computeArV2(pcmData,
            isFirstTrack: isFirst, isLastTrack: isLast);
        return (v1, v2);
      });

      final crcV1 = crcResults.$1;
      final crcV2 = crcResults.$2;

      // Check against AccurateRip results. AccurateRip numbers a disc's
      // tracks from 1, whereas a set may be numbered straight through.
      final arResult = arResults[track.discNumber];
      if (arResult != null) {
        final arTrack = arResult.tracks
            .where((t) => t.trackNumber == discIndex + 1)
            .firstOrNull;

        if (arTrack != null) {
          // AccurateRip entries carry a single CRC without a v1/v2 label;
          // let the entry match itself against both locally computed CRCs.
          final match = arTrack.entries
              .where((e) => e.matches(computedV1: crcV1, computedV2: crcV2))
              .firstOrNull;

          final v1Hex =
              crcV1.toRadixString(16).padLeft(8, '0').toUpperCase();
          final v2Hex =
              crcV2.toRadixString(16).padLeft(8, '0').toUpperCase();

          if (match != null) {
            pending.add(_QualityWrite(
              track.id,
              arStatus: 'verified',
              arConfidence: match.confidence,
              arCrcV1: v1Hex,
              arCrcV2: v2Hex,
              qualityCheckedAt: now,
            ));
            continue;
          } else {
            // CRC mismatch — all entries checked, none match
            pending.add(_QualityWrite(
              track.id,
              arStatus: 'mismatch',
              arCrcV1: v1Hex,
              arCrcV2: v2Hex,
              qualityCheckedAt: now,
            ));
            continue;
          }
        }
      }

      // Step 3: No AR data — run defect detection
      yield QualityAnalysisProgress(
        currentTrack: i + 1,
        totalTracks: totalTracks,
        currentStep: 'Detecting defects on track ${track.trackNumber}',
      );

      // Capture the detector and sensitivity for the isolate closure so
      // we don't reach back through `this` once we cross the isolate
      // boundary.
      final detector = _defectDetector;
      final detectorSensitivity = sensitivity;
      final detectionResult = await _isolateRunner(() {
        return detector(
          pcmData,
          format: format,
          config: add.DetectorConfig(sensitivity: detectorSensitivity),
        );
      });

      // Partition defects by DefectType. Initialising every type to 0
      // means tracks with no detections of a given type record an
      // explicit zero rather than NULL, so UI predicates can treat
      // "checked" as "non-null".
      final byType = <add.DefectType, int>{
        for (final type in add.DefectType.values) type: 0,
      };
      for (final defect in detectionResult.defects) {
        byType[defect.type] = (byType[defect.type] ?? 0) + 1;
      }

      pending.add(_QualityWrite(
        track.id,
        arStatus: 'not_found',
        clickCount: byType[add.DefectType.click] ?? 0,
        popCount: byType[add.DefectType.pop] ?? 0,
        clippingCount: byType[add.DefectType.clipping] ?? 0,
        dropoutCount: byType[add.DefectType.dropout] ?? 0,
        defectConfidence: detectionResult.aggregateConfidence,
        qualityCheckedAt: now,
      ));
    }

    // Final event so callers always see the failure tally, even when the
    // last track failed and never produced a step-specific event.
    yield QualityAnalysisProgress(
      currentTrack: totalTracks,
      totalTracks: totalTracks,
      currentStep: 'Complete',
      failedTracks: failedTracks,
    );
  }

  /// Reads the sample count of each track of [disc], with 0 for a track
  /// whose length is unknown or that is not CD audio.
  Future<List<int>> _readSampleCounts(List<RipTrack> disc) async {
    final fileLengths = <String, int>{};
    final sampleCounts = <int>[];
    for (final track in disc) {
      final fileLength =
          fileLengths[track.filePath] ??= await _readFileLength(track.filePath);
      final span = _imageSpan(track, disc);
      final start = (span?.start ?? 0) * _samplesPerSector;
      final endSector = span?.end;
      final end =
          endSector == null ? fileLength : endSector * _samplesPerSector;
      sampleCounts.add(start < end && end <= fileLength ? end - start : 0);
    }
    return sampleCounts;
  }

  /// Reads the sample count of the file at [path], or 0 when it is unknown
  /// or the file is not CD audio, which no disc ID can describe (#166).
  Future<int> _readFileLength(String path) async {
    final metadata = await _metadataReader(path);
    if (metadata != null && !metadata.isCdAudio) return 0;
    // The duration is a fallback for a STREAMINFO without totalSamples.
    return metadata?.totalSamples ??
        ((metadata?.durationMs ?? 0) * 44100) ~/ 1000;
  }

  /// The part of its file that [track] covers, or null when no other track
  /// of [disc] shares the file, which is then analysed whole.
  static _SectorSpan? _imageSpan(RipTrack track, List<RipTrack> disc) {
    if (disc.where((t) => t.filePath == track.filePath).length < 2) return null;
    final endMs = track.endMs;
    return (
      start: _sectorAt(track.startMs ?? 0),
      end: endMs == null ? null : _sectorAt(endMs),
    );
  }

  /// The sector (1/75 s) at [ms], a CUE position rounded down to
  /// milliseconds. Rounding to the nearest sector recovers the exact
  /// position; one sample off, no AccurateRip checksum would match (#163).
  static int _sectorAt(int ms) => (ms * 75 + 500) ~/ 1000;

  /// Finds the rip log entry for each track of [discs], keyed by track ID.
  ///
  /// The only disc of an album takes the first log, matched by track
  /// number. With more discs, a log counts only for the disc whose track
  /// lengths it lists: used for another disc, it would mark tracks as
  /// verified that nobody checked (#187).
  Future<Map<String, rl.RipLogTrack>> _matchLogs(
      List<List<RipTrack>> discs) async {
    final logs = await _readLogs(File(discs.first.first.filePath).parent);
    if (logs.isEmpty) return const {};

    final results = <String, rl.RipLogTrack>{};
    if (discs.length == 1) {
      for (final track in discs.single) {
        final logTrack = logs.first
            .where((r) => r.trackNumber == track.trackNumber)
            .firstOrNull;
        if (logTrack != null) results[track.id] = logTrack;
      }
      return results;
    }

    for (final disc in discs) {
      final sampleCounts = await _readSampleCounts(disc);
      final log =
          logs.where((log) => _listsLengths(log, sampleCounts)).firstOrNull;
      if (log == null) continue;
      for (final (i, track) in disc.indexed) {
        results[track.id] = log[i];
      }
    }
    return results;
  }

  /// Whether [log] has exactly the tracks whose lengths are [sampleCounts].
  static bool _listsLengths(List<rl.RipLogTrack> log, List<int> sampleCounts) {
    if (log.length != sampleCounts.length) return false;
    for (final (i, logTrack) in log.indexed) {
      final sectors = logTrack.lengthSectors;
      if (sectors == null || sectors * _samplesPerSector != sampleCounts[i]) {
        return false;
      }
    }
    return true;
  }

  /// Parses every rip log in [albumDir] that lists tracks, skipping those
  /// that cannot be read.
  Future<List<List<rl.RipLogTrack>>> _readLogs(Directory albumDir) async {
    final logs = <List<rl.RipLogTrack>>[];
    try {
      final entries = await albumDir.list().toList();
      for (final entry in entries) {
        if (entry is File && entry.path.toLowerCase().endsWith('.log')) {
          try {
            // Detects the encoding: EAC writes its logs as UTF-16 (#164).
            final log = await rl.parseRipLogFile(entry.path);
            if (log.tracks.isNotEmpty) logs.add(log.tracks);
          } catch (_) {
            // Unreadable log — the others may still be usable
          }
        }
      }
    } catch (_) {
      // Directory not accessible or other IO error
    }
    return logs;
  }
}

/// A range of an audio file in sectors (1/75 s); a null end is the end of
/// the file.
typedef _SectorSpan = ({int start, int? end});

/// Decodes tracks to PCM. The tracks of a CUE image share one long file, so
/// the last image is kept and decoded only once, even when that fails.
class _TrackPcmReader {
  _TrackPcmReader(this._decoder, this._metadataReader);

  final FlacDecoder _decoder;
  final FlacMetadataReader _metadataReader;
  add.PcmFormat _format = _cdFormat;
  String? _imagePath;
  Uint8List? _image;

  /// CD audio, which a file is taken for when its format is unknown.
  static const _cdFormat =
      add.PcmFormat(sampleRate: 44100, bitDepth: 16, channels: 2);

  /// Decodes [track]: all of its file, or only [span] of a shared one.
  Future<(Uint8List, add.PcmFormat)> read(
      RipTrack track, _SectorSpan? span) async {
    final path = track.filePath;
    if (_imagePath != path) {
      _image = null;
      _imagePath = span == null ? null : path;
      final pcm = await _decoder.decode(path);
      final metadata = await _metadataReader(path);
      _format = add.PcmFormat(
        sampleRate: metadata?.sampleRate ?? _cdFormat.sampleRate,
        // The decoder converts every bit depth to 16.
        bitDepth: _cdFormat.bitDepth,
        channels: metadata?.channels ?? _cdFormat.channels,
      );
      if (span == null) return (pcm, _format);
      _image = pcm;
    }
    final image = _image;
    if (span == null || image == null) {
      throw FlacDecodeException('Failed to decode $path');
    }
    int byteAt(int sector) =>
        sector * _format.sampleRate ~/ 75 * _format.bytesPerFrame;
    final start = byteAt(span.start);
    final end = span.end == null ? image.length : byteAt(span.end!);
    if (start >= end || end > image.length) {
      throw FlacDecodeException(
          '$path does not hold all of track ${track.trackNumber}');
    }
    // A copy, not a view: sending a view to an isolate copies its whole
    // buffer, which for an image is about 700 MB.
    return (image.sublist(start, end), _format);
  }
}

/// One buffered [IRipLibraryRepository.updateTrackQuality] call; a null
/// field leaves that column unchanged, as it does there.
class _QualityWrite {
  const _QualityWrite(
    this.trackId, {
    this.arStatus,
    this.arConfidence,
    this.arCrcV1,
    this.arCrcV2,
    this.peakLevel,
    this.trackQuality,
    this.copyCrc,
    this.clickCount,
    this.popCount,
    this.clippingCount,
    this.dropoutCount,
    this.defectConfidence,
    this.ripLogSource,
    this.qualityCheckedAt,
  });

  final String trackId;
  final String? arStatus;
  final int? arConfidence;
  final String? arCrcV1;
  final String? arCrcV2;
  final double? peakLevel;
  final double? trackQuality;
  final String? copyCrc;
  final int? clickCount;
  final int? popCount;
  final int? clippingCount;
  final int? dropoutCount;
  final double? defectConfidence;
  final String? ripLogSource;
  final int? qualityCheckedAt;
}
