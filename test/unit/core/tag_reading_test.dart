/// Checks that reading the tags of a file on disk takes only the start of
/// it, and gives the same answer as parsing the whole file.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/flac_reader.dart';
import 'package:mymediascanner/core/utils/mp3_reader.dart';

import '../../helpers/flac_fixtures.dart';

const _audioBytes = 5 * 1024 * 1024;

/// Audio stand-in with no 0xFF, which would look like an MP3 frame.
final _audio = Uint8List(_audioBytes)..fillRange(0, _audioBytes, 0x55);

/// Counts the bytes read from the real file, and the handles left open.
class _Usage {
  var bytesRead = 0;
  var openHandles = 0;
}

class _CountingFile extends Fake implements File {
  _CountingFile(this._file, this._usage);

  final File _file;
  final _Usage _usage;

  @override
  String get path => _file.path;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<int> length() => _file.length();

  @override
  Future<Uint8List> readAsBytes() async {
    final bytes = await _file.readAsBytes();
    _usage.bytesRead += bytes.length;
    return bytes;
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    final handle = await _file.open(mode: mode);
    _usage.openHandles++;
    return _CountingHandle(handle, _usage);
  }
}

class _CountingHandle extends Fake implements RandomAccessFile {
  _CountingHandle(this._handle, this._usage);

  final RandomAccessFile _handle;
  final _Usage _usage;

  @override
  Future<int> length() => _handle.length();

  @override
  Future<Uint8List> read(int count) async {
    final bytes = await _handle.read(count);
    _usage.bytesRead += bytes.length;
    return bytes;
  }

  @override
  Future<void> close() async {
    await _handle.close();
    _usage.openHandles--;
  }
}

/// An ID3v2.3 tag with only a title, followed by [padding] zero bytes.
Uint8List _id3Tag({int padding = 0}) {
  final title = 'Song'.codeUnits;
  final size = 10 + 1 + title.length + padding;
  return Uint8List.fromList([
    ...'ID3'.codeUnits, 3, 0, 0, //
    (size >> 21) & 0x7F, (size >> 14) & 0x7F, (size >> 7) & 0x7F, size & 0x7F,
    ...'TIT2'.codeUnits, 0, 0, 0, 1 + title.length, 0, 0, 0, ...title,
    ...Uint8List(padding),
  ]);
}

/// MPEG1 Layer III, 320 kbit/s, 44.1 kHz, stereo.
const _mp3Frame = [0xFF, 0xFB, 0xE0, 0x00];

/// A frame whose Xing header gives 1,000 frames.
final _xingFrame = [
  ..._mp3Frame, ...Uint8List(32), //
  ...'Xing'.codeUnits, 0, 0, 0, 1, 0, 0, 0x03, 0xE8,
];

