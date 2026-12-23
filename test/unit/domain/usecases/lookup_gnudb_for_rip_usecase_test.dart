import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/gnudb/cue_track_offsets.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/entities/gnudb_disc.dart';
import 'package:mymediascanner/domain/entities/gnudb_query_result.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_gnudb_candidate_cache.dart';
import 'package:mymediascanner/domain/repositories/i_gnudb_service.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/usecases/lookup_gnudb_for_rip_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_rip_library_usecase.dart';

import '../../../helpers/flac_fixtures.dart';

class _MockApi extends Mock implements IGnudbService {}

class _MockCache extends Mock implements IGnudbCandidateCache {}

class _MockRepo extends Mock implements IRipLibraryRepository {}

RipAlbum _album({
  String? cueFilePath = '/lib/album/album.cue',
  int discCount = 1,
}) =>
    RipAlbum(
      id: 'album-1',
      libraryPath: '/lib/album',
      trackCount: 3,
      discCount: discCount,
      totalSizeBytes: 0,
      cueFilePath: cueFilePath,
      lastScannedAt: 0,
      updatedAt: 0,
    );

/// Tracks as a scan stores them for a CUE sheet with one FILE per track:
/// the last track of every FILE has no duration (#158).
List<RipTrack> _tracks({int count = 3}) => [
      for (var i = 1; i <= count; i++)
        RipTrack(
          id: 'track-$i',
          ripAlbumId: 'album-1',
          discNumber: 1,
          trackNumber: i,
          filePath: '/lib/album/track$i.flac',
          fileSizeBytes: 0,
          updatedAt: 0,
        ),
    ];

/// CUE offsets for a single-file image (3 tracks at 0, 15000, 30000 frames).
List<CueTrackOffset> _singleImageOffsets() => const [
      CueTrackOffset(
          trackNumber: 1,
          filePath: 'album.flac',
          inFileFrameOffset: 0),
      CueTrackOffset(
          trackNumber: 2,
          filePath: 'album.flac',
          inFileFrameOffset: 15000),
      CueTrackOffset(
          trackNumber: 3,
          filePath: 'album.flac',
          inFileFrameOffset: 30000),
    ];

/// CUE offsets for a per-track multi-file CUE.
List<CueTrackOffset> _perTrackOffsets() => const [
      CueTrackOffset(
          trackNumber: 1, filePath: 't1.flac', inFileFrameOffset: 0),
      CueTrackOffset(
          trackNumber: 2, filePath: 't2.flac', inFileFrameOffset: 0),
      CueTrackOffset(
          trackNumber: 3, filePath: 't3.flac', inFileFrameOffset: 0),
    ];

