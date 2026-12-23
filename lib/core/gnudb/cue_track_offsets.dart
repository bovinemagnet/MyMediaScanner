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
    this.gapFrames = 0,
    this.sectorBytes,
  });

  /// 1-based track number as declared in the CUE sheet.
  final int trackNumber;

  /// Path to the audio file this track lives in, relative to the CUE.
  final String filePath;

  /// Frames from the start of [filePath] to the INDEX 01 position.
  /// 75 frames = 1 second.
  final int inFileFrameOffset;

  /// Frames that lie between the previous track and this one on the disc
  /// but that no file holds.
  final int gapFrames;

  /// Bytes per frame when [filePath] is a raw disc image; null when it is
  /// an audio file.
  final int? sectorBytes;

  @override
  String toString() =>
      'CueTrackOffset(track: $trackNumber, file: $filePath, frames: $inFileFrameOffset)';
}

/// Frames from the end of an Enhanced CD's audio to INDEX 01 of the data
/// track in its second session: 6750 of lead-out, 4500 of lead-in and a
/// 150-frame pregap.
const int _sessionGapFrames = 11400;

/// Returns the INDEX 01 offset of every track in [sheet], in declared
/// order. Data tracks are included because the CDDB Disc ID counts them.
/// A sheet with no audio tracks gives an empty list.
///
/// Throws a [FormatException] if a track has no INDEX 01, or if a data
/// track cannot be placed on the disc from what the sheet says.
List<CueTrackOffset> cueTrackOffsets(CueSheet sheet) {
  final offsets = <CueTrackOffset>[];
  var hasAudio = false;
  var previousIsAudio = false;

  for (final file in sheet.files) {
    final isImage = file.fileType == CueFileType.binary ||
        file.fileType == CueFileType.motorola;
    for (final track in file.tracks) {
      final number = track.trackNumber;
      final start = track.startTime ??
          (throw FormatException('Track $number has no INDEX 01 entry'));
      final isAudio = track.trackType == CueTrackType.audio ||
          track.trackType == CueTrackType.cdg;

      var gapFrames = _frames(track.pregap ?? Duration.zero);
      if (!isAudio && previousIsAudio) {
        if (track != file.tracks.first) {
          // The image may or may not hold the gap between the sessions.
          throw FormatException('Track $number is a data track in the same '
              'file as the audio before it, so its position on the disc is '
              'unknown');
        }
        gapFrames =
            _sessionGapFrames - _frames(start - (track.indices[0] ?? start));
      }

      offsets.add(CueTrackOffset(
        trackNumber: number,
        filePath: file.filename,
        inFileFrameOffset: _frames(start),
        gapFrames: gapFrames,
        sectorBytes: isImage ? _sectorBytes(track) : null,
      ));
      hasAudio = hasAudio || isAudio;
      previousIsAudio = isAudio;
    }
  }
  return hasAudio ? offsets : const [];
}

int _sectorBytes(CueTrack track) => switch (track.trackType) {
      CueTrackType.audio ||
      CueTrackType.mode1_2352 ||
      CueTrackType.mode2_2352 ||
      CueTrackType.cdi_2352 =>
        2352,
      CueTrackType.cdg => 2448,
      CueTrackType.mode1_2048 => 2048,
      CueTrackType.mode2_2336 || CueTrackType.cdi_2336 => 2336,
      CueTrackType.data => throw FormatException(
          'Track ${track.trackNumber} does not give its sector size'),
    };

/// `dart_cue` rounds frames down to whole milliseconds; rounding to the
/// nearest frame recovers the original value exactly.
int _frames(Duration time) => (time.inMilliseconds * 75 + 500) ~/ 1000;
