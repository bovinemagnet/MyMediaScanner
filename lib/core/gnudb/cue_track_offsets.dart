/// Derives INDEX 01 frame offsets from a CUE sheet parsed by `dart_cue`,
/// for CDDB Disc ID computation.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:dart_cue/dart_cue.dart';

/// A per-track INDEX 01 offset extracted from a CUE sheet.
class CueTrackOffset {
  const CueTrackOffset({
    required this.trackNumber,
    required this.filePath,
    required this.inFileFrameOffset,
  });

  /// 1-based track number as declared in the CUE sheet.
  final int trackNumber;

  /// Path to the audio file this track lives in, relative to the CUE.
  final String filePath;

  /// Frames from the start of [filePath] to the INDEX 01 position.
  /// 75 frames = 1 second.
  final int inFileFrameOffset;

  @override
  String toString() =>
      'CueTrackOffset(track: $trackNumber, file: $filePath, frames: $inFileFrameOffset)';
}

/// Returns the INDEX 01 offset of every audio track in [sheet], in declared
/// order. Data tracks are skipped.
///
/// Throws a [FormatException] if an audio track has no INDEX 01.
List<CueTrackOffset> cueTrackOffsets(CueSheet sheet) => [
      for (final file in sheet.files)
        for (final track in file.tracks)
          if (track.trackType == CueTrackType.audio)
            CueTrackOffset(
              trackNumber: track.trackNumber,
              filePath: file.filename,
              inFileFrameOffset: _frames(
                track.startTime ??
                    (throw FormatException(
                        'Track ${track.trackNumber} has no INDEX 01 entry')),
              ),
            ),
    ];

/// `dart_cue` rounds frames down to whole milliseconds; rounding to the
/// nearest frame recovers the original value exactly.
int _frames(Duration time) => (time.inMilliseconds * 75 + 500) ~/ 1000;