void main() {
  setUpAll(() {
    registerFallbackValue(const <int>[]);
    registerFallbackValue(const <GnudbCandidate>[]);
  });

  late _MockApi api;
  late _MockCache cache;
  late _MockRepo repo;

  setUp(() {
    api = _MockApi();
    cache = _MockCache();
    repo = _MockRepo();
    when(() => repo.updateGnudbDiscId(any(), any()))
        .thenAnswer((_) async {});
    when(() => cache.read(any())).thenAnswer((_) async => null);
    when(() => cache.write(any(), any())).thenAnswer((_) async {});
  });

  // The single image is 10 minutes long: 45000 frames.
  LookupGnudbForRipUseCase buildUseCase({
    CueFrameOffsetsLoader? loader,
    AudioFrameCounter? frameCounter,
  }) =>
      LookupGnudbForRipUseCase(
        api: api,
        cache: cache,
        repository: repo,
        rootPath: '/lib/album',
        loader: loader ?? (path) async => _singleImageOffsets(),
        frameCounter: frameCounter ?? (path) async => 45000,
      );

  /// Runs a lookup that finds no match and returns what was sent to GnuDB.
  Future<({String discId, List<int> frameOffsets, int totalSeconds})>
      queryFor(LookupGnudbForRipUseCase useCase,
          {RipAlbum? album, List<RipTrack>? tracks}) async {
    when(() => api.query(
          discId: any(named: 'discId'),
          frameOffsets: any(named: 'frameOffsets'),
          totalSeconds: any(named: 'totalSeconds'),
        )).thenAnswer((_) async => const GnudbQueryNoMatch());

    final result = await useCase.execute(
        album: album ?? _album(), tracks: tracks ?? _tracks());
    expect(result, isA<GnudbLookupNoMatch>(),
        reason: result is GnudbLookupError ? result.message : null);

    final captured = verify(() => api.query(
          discId: captureAny(named: 'discId'),
          frameOffsets: captureAny(named: 'frameOffsets'),
          totalSeconds: captureAny(named: 'totalSeconds'),
        )).captured;
    return (
      discId: captured[0] as String,
      frameOffsets: captured[1] as List<int>,
      totalSeconds: captured[2] as int,
    );
  }

  group('early validation errors', () {
    test('no cue => error', () async {
      final result = await buildUseCase().execute(
        album: _album(cueFilePath: null),
        tracks: _tracks(),
      );
      expect(result, isA<GnudbLookupError>());
    });

    test('multi-disc proceeds past the early gate', () async {
      // Multi-disc albums are no longer rejected at the early-validation
      // stage. The use case continues into cue parsing and API lookup;
      // with no GnuDB match for whatever the CUE describes the caller
      // sees a normal no-match result instead of the historical
      // "multi-disc not supported" rejection.
      when(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          )).thenAnswer((_) async => const GnudbQueryNoMatch());
      final result = await buildUseCase().execute(
        album: _album(discCount: 2),
        tracks: _tracks(),
      );
      expect(result, isA<GnudbLookupNoMatch>());
    });

    test('empty tracks => error', () async {
      final result = await buildUseCase().execute(
        album: _album(),
        tracks: const [],
      );
      expect(result, isA<GnudbLookupError>());
    });

    test('audio file whose length cannot be read => error naming the file',
        () async {
      final result = await buildUseCase(frameCounter: (_) async => null)
          .execute(album: _album(), tracks: _tracks());
      expect(
        result,
        isA<GnudbLookupError>()
            .having((e) => e.message, 'message', contains('track1.flac')),
      );
    });

    test('audio file shorter than its CUE offsets => error naming the file',
        () async {
      // Track 3 starts at frame 30000.
      final result = await buildUseCase(frameCounter: (_) async => 30000)
          .execute(album: _album(), tracks: _tracks());
      expect(
        result,
        isA<GnudbLookupError>()
            .having((e) => e.message, 'message', contains('track1.flac')),
      );
    });

    test('tracks out of order in the CUE sheet => error naming the track',
        () async {
      final offsets = _singleImageOffsets();
      final result = await buildUseCase(
        loader: (_) async => [offsets[0], offsets[2], offsets[1]],
      ).execute(album: _album(), tracks: _tracks());
      expect(
        result,
        isA<GnudbLookupError>()
            .having((e) => e.message, 'message', contains('rack 2')),
      );
    });

    test('CUE sheet missing from disk => error naming the file', () async {
      final useCase = LookupGnudbForRipUseCase(
        api: api,
        cache: cache,
        repository: repo,
        rootPath: '/lib/album',
      );
      final result = await useCase.execute(
        album: _album(cueFilePath: '/lib/album/gone.cue'),
        tracks: _tracks(),
      );
      expect(
        result,
        isA<GnudbLookupError>()
            .having((e) => e.message, 'message', contains('gone.cue')),
      );
    });

    test('track count mismatch => error', () async {
      final uc = buildUseCase(
        loader: (_) async => _singleImageOffsets().take(2).toList(),
      );
      final result = await uc.execute(album: _album(), tracks: _tracks());
      expect(result, isA<GnudbLookupError>());
    });
  });

  group('successful flows', () {
    test('single match returns GnudbLookupSingle, writes cache and discid',
        () async {
      when(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          )).thenAnswer((_) async => const GnudbQuerySingle(
            GnudbQueryMatch(
              category: 'rock',
              discId: '08025603',
              title: 'Example Artist / Example Album',
            ),
          ));

      when(() => api.read(
            category: any(named: 'category'),
            discId: any(named: 'discId'),
          )).thenAnswer((_) async => const GnudbDisc(
            discId: '08025603',
            artist: 'Example Artist',
            albumTitle: 'Example Album',
            year: 2023,
            genre: 'Rock',
            trackTitles: ['One', 'Two', 'Three'],
          ));

      final result = await buildUseCase().execute(
        album: _album(),
        tracks: _tracks(),
      );

      expect(result, isA<GnudbLookupSingle>());
      final single = result as GnudbLookupSingle;
      expect(single.candidate.discId, '08025603');
      verify(() => repo.updateGnudbDiscId('album-1', any())).called(1);

      // Cache is keyed by the *computed* disc id. With 3 tracks of 200s
      // each and LBAs [150, 15150, 30150], the disc id is 0c025803.
      final written =
          verify(() => cache.write('0c025803', captureAny())).captured.single
              as List<GnudbCandidate>;
      expect(written, hasLength(1));
      expect(written.single.discId, '08025603');
    });

    test('multi match returns at most _maxMultiCandidates candidates',
        () async {
      when(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          )).thenAnswer((_) async => GnudbQueryMulti([
            for (var i = 0; i < 8; i++)
              GnudbQueryMatch(
                category: 'misc',
                discId: '0000000$i',
                title: 'Artist $i / Album $i',
              ),
          ]));

      when(() => api.read(
            category: any(named: 'category'),
            discId: any(named: 'discId'),
          )).thenAnswer((invocation) async {
        final discId =
            invocation.namedArguments[const Symbol('discId')] as String;
        return GnudbDisc(
          discId: discId,
          artist: 'A',
          albumTitle: 'B',
          trackTitles: const ['x', 'y', 'z'],
        );
      });

      final result = await buildUseCase().execute(
        album: _album(),
        tracks: _tracks(),
      );

      expect(result, isA<GnudbLookupMulti>());
      expect((result as GnudbLookupMulti).candidates, hasLength(5));
    });

    test('no-match from server', () async {
      when(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          )).thenAnswer((_) async => const GnudbQueryNoMatch());

      final result = await buildUseCase().execute(
        album: _album(),
        tracks: _tracks(),
      );

      expect(result, isA<GnudbLookupNoMatch>());
    });

    test('server error bubbles up as GnudbLookupError', () async {
      when(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          )).thenAnswer((_) async => const GnudbQueryError(
              code: 500, message: 'Internal server error'));

      final result = await buildUseCase().execute(
        album: _album(),
        tracks: _tracks(),
      );
      expect(result, isA<GnudbLookupError>());
    });
  });

  group('caching', () {
    test('cache hit short-circuits API', () async {
      when(() => cache.read('0c025803')).thenAnswer((_) async => const [
            GnudbCandidate(
              discId: '08025603',
              category: 'rock',
              disc: GnudbDisc(
                discId: '08025603',
                artist: 'A',
                albumTitle: 'B',
                trackTitles: ['1', '2', '3'],
              ),
            ),
          ]);

      final result =
          await buildUseCase().execute(album: _album(), tracks: _tracks());
      expect(result, isA<GnudbLookupSingle>());
      verifyNever(() => api.query(
            discId: any(named: 'discId'),
            frameOffsets: any(named: 'frameOffsets'),
            totalSeconds: any(named: 'totalSeconds'),
          ));
    });

    test('multiple cached candidates surface as GnudbLookupMulti', () async {
      when(() => cache.read('0c025803')).thenAnswer((_) async => const [
            GnudbCandidate(
              discId: '00000001',
              category: 'rock',
              disc: GnudbDisc(
                discId: '00000001',
                artist: 'A',
                albumTitle: 'B',
                trackTitles: ['1', '2', '3'],
              ),
            ),
            GnudbCandidate(
              discId: '00000002',
              category: 'misc',
              disc: GnudbDisc(
                discId: '00000002',
                artist: 'C',
                albumTitle: 'D',
                trackTitles: ['1', '2', '3'],
              ),
            ),
          ]);

      final result =
          await buildUseCase().execute(album: _album(), tracks: _tracks());
      expect(result, isA<GnudbLookupMulti>());
      expect((result as GnudbLookupMulti).candidates, hasLength(2));
    });
  });

  group('disc layout', () {
    test('per-track file cue yields cumulative offsets', () async {
      // 3 files of 200s each → 15000 frames each, the same layout as the
      // single image.
      final query = await queryFor(buildUseCase(
        loader: (_) async => _perTrackOffsets(),
        frameCounter: (_) async => 15000,
      ));

      expect(query.discId, '0c025803');
      expect(query.frameOffsets, [150, 15150, 30150]);
      expect(query.totalSeconds, 602);
    });

    test('each file contributes its own exact frame count', () async {
      // 18937 frames is 252493 ms, which converts back to only 18936.
      const lengths = {
        '/lib/album/track1.flac': 18937,
        '/lib/album/track2.flac': 15001,
        '/lib/album/track3.flac': 20000,
      };
      final query = await queryFor(buildUseCase(
        loader: (_) async => _perTrackOffsets(),
        frameCounter: (path) async => lengths[path],
      ));

      expect(query.frameOffsets, [150, 19087, 34088]);
      expect(query.totalSeconds, 54088 ~/ 75);
    });

    test('audio hidden before track 1 counts towards the lead-out',
        () async {
      // Track 1 starts one minute into a 10-minute image.
      final query = await queryFor(buildUseCase(
        loader: (_) async => const [
          CueTrackOffset(
              trackNumber: 1,
              filePath: 'album.flac',
              inFileFrameOffset: 4500),
          CueTrackOffset(
              trackNumber: 2,
              filePath: 'album.flac',
              inFileFrameOffset: 15000),
          CueTrackOffset(
              trackNumber: 3,
              filePath: 'album.flac',
              inFileFrameOffset: 30000),
        ],
      ));

      expect(query.frameOffsets, [4650, 15150, 30150]);
      expect(query.totalSeconds, 602);
    });
  });

  group('albums stored by a real scan (#158)', () {
    late Directory library;
    late AppDatabase db;
    late RipLibraryRepositoryImpl scannedRepo;

    setUp(() async {
      library = await Directory.systemTemp.createTemp('mms_gnudb_scan_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      scannedRepo = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    });

    tearDown(() async {
      await db.close();
      await library.delete(recursive: true);
    });

    /// Writes [cue], one FLAC per entry of [frames] and one disc image per
    /// entry of [imageBytes], then scans the folder. Returns the stored
    /// album with a use case that has the default file readers.
    /// [cue] is written as UTF-8 unless [encode] says otherwise.
    Future<
        ({
          LookupGnudbForRipUseCase useCase,
          RipAlbum album,
          List<RipTrack> tracks
        })> scan(String cue, Map<String, int> frames,
        {Map<String, int> imageBytes = const {},
        int sampleRate = 44100,
        List<int> Function(String)? encode}) async {
      final dir = await Directory('${library.path}/Album').create();
      await File('${dir.path}/album.cue').writeAsBytes((encode ?? utf8.encode)(cue));
      for (final MapEntry(key: name, value: count) in frames.entries) {
        await File('${dir.path}/$name').writeAsBytes(buildFlacFixture(
          sampleRate: sampleRate,
          totalSamples: count * sampleRate ~/ 75,
        ));
      }
      for (final MapEntry(key: name, value: bytes) in imageBytes.entries) {
        // Sparse, so the size costs no disk space.
        final image = await File('${dir.path}/$name').open(mode: FileMode.write);
        await image.truncate(bytes);
        await image.close();
      }
      await ScanRipLibraryUseCase(repository: scannedRepo)
          .execute(library.path)
          .drain<void>();
      final album = (await scannedRepo.getAllNonDeleted()).single;

      return (
        useCase: LookupGnudbForRipUseCase(
          api: api,
          cache: cache,
          repository: scannedRepo,
          rootPath: library.path,
        ),
        album: album,
        tracks: await scannedRepo.getTracksForAlbum(album.id),
      );
    }

    /// Scans as [scan] does and returns what the lookup sent to GnuDB.
    Future<({String discId, List<int> frameOffsets, int totalSeconds})>
        scanAndQuery(String cue, Map<String, int> frames,
            {Map<String, int> imageBytes = const {},
            int sampleRate = 44100,
            List<int> Function(String)? encode}) async {
      final scanned = await scan(cue, frames,
          imageBytes: imageBytes, sampleRate: sampleRate, encode: encode);
      return queryFor(scanned.useCase,
          album: scanned.album, tracks: scanned.tracks);
    }

    test('single image', () async {
      final query = await scanAndQuery(
        await File('test/fixtures/gnudb/sample.cue').readAsString(),
        {'album.flac': 45000},
      );

      expect(query.discId, '0c025803');
      expect(query.frameOffsets, [150, 15150, 30150]);
      expect(query.totalSeconds, 602);
    });

    const perTrackCue = '''
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:00:00
FILE "3.flac" WAVE
  TRACK 03 AUDIO
    INDEX 01 00:00:00
''';

    test('one file per track', () async {
      final query = await scanAndQuery(
        perTrackCue,
        {'1.flac': 18937, '2.flac': 15001, '3.flac': 20000},
      );

      expect(query.frameOffsets, [150, 19087, 34088]);
      expect(query.totalSeconds, 54088 ~/ 75);
    });

    test('files that are not 44.1 kHz', () async {
      final query = await scanAndQuery(
        perTrackCue,
        {'1.flac': 15000, '2.flac': 15000, '3.flac': 15000},
        sampleRate: 48000,
      );

      expect(query.frameOffsets, [150, 15150, 30150]);
      expect(query.totalSeconds, 602);
    });

    // Regression (#160): the lookup had its own CUE parser, which failed
    // on sheets the scan reads without trouble.
    final sheets = <String, ({String cue, List<int> Function(String) encode})>{
      'Latin-1 text': (
        cue: 'TITLE "Café"\n$perTrackCue',
        encode: latin1.encode,
      ),
      'UTF-16 text': (
        cue: perTrackCue,
        encode: (text) => [
              0xFF, 0xFE, // little-endian byte-order mark
              for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
            ],
      ),
      'CR-only line endings': (
        cue: perTrackCue.replaceAll('\n', '\r'),
        encode: utf8.encode,
      ),
      'lowercase keywords': (
        cue: perTrackCue.toLowerCase(),
        encode: utf8.encode,
      ),
    };
    for (final MapEntry(key: name, value: (:cue, :encode)) in sheets.entries) {
      test('CUE sheet with $name', () async {
        final query = await scanAndQuery(
          cue,
          {'1.flac': 15000, '2.flac': 15000, '3.flac': 15000},
          encode: encode,
        );

        expect(query.discId, '0c025803');
        expect(query.frameOffsets, [150, 15150, 30150]);
      });
    }

    group('with data tracks (#159)', () {
      test('data track first, in its own file', () async {
        final query = await scanAndQuery(
          '''
FILE "1.iso" BINARY
  TRACK 01 MODE1/2048
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    PREGAP 00:02:00
    INDEX 01 00:00:00
FILE "3.flac" WAVE
  TRACK 03 AUDIO
    INDEX 01 00:00:00
''',
          {'2.flac': 15000, '3.flac': 15000},
          imageBytes: {'1.iso': 4500 * 2048},
        );

        expect(query.frameOffsets, [150, 4800, 19800]);
        expect(query.totalSeconds, 464);
        expect(query.discId, '1801ce03');
      });

      test('data tracks first, in one image of the whole disc', () async {
        final query = await scanAndQuery(
          '''
FILE "image.bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
  TRACK 02 MODE1/2352
    PREGAP 00:02:00
    INDEX 01 00:40:00
  TRACK 03 AUDIO
    INDEX 00 00:58:00
    INDEX 01 01:00:00
  TRACK 04 AUDIO
    INDEX 01 02:00:00
''',
          {},
          imageBytes: {'image.bin': 15000 * 2352},
        );

        expect(query.frameOffsets, [150, 3300, 4800, 9300]);
        expect(query.totalSeconds, 204);
        expect(query.discId, '1b00ca04');
      });

      // An Enhanced CD keeps its data track in a second session, whose
      // INDEX 01 is 11400 frames after the end of the audio however the
      // sheet writes the pregap.
      final dataTracks = <String, ({String lines, int frames})>{
        'no pregap': (lines: 'INDEX 01 00:00:00', frames: 4500),
        'a PREGAP line': (
          lines: 'PREGAP 00:02:00\n    INDEX 01 00:00:00',
          frames: 4500
        ),
        'the pregap in the file': (
          lines: 'INDEX 00 00:00:00\n    INDEX 01 00:02:00',
          frames: 4650
        ),
      };
      for (final MapEntry(key: name, value: (:lines, :frames))
          in dataTracks.entries) {
        test('Enhanced CD whose data track has $name', () async {
          final query = await scanAndQuery(
            '''
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:00:00
FILE "3.bin" BINARY
  TRACK 03 MODE2/2352
    $lines
''',
            {'1.flac': 15000, '2.flac': 15000},
            imageBytes: {'3.bin': frames * 2352},
          );

          expect(query.frameOffsets, [150, 15150, 41550]);
          expect(query.totalSeconds, 614);
          expect(query.discId, '14026403');
        });
      }

      const dataFirstCue = '''
FILE "1.bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    INDEX 01 00:00:00
''';
      final unreadable = <String,
          ({String cue, Map<String, int> imageBytes, String message})>{
        'data file missing from disk': (
          cue: dataFirstCue,
          imageBytes: {},
          message: '1.bin',
        ),
        'data file that is not a whole number of sectors': (
          cue: dataFirstCue,
          imageBytes: {'1.bin': 4500 * 2048},
          message: '1.bin',
        ),
        'tracks with different sector sizes in one file': (
          cue: '''
FILE "1.bin" BINARY
  TRACK 01 MODE1/2048
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 01 01:00:00
''',
          imageBytes: {'1.bin': 2048 * 2352},
          message: 'sector sizes',
        ),
        'data track after audio in the same file': (
          cue: '''
FILE "1.bin" BINARY
  TRACK 01 AUDIO
    INDEX 01 00:00:00
  TRACK 02 MODE2/2352
    INDEX 01 01:00:00
''',
          imageBytes: {'1.bin': 9000 * 2352},
          message: 'Track 2',
        ),
        'data track of unknown sector size': (
          cue: dataFirstCue.replaceFirst('MODE1/2352', 'DATA'),
          imageBytes: {'1.bin': 4500 * 2352},
          message: 'Track 1',
        ),
        'only data tracks': (
          cue: '''
FILE "1.bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
''',
          imageBytes: {'1.bin': 4500 * 2352},
          message: 'no audio tracks',
        ),
      };
      for (final MapEntry(key: name, value: (:cue, :imageBytes, :message))
          in unreadable.entries) {
        test('$name => error, and no disc ID is stored', () async {
          final scanned =
              await scan(cue, {'2.flac': 15000}, imageBytes: imageBytes);
          final result = await scanned.useCase
              .execute(album: scanned.album, tracks: scanned.tracks);

          expect(
            result,
            isA<GnudbLookupError>()
                .having((e) => e.message, 'message', contains(message)),
          );
          expect((await scannedRepo.getAllNonDeleted()).single.gnudbDiscId,
              isNull);
        });
      }
    });
  });
}