void main() {
  late Directory dir;
  late _Usage usage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tag_reading');
    usage = _Usage();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<T> readBack<T>(
      List<List<int>> parts, Future<T> Function(String path) read) async {
    final file = File('${dir.path}/audio');
    await file.writeAsBytes([for (final part in parts) ...part]);
    final result = await IOOverrides.runZoned(
      () => read(file.path),
      createFile: (path) => _CountingFile(file, usage),
    );
    expect(usage.openHandles, 0);
    return result;
  }

  group('FLAC', () {
    List<Object?> fields(FlacMetadata? m) => [
          m?.title, m?.artist, m?.durationMs, m?.totalSamples, m?.sampleRate, //
          m?.rawTags, m?.coverArt, m?.coverArtMimeType,
        ];
    final flac = buildFlacFixture(tags: {'TITLE': 'Song', 'ARTIST': 'Band'});
    final withPicture = buildFlacFixture(
      tags: {'TITLE': 'Song'},
      pictureData: Uint8List(300 * 1024)..fillRange(0, 300 * 1024, 7),
    );

    for (final (name, start, limit) in [
      ('tags', [flac], 100 * 1024),
      ('a picture larger than one read', [withPicture], 700 * 1024),
      ('an ID3 tag before them', [_id3Tag(), flac], 100 * 1024),
      (
        'a large ID3 tag before them',
        [_id3Tag(padding: 200 * 1024), flac],
        700 * 1024
      ),
    ]) {
      test('$name: reads the start of the file only', () async {
        final metadata =
            await readBack([...start, _audio], FlacReader.readMetadata);

        expect(metadata?.title, 'Song');
        expect(
            fields(metadata),
            fields(FlacReader.readMetadataFromBytes(Uint8List.fromList(
                [for (final part in start) ...part, ..._audio]))));
        expect(usage.bytesRead, lessThan(limit));
      });
    }

    test('a file with nothing after the tags', () async {
      final metadata = await readBack([flac], FlacReader.readMetadata);

      expect(metadata?.title, 'Song');
    });

    test('a file cut short within its tags is not read', () async {
      final metadata = await readBack(
          [withPicture.sublist(0, 200 * 1024)], FlacReader.readMetadata);

      expect(metadata, isNull);
    });

    test('a file that is not FLAC is given up on early', () async {
      final metadata = await readBack([_audio], FlacReader.readMetadata);

      expect(metadata, isNull);
      expect(usage.bytesRead, lessThan(100 * 1024));
    });

    test('an empty and a missing file', () async {
      expect(await readBack([], FlacReader.readMetadata), isNull);
      expect(await FlacReader.readMetadata('${dir.path}/none'), isNull);
    });
  });

  group('MP3', () {
    List<Object?> fields(Mp3Metadata? m) => [m?.title, m?.durationMs];

    // 5 MB at 320 kbit/s is 131 s; 1,000 frames at 44.1 kHz are 26.1 s.
    for (final (name, start, durationMs, limit) in [
      (
        'a constant bit rate',
        [_id3Tag(), _mp3Frame],
        131000,
        100 * 1024,
      ),
      ('a Xing header', [_id3Tag(), _xingFrame], 26122, 100 * 1024),
      (
        'a Xing header that one read cuts in two',
        [_id3Tag(padding: 64 * 1024 - 45), _xingFrame],
        26122,
        300 * 1024,
      ),
      (
        'a large tag',
        [_id3Tag(padding: 200 * 1024), _mp3Frame],
        131000,
        700 * 1024,
      ),
      (
        'a gap before the audio',
        [_id3Tag(), Uint8List(200 * 1024), _mp3Frame],
        136000,
        700 * 1024,
      ),
    ]) {
      test('$name: reads the start of the file only', () async {
        final metadata =
            await readBack([...start, _audio], Mp3Reader.readMetadata);

        expect(metadata?.title, 'Song');
        expect(metadata?.durationMs, durationMs);
        expect(
            fields(metadata),
            fields(Mp3Reader.readMetadataFromBytes(Uint8List.fromList(
                [for (final part in start) ...part, ..._audio]))));
        expect(usage.bytesRead, lessThan(limit));
      });
    }

    test('a tag with no audio after it has no length', () async {
      final metadata = await readBack([_id3Tag()], Mp3Reader.readMetadata);

      expect(metadata?.title, 'Song');
      expect(metadata?.durationMs, isNull);
    });

    test('a file cut short within its tag is not read', () async {
      final metadata = await readBack(
          [_id3Tag(padding: 200 * 1024).sublist(0, 100 * 1024)],
          Mp3Reader.readMetadata);

      expect(metadata, isNull);
    });

    test('a file without a tag is given up on early', () async {
      final metadata = await readBack([_audio], Mp3Reader.readMetadata);

      expect(metadata, isNull);
      expect(usage.bytesRead, lessThan(100 * 1024));
    });

    test('an empty and a missing file', () async {
      expect(await readBack([], Mp3Reader.readMetadata), isNull);
      expect(await Mp3Reader.readMetadata('${dir.path}/none'), isNull);
    });
  });
}
