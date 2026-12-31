/// Unit tests for [ScanRipLibraryUseCase] cover-art wiring.
///
/// Uses a real temporary library directory (the scanner walks the
/// filesystem in an isolate) with a mocked repository.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/usecases/scan_rip_library_usecase.dart';

import '../../helpers/flac_fixtures.dart';

class MockRipLibraryRepository extends Mock implements IRipLibraryRepository {}

void main() {
  late MockRipLibraryRepository mockRepo;
  late Directory tempDir;

  setUpAll(() {
    // RipAlbum is a sealed freezed class, so it cannot be implemented by
    // a Fake subclass outside its own library — register a concrete
    // instance instead, matching the convention used elsewhere in the
    // test suite (e.g. edit_rip_metadata_usecase_test.dart).
    registerFallbackValue(const RipAlbum(
      id: 'fallback',
      libraryPath: 'fallback',
      trackCount: 0,
      totalSizeBytes: 0,
      lastScannedAt: 0,
      updatedAt: 0,
    ));
    registerFallbackValue(<RipTrack>[]);
  });

  setUp(() async {
    mockRepo = MockRipLibraryRepository();
    when(() => mockRepo.runInTransaction(any())).thenAnswer(
        (inv) => (inv.positionalArguments.first as Future<void> Function())());
    tempDir = await Directory.systemTemp.createTemp('mms_scan_cover_');
    when(() => mockRepo.getAllNonDeleted())
        .thenAnswer((_) async => <RipAlbum>[]);
    when(() => mockRepo.insertAlbumWithTracks(any(), any()))
        .thenAnswer((_) async {});
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<Directory> makeAlbumDir() async {
    final albumDir = await Directory(
            '${tempDir.path}/library/Artist/Album')
        .create(recursive: true);
    // The audio file's contents don't matter for cover extraction from
    // a folder image; an unparseable FLAC still forms an album.
    await File('${albumDir.path}/01 track.flac')
        .writeAsBytes([0, 1, 2, 3]);
    return albumDir;
  }

  test('persists coverPath when a folder image exists and a cache dir '
      'is supplied', () async {
    final albumDir = await makeAlbumDir();
    await File('${albumDir.path}/cover.jpg').writeAsBytes([9, 9, 9]);

    final useCase = ScanRipLibraryUseCase(repository: mockRepo);
    await useCase
        .execute('${tempDir.path}/library',
            coverCacheDir: '${tempDir.path}/cache')
        .drain<void>();

    final album = verify(
      () => mockRepo.insertAlbumWithTracks(captureAny(), any()),
    ).captured.single as RipAlbum;
    expect(album.coverPath, isNotNull);
    expect(File(album.coverPath!).existsSync(), isTrue);
  });

  test('coverPath stays null when no cache dir is supplied', () async {
    final albumDir = await makeAlbumDir();
    await File('${albumDir.path}/cover.jpg').writeAsBytes([9, 9, 9]);

    final useCase = ScanRipLibraryUseCase(repository: mockRepo);
    await useCase.execute('${tempDir.path}/library').drain<void>();

    final album = verify(
      () => mockRepo.insertAlbumWithTracks(captureAny(), any()),
    ).captured.single as RipAlbum;
    expect(album.coverPath, isNull);
  });

  test('a rescan keeps the GnuDB disc ID found by an earlier lookup '
      '(#173)', () async {
    await makeAlbumDir();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    final useCase = ScanRipLibraryUseCase(repository: repo);

    await useCase.execute('${tempDir.path}/library').drain<void>();
    final scanned = (await repo.getAllNonDeleted()).single;
    await repo.updateGnudbDiscId(scanned.id, '08025603');

    await useCase.execute('${tempDir.path}/library').drain<void>();

    final rescanned = (await repo.getAllNonDeleted()).single;
    expect(rescanned.id, scanned.id);
    expect(rescanned.gnudbDiscId, '08025603');
  });

  // REM DISCNUMBER says which disc a sheet is for, not how many the set has.
  group('disc count of an album with a CUE sheet (#161)', () {
    final cases = <String, ({String rem, List<int> tagged, int expected})>{
      'REM TOTALDISCS, audio in the folder': (
        rem: 'REM DISCNUMBER 1\nREM TOTALDISCS 2',
        tagged: [1],
        expected: 2,
      ),
      'REM TOTALDISCS, no audio in the folder': (
        rem: 'REM DISCNUMBER 2\nREM TOTALDISCS 3',
        tagged: [],
        expected: 3,
      ),
      'no REM TOTALDISCS, so the highest disc in the audio tags': (
        rem: 'REM DISCNUMBER 1',
        tagged: [1, 2],
        expected: 2,
      ),
      'no REM TOTALDISCS and no audio in the folder': (
        rem: 'REM DISCNUMBER 2',
        tagged: [],
        expected: 1,
      ),
      'REM TOTALDISCS that is not a positive number': (
        rem: 'REM DISCNUMBER 1\nREM TOTALDISCS 0',
        tagged: [1, 2],
        expected: 2,
      ),
    };
    for (final MapEntry(key: name, value: (:rem, :tagged, :expected))
        in cases.entries) {
      test(name, () async {
        final albumDir = await Directory('${tempDir.path}/library/Album')
            .create(recursive: true);
        await File('${albumDir.path}/album.cue').writeAsString('''
$rem
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
''');
        for (final (i, disc) in tagged.indexed) {
          await File('${albumDir.path}/${i + 1}.flac').writeAsBytes(
              buildFlacFixture(tags: {'DISCNUMBER': '$disc'}));
        }

        await ScanRipLibraryUseCase(repository: mockRepo)
            .execute('${tempDir.path}/library')
            .drain<void>();

        final album = verify(
          () => mockRepo.insertAlbumWithTracks(captureAny(), any()),
        ).captured.single as RipAlbum;
        expect(album.discCount, expected);
      });
    }
  });

  // A sheet gives only starting points, so the last track of each file had
  // no length and the album's total left it out.
  group('track lengths of an album with a CUE sheet', () {
    late Directory albumDir;

    setUp(() async {
      albumDir = await Directory('${tempDir.path}/library/Album')
          .create(recursive: true);
    });

    Future<List<RipTrack>> scan(String sheet) async {
      await File('${albumDir.path}/album.cue').writeAsString(sheet);
      await ScanRipLibraryUseCase(repository: mockRepo)
          .execute('${tempDir.path}/library')
          .drain<void>();
      return verify(
        () => mockRepo.insertAlbumWithTracks(any(), captureAny()),
      ).captured.single as List<RipTrack>;
    }

    // The fixture is 10 seconds long.
    Future<void> writeFlac(String path) =>
        File(path).writeAsBytes(buildFlacFixture());

    test('single image: the last track lasts to the end of the file',
        () async {
      await writeFlac('${albumDir.path}/Album.flac');

      final tracks = await scan('''
FILE "Album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 01 00:04:00
''');

      expect(tracks.map((t) => t.durationMs), [4000, 6000]);
      expect(tracks.map((t) => t.endMs), [4000, null],
          reason: 'playback and AccurateRip take null as the end of the file');
    });

    test('one file per track: every track has a length', () async {
      await writeFlac('${albumDir.path}/1.flac');
      await writeFlac('${albumDir.path}/2.flac');

      final tracks = await scan('''
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    INDEX 00 00:00:00
    INDEX 01 00:02:00
''');

      expect(tracks.map((t) => t.durationMs), [10000, 8000]);
    });

    test('audio in another folder', () async {
      await Directory('${albumDir.path}/audio').create();
      await writeFlac('${albumDir.path}/audio/Album.flac');
      await File('${albumDir.path}/album.cue').writeAsString('''
FILE "audio/Album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 01 00:04:00
''');

      await ScanRipLibraryUseCase(repository: mockRepo)
          .execute('${tempDir.path}/library')
          .drain<void>();

      final scanned = verify(
        () => mockRepo.insertAlbumWithTracks(captureAny(), captureAny()),
      ).captured;
      final tracks = scanned[scanned.indexWhere(
              (a) => a is RipAlbum && a.cueFilePath != null) +
          1] as List<RipTrack>;
      expect(tracks.map((t) => t.durationMs), [4000, 6000]);
    });

    test('the length stays unknown when the file cannot tell', () async {
      await writeFlac('${albumDir.path}/short.flac');

      final tracks = await scan('''
FILE "missing.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "short.flac" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:20:00
''');

      expect(tracks.map((t) => t.durationMs), [null, null]);
    });
  });

  // A sheet can name any path, even one on another computer, which would then
  // be opened by the scan, playback, analysis and GnuDB lookups.
  group('a CUE sheet that names a file outside the library is ignored', () {
    late Directory albumDir;
    late String outside;

    setUp(() async {
      albumDir = await Directory('${tempDir.path}/library/Album')
          .create(recursive: true);
      outside = '${tempDir.path}/outside.flac';
      await File(outside).writeAsBytes(buildFlacFixture());
    });

    Future<void> scan(String outsideName) async {
      await File('${albumDir.path}/album.cue').writeAsString('''
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "$outsideName" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:00:00
''');
      await ScanRipLibraryUseCase(repository: mockRepo)
          .execute('${tempDir.path}/library')
          .drain<void>();
    }

    for (final (kind, name) in [
      ('a relative path', () => '../../outside.flac'),
      ('a full path', () => outside),
    ]) {
      test('$kind: the audio in the folder is listed instead', () async {
        await File('${albumDir.path}/1.flac')
            .writeAsBytes(buildFlacFixture(tags: {'TITLE': 'From the tags'}));

        await scan(name());

        final [album as RipAlbum, tracks as List<RipTrack>] = verify(
          () => mockRepo.insertAlbumWithTracks(captureAny(), captureAny()),
        ).captured;
        expect(tracks.map((t) => t.filePath), ['${albumDir.path}/1.flac']);
        expect(tracks.single.title, 'From the tags');
        expect(album.cueFilePath, isNull);
      });

      test('$kind: a folder without audio gives no album', () async {
        await scan(name());

        verifyNever(() => mockRepo.insertAlbumWithTracks(any(), any()));
      });
    }
  });
}
