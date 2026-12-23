import 'package:dart_cue/dart_cue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/gnudb/cue_track_offsets.dart';

void main() {
  List<CueTrackOffset> parse(String cue) =>
      cueTrackOffsets(parseCueSheet(cue)!);

  group('cueTrackOffsets', () {
    test('extracts INDEX 01 offsets from a single-file image CUE', () {
      const cue = '''
REM GENRE "Rock"
REM DATE "2023"
PERFORMER "Example Artist"
TITLE "Example Album"
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    TITLE "First Song"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Second Song"
    INDEX 00 03:18:00
    INDEX 01 03:20:00
  TRACK 03 AUDIO
    TITLE "Third Song"
    INDEX 01 06:40:00
''';
      final offsets = parse(cue);
      expect(offsets, hasLength(3));
      expect(offsets[0].trackNumber, 1);
      expect(offsets[0].filePath, 'album.flac');
      expect(offsets[0].inFileFrameOffset, 0);
      expect(offsets[1].trackNumber, 2);
      expect(offsets[1].filePath, 'album.flac');
      // 3:20.00 -> (3*60 + 20)*75 = 15000
      expect(offsets[1].inFileFrameOffset, 15000);
      expect(offsets[2].trackNumber, 3);
      expect(offsets[2].inFileFrameOffset, 30000);
    });

    test('extracts offsets from a multi-file CUE (one file per track)', () {
      const cue = '''
PERFORMER "Foo"
TITLE "Bar"
FILE "track01.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "track02.flac" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:00:00
FILE "track03.flac" WAVE
  TRACK 03 AUDIO
    INDEX 01 00:00:00
''';
      final offsets = parse(cue);
      expect(offsets, hasLength(3));
      expect(offsets.map((o) => o.filePath).toList(),
          ['track01.flac', 'track02.flac', 'track03.flac']);
      expect(offsets.every((o) => o.inFileFrameOffset == 0), isTrue);
    });

    test('keeps data tracks', () {
      const cue = '''
FILE "album.bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
  TRACK 02 MODE1/2352
    INDEX 01 01:00:00
  TRACK 03 AUDIO
    INDEX 01 02:00:00
''';
      final offsets = parse(cue);
      expect(offsets, hasLength(3));
      expect(offsets.map((o) => o.trackNumber).toList(), [1, 2, 3]);
    });

    test('prefers INDEX 01 over INDEX 00 (pregap)', () {
      const cue = '''
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 00 01:58:00
    INDEX 01 02:00:00
''';
      final offsets = parse(cue);
      expect(offsets[1].inFileFrameOffset, (2 * 60) * 75); // 9000
    });

    test('handles quoted file paths with spaces', () {
      const cue = '''
FILE "My Album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
''';
      final offsets = parse(cue);
      expect(offsets.first.filePath, 'My Album.flac');
    });

    test('handles unquoted single-token file paths', () {
      const cue = '''
FILE album.flac WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
''';
      final offsets = parse(cue);
      expect(offsets.first.filePath, 'album.flac');
    });

    test('accepts CRLF line endings', () {
      const cue =
          'FILE "album.flac" WAVE\r\n  TRACK 01 AUDIO\r\n    INDEX 01 00:00:00\r\n';
      final offsets = parse(cue);
      expect(offsets, hasLength(1));
      expect(offsets.first.inFileFrameOffset, 0);
    });

    test('throws when a track has no INDEX 01', () {
      const cue = '''
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 00 00:00:00
''';
      expect(
        () => parse(cue),
        throwsA(isA<FormatException>()),
      );
    });

    test('returns empty list for a CUE with no audio tracks', () {
      expect(parse('TITLE "Bar"'), isEmpty);
    });

    test('recovers every frame value exactly', () {
      for (var frame = 0; frame < 75; frame++) {
        final cue = '''
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 04:12:${frame.toString().padLeft(2, '0')}
''';
        expect(parse(cue).single.inFileFrameOffset, 252 * 75 + frame);
      }
    });

    test('PREGAP counts as a gap that the file does not hold', () {
      const cue = '''
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    PREGAP 00:00:33
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 01 01:00:00
''';
      expect(parse(cue).map((o) => o.gapFrames), [33, 0]);
    });

    test('rejects an out-of-range INDEX 01', () {
      const cue = '''
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 03:60:00
''';
      expect(() => parse(cue), throwsFormatException);
    });
  });
}
