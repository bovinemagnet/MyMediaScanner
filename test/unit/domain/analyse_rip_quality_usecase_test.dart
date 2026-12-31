// Author: Paul Snow

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_defect_detector/audio_defect_detector.dart' as add;
import 'package:dart_cue/dart_cue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/core/utils/flac_reader.dart';
import 'package:dart_accuraterip/dart_accuraterip.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/services/cue_track_planner.dart';
import 'package:mymediascanner/domain/usecases/analyse_rip_quality_usecase.dart';

// ---------------------------------------------------------------------------
// Synchronous IsolateRunner — runs the closure inline on the test thread so
// tests can drive the FLAC decode, AccurateRip CRC, and click-detection
// paths without spinning up real isolates (closures capture mocks that are
// not isolate-safe).
// ---------------------------------------------------------------------------

Future<R> _syncIsolateRunner<R>(FutureOr<R> Function() computation) async {
  return await computation();
}

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class MockRipLibraryRepository extends Mock implements IRipLibraryRepository {}

class MockFlacDecoder extends Mock implements FlacDecoder {}

class MockAccurateRipClient extends Mock implements AccurateRipClient {}

// ---------------------------------------------------------------------------
// Test helpers
// ---------------------------------------------------------------------------

/// Builds a minimal [RipTrack] for testing purposes.
///
/// The [filePath] defaults to a non-existent path so that [_tryParseLog]
/// catches the directory-listing exception and returns null, allowing tests
/// to exercise the flac-availability branch without real filesystem I/O.
RipTrack _track({
  required String id,
  required int trackNumber,
  int discNumber = 1,
  String? filePath,
}) =>
    RipTrack(
      id: id,
      ripAlbumId: 'album-1',
      discNumber: discNumber,
      trackNumber: trackNumber,
      filePath: filePath ?? '/fake/path/track$trackNumber.flac',
      fileSizeBytes: 30000000,
      updatedAt: 0,
    );

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late AnalyseRipQualityUseCase useCase;
  late MockRipLibraryRepository mockRepo;
  late MockFlacDecoder mockFlacDecoder;
  late MockAccurateRipClient mockArClient;

  setUpAll(() {
    // The AR-path tests use `mockArClient.queryDisc(any())`, which forces
    // mocktail to register a fallback value for AccurateRipDiscId.
    registerFallbackValue(AccurateRipDiscId.fromTrackSampleCounts(const [1]));
  });

  setUp(() {
    mockRepo = MockRipLibraryRepository();
    when(() => mockRepo.runInTransaction(any())).thenAnswer(
        (inv) => (inv.positionalArguments.first as Future<void> Function())());
    mockFlacDecoder = MockFlacDecoder();
    mockArClient = MockAccurateRipClient();

    useCase = AnalyseRipQualityUseCase(
      repository: mockRepo,
      flacDecoder: mockFlacDecoder,
      accurateRipClient: mockArClient,
      isolateRunner: _syncIsolateRunner,
      canReadFile: (_) async => true,
    );
  });

  group('execute', () {
    group('returns empty stream when album has no tracks', () {
      test('execute_withNoTracks_emitsNothing', () async {
        // Arrange
        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => []);

        // Act
        final events = await useCase.execute('album-1').toList();

        // Assert
        expect(events, isEmpty);
        verifyNever(() => mockFlacDecoder.isAvailable());
        verifyNever(() => mockRepo.updateTrackQuality(any()));
      });
    });

    group('marks tracks as not_checked when flac decoder is unavailable', () {
      test(
          'execute_withTracksAndFlacUnavailable_updatesAllTracksAsNotChecked',
          () async {
        // Arrange
        // Non-existent paths cause _tryParseLog to catch an IO exception and
        // return null, so all tracks proceed to the flac availability check.
        final tracks = [
          _track(id: 'track-1', trackNumber: 1),
          _track(id: 'track-2', trackNumber: 2),
        ];

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        // Drain the stream so all async* yields and awaits complete.
        await useCase.execute('album-1').drain<void>();

        // Assert — every track must be marked not_checked exactly once
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_checked',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        verify(() => mockRepo.updateTrackQuality(
              'track-2',
              arStatus: 'not_checked',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
      });
    });

    group('yields initial progress with correct track count', () {
      test(
          'execute_withTwoTracks_firstProgressEventHasTotalTracksOfTwo',
          () async {
        // Arrange
        final tracks = [
          _track(id: 'track-1', trackNumber: 1),
          _track(id: 'track-2', trackNumber: 2),
        ];

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        // Collect only the first emitted progress event before draining the
        // remainder so we do not block on the Isolate.run paths.
        final firstEvent =
            await useCase.execute('album-1').first;

        // Assert
        expect(firstEvent.totalTracks, equals(2));
        expect(firstEvent.currentTrack, equals(0));
        expect(firstEvent.currentStep, equals('Parsing log'));
      });

      test(
          'execute_withSingleTrack_firstProgressEventHasTotalTracksOfOne',
          () async {
        // Arrange
        final tracks = [_track(id: 'track-1', trackNumber: 1)];

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        final firstEvent = await useCase.execute('album-1').first;

        // Assert
        expect(firstEvent.totalTracks, equals(1));
      });
    });

    group('applies log results when AccurateRip status is verified', () {
      test(
          'execute_withVerifiedEacLog_updatesTrackAsVerifiedWithLogFields',
          () async {
        // Arrange — write an EAC log containing a verified track into a
        // temp directory and point the track's filePath at that directory.
        final tempDir =
            await Directory.systemTemp.createTemp('riplog_verified_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        const logContent = '''
Exact Audio Copy V1.6 from 23. October 2019

EAC extraction logfile from 15. March 2026

Artist / Title / Year : Test Artist / Test Album / 2024
Format                : FLAC (Tracks)
Used drive            : ASUS BW-16D1HT   Adapter: 1   ID: 0

Read mode             : Secure

Track  1

     Filename C:\\Music\\TestAlbum\\01 - Track One.flac

     Peak level 96.2 %
     Track quality 99.8 %
     Test CRC 882B01BE
     Copy CRC 882B01BE
     Accurately ripped (confidence 1)  [F4E2268A]  (AR v2 signature: A1B2C3D4)
     Copy OK


All tracks accurately ripped

No errors occurred

End of status report

==== Log checksum ABCDEF1234567890ABCDEF1234567890 ====
''';
        await File('${tempDir.path}/rip.log').writeAsString(logContent);

        final track = _track(
          id: 'track-1',
          trackNumber: 1,
          filePath: '${tempDir.path}/01 - Track One.flac',
        );

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [track]);
        // flac unavailable stops the pipeline after the log branch so we
        // do not exercise the Isolate.run paths.
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arConfidence: any(named: 'arConfidence'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              peakLevel: any(named: 'peakLevel'),
              trackQuality: any(named: 'trackQuality'),
              copyCrc: any(named: 'copyCrc'),
              ripLogSource: any(named: 'ripLogSource'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        await useCase.execute('album-1').drain<void>();

        // Assert — verified branch writes AR fields and log-derived metrics.
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'verified',
              arConfidence: 1,
              arCrcV1: 'F4E2268A',
              arCrcV2: 'A1B2C3D4',
              peakLevel: any(named: 'peakLevel'),
              trackQuality: any(named: 'trackQuality'),
              copyCrc: '882B01BE',
              ripLogSource: 'EAC',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        // Verified tracks do not need further analysis, so not_checked must
        // not be written.
        verifyNever(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_checked',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            ));
      });
    });

    group(
        'falls through to defect detection when AccurateRip is unreachable',
        () {
      test(
          'execute_withFlacAvailable_andUnknownSampleCounts_runsDefectDetection',
          () async {
        // Arrange
        // The fake file path means _tryParseLog fails (no log) and
        // FlacReader.readMetadata returns null, which makes
        // sampleCounts.every((c) => c > 0) false, so the AR query is
        // skipped and the pipeline falls into step 3 (defect detection).
        final track = _track(id: 'track-1', trackNumber: 1);
        // 0.1 s of 16-bit stereo silence at 44.1 kHz: 4 bytes/frame *
        // 4410 frames = 17 640 bytes. Silence has no clicks/pops, so the
        // detector returns an empty defects list deterministically.
        final pcmData = Uint8List(17640);

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [track]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenAnswer((_) async => pcmData);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        await useCase.execute('album-1').drain<void>();

        // Assert — track is marked not_found (AR could not verify) with
        // every defect-type count explicitly zeroed (silence in, no
        // defects out). AccurateRip must NOT be queried because sample
        // counts were unknown.
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_found',
              clickCount: 0,
              popCount: 0,
              clippingCount: 0,
              dropoutCount: 0,
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        // AccurateRip is unreachable when sample counts are unknown, so the
        // client should not be touched at all.
        verifyZeroInteractions(mockArClient);
      });

      test(
          'execute_withInjectedDetector_partitionsDefectsByType',
          () async {
        // Arrange — inject a fake DefectDetector returning one defect of
        // each DefectType plus a known aggregateConfidence so we can
        // assert the use case partitions counts correctly and forwards
        // the confidence verbatim.
        final track = _track(id: 'track-1', trackNumber: 1);
        final pcmData = Uint8List(17640);

        const aggregate = 0.42;
        const result = add.AnalysisResult(
          defects: [
            add.Defect(
              offset: Duration.zero,
              length: Duration(milliseconds: 1),
              type: add.DefectType.click,
              confidence: 0.9,
              channel: 0,
              sampleIndex: 100,
              amplitude: 0.95,
            ),
            add.Defect(
              offset: Duration(milliseconds: 50),
              length: Duration(milliseconds: 5),
              type: add.DefectType.pop,
              confidence: 0.8,
              channel: 1,
              sampleIndex: 2205,
              amplitude: 0.85,
            ),
            add.Defect(
              offset: Duration(milliseconds: 200),
              length: Duration(milliseconds: 1),
              type: add.DefectType.clipping,
              confidence: 0.95,
              channel: 0,
              sampleIndex: 8820,
              amplitude: 0.99,
            ),
            add.Defect(
              offset: Duration(milliseconds: 500),
              length: Duration(milliseconds: 20),
              type: add.DefectType.dropout,
              confidence: 0.7,
              channel: 1,
              sampleIndex: 22050,
              amplitude: 0.0,
            ),
          ],
          aggregateConfidence: aggregate,
          metadata: add.AudioMetadata(
            sampleRate: 44100,
            bitDepth: 16,
            channels: 2,
            duration: Duration(milliseconds: 100),
          ),
        );

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [track]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenAnswer((_) async => pcmData);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        useCase = AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          defectDetector: (_, {required format, required config}) => result,
        );

        // Act
        await useCase.execute('album-1').drain<void>();

        // Assert — one defect per type, aggregate confidence forwarded.
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_found',
              clickCount: 1,
              popCount: 1,
              clippingCount: 1,
              dropoutCount: 1,
              defectConfidence: aggregate,
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
      });
    });

    group('AccurateRip verified path', () {
      test(
          'execute_withMatchingArEntry_marksTrackVerifiedWithConfidence',
          () async {
        // Arrange
        // 0.1 s of 16-bit stereo silence at 44.1 kHz. The exact bytes do
        // not matter — what matters is that the locally computed v1/v2
        // CRC for this buffer exactly equals the entry CRC we seed in
        // the AR result, so production code takes the "match" branch.
        final track = _track(id: 'track-1', trackNumber: 1);
        final pcmData = Uint8List(17640);

        // Compute the expected v1 CRC the same way the use case does.
        // isFirst/isLast are true because this is the only track in the
        // album.
        final expectedV1 = computeArV1(
          pcmData,
          isFirstTrack: true,
          isLastTrack: true,
        );

        // Stand up an AR response whose only entry's CRC equals the
        // locally computed v1, with a non-zero confidence so we can
        // assert it was forwarded to the repository.
        final arResult = AccurateRipDiscResult(tracks: [
          AccurateRipTrackResult(
            trackNumber: 1,
            entries: [
              AccurateRipEntry(
                confidence: 7,
                crc: expectedV1,
                frame450Crc: 0,
              ),
            ],
          ),
        ]);

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [track]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenAnswer((_) async => pcmData);
        when(() => mockArClient.queryDisc(any()))
            .thenAnswer((_) async => arResult);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arConfidence: any(named: 'arConfidence'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Build a use case whose metadata reader returns synthetic
        // STREAMINFO with non-zero totalSamples so the AR query path is
        // reachable (the default reader returns null for fake paths).
        useCase = AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          flacMetadataReader: (_) async =>
              const FlacMetadata(totalSamples: 4410),
        );

        // Act
        await useCase.execute('album-1').drain<void>();

        // Assert — verified branch: confidence forwarded, CRCs in hex.
        final expectedV1Hex =
            expectedV1.toRadixString(16).padLeft(8, '0').toUpperCase();
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'verified',
              arConfidence: 7,
              arCrcV1: expectedV1Hex,
              arCrcV2: any(named: 'arCrcV2'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        // Click detection must not run when AR verified the track.
        verifyNever(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_found',
              clickCount: any(named: 'clickCount'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            ));
      });
    });

    group('AccurateRip mismatch path', () {
      test(
          'execute_withNonMatchingArEntry_marksTrackMismatchAndSkipsClickDetection',
          () async {
        // Arrange — same shape as the verified test, but the AR entry's
        // CRC is deliberately set to a value that cannot match either
        // computed v1 or v2 (silence's locally computed CRCs are not
        // 0xDEADBEEF).
        final track = _track(id: 'track-1', trackNumber: 1);
        final pcmData = Uint8List(17640);

        const arResult = AccurateRipDiscResult(tracks: [
          AccurateRipTrackResult(
            trackNumber: 1,
            entries: [
              AccurateRipEntry(
                confidence: 3,
                crc: 0xDEADBEEF,
                frame450Crc: 0,
              ),
            ],
          ),
        ]);

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [track]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenAnswer((_) async => pcmData);
        when(() => mockArClient.queryDisc(any()))
            .thenAnswer((_) async => arResult);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        useCase = AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          flacMetadataReader: (_) async =>
              const FlacMetadata(totalSamples: 4410),
        );

        // Act
        await useCase.execute('album-1').drain<void>();

        // Assert — mismatch branch: CRCs forwarded but no confidence
        // (the entry was wrong, so no submission's confidence applies).
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'mismatch',
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        // Click detection must NOT run when AR returned a (mismatching)
        // entry — the mismatch branch is terminal for this track.
        verifyNever(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_found',
              clickCount: any(named: 'clickCount'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            ));
      });
    });

    group('multi-disc albums (#165)', () {
      // Sample counts per file. Each is over ten sectors, so the first
      // and last five sectors that AccurateRip skips do not overlap.
      const sampleCounts = {
        '/fake/d1t1.flac': 588 * 12,
        '/fake/d1t2.flac': 588 * 13,
        '/fake/d2t1.flac': 588 * 15,
        '/fake/d2t2.flac': 588 * 17,
      };

      /// PCM that is different for every file and never silent: silence has
      /// the same checksum whichever sectors are skipped.
      Uint8List pcmFor(String path) {
        final samples = sampleCounts[path]!;
        return Uint8List.fromList([
          for (var i = 0; i < samples * 4; i++) (i * 31 + samples) % 251 + 1,
        ]);
      }

      /// An album of two discs with two tracks each. Disc 2's tracks are
      /// numbered from [disc2FirstTrack].
      List<RipTrack> twoDiscs({int disc2FirstTrack = 1}) => [
            _track(id: 'd1t1', trackNumber: 1, filePath: '/fake/d1t1.flac'),
            _track(id: 'd1t2', trackNumber: 2, filePath: '/fake/d1t2.flac'),
            _track(
                id: 'd2t1',
                discNumber: 2,
                trackNumber: disc2FirstTrack,
                filePath: '/fake/d2t1.flac'),
            _track(
                id: 'd2t2',
                discNumber: 2,
                trackNumber: disc2FirstTrack + 1,
                filePath: '/fake/d2t2.flac'),
          ];

      AccurateRipDiscId discIdOf(List<String> paths) =>
          AccurateRipDiscId.fromTrackSampleCounts(
              [for (final path in paths) sampleCounts[path]!]);
      final disc1 = discIdOf(['/fake/d1t1.flac', '/fake/d1t2.flac']);
      final disc2 = discIdOf(['/fake/d2t1.flac', '/fake/d2t2.flac']);

      /// What AccurateRip holds for a disc of two tracks ripped perfectly.
      AccurateRipDiscResult perfectRip(
              String first, String last, int confidence) =>
          AccurateRipDiscResult(tracks: [
            for (final (i, path) in [first, last].indexed)
              AccurateRipTrackResult(trackNumber: i + 1, entries: [
                AccurateRipEntry(
                  confidence: confidence,
                  crc: computeArV1(pcmFor(path),
                      isFirstTrack: i == 0, isLastTrack: i == 1),
                  frame450Crc: 0,
                ),
              ]),
          ]);

      late List<int> queried;
      late Map<String, ({String? status, int? confidence})> written;

      /// Makes AccurateRip know only the discs in [known], keyed by their
      /// first disc ID, and records the queries and the written statuses.
      void stub(List<RipTrack> tracks, Map<int, AccurateRipDiscResult> known) {
        queried = [];
        written = {};
        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any())).thenAnswer(
            (inv) async => pcmFor(inv.positionalArguments.single as String));
        when(() => mockArClient.queryDisc(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.single as AccurateRipDiscId;
          queried.add(id.discId1);
          return known[id.discId1];
        });
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arConfidence: any(named: 'arConfidence'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((inv) async {
          written[inv.positionalArguments.single as String] = (
            status: inv.namedArguments[#arStatus] as String?,
            confidence: inv.namedArguments[#arConfidence] as int?,
          );
        });
      }

      AnalyseRipQualityUseCase build({
        FlacMetadataReader? metadataReader,
        bool realIsolates = false,
      }) =>
          AnalyseRipQualityUseCase(
            repository: mockRepo,
            flacDecoder: mockFlacDecoder,
            accurateRipClient: mockArClient,
            isolateRunner: realIsolates ? null : _syncIsolateRunner,
            flacMetadataReader: metadataReader ??
                (path) async => FlacMetadata(totalSamples: sampleCounts[path]),
          );

      final bothDiscs = {
        disc1.discId1: perfectRip('/fake/d1t1.flac', '/fake/d1t2.flac', 5),
        disc2.discId1: perfectRip('/fake/d2t1.flac', '/fake/d2t2.flac', 9),
      };
      const allVerified = {
        'd1t1': (status: 'verified', confidence: 5),
        'd1t2': (status: 'verified', confidence: 5),
        'd2t1': (status: 'verified', confidence: 9),
        'd2t2': (status: 'verified', confidence: 9),
      };

      test('the fixture checksum depends on the first and last track flags',
          () {
        final pcm = pcmFor('/fake/d2t1.flac');
        final checksums = {
          for (final first in [true, false])
            for (final last in [true, false])
              computeArV1(pcm, isFirstTrack: first, isLastTrack: last),
        };
        expect(checksums, hasLength(4));
      });

      // The real isolates check that the closures stay sendable on the
      // AccurateRip path.
      for (final realIsolates in [false, true]) {
        test(
            'each disc is looked up and verified on its own'
            '${realIsolates ? ', with the real Isolate.run' : ''}', () async {
          stub(twoDiscs(), bothDiscs);

          final events = await build(realIsolates: realIsolates)
              .execute('album-1')
              .toList();

          expect(queried, [disc1.discId1, disc2.discId1]);
          expect(written, allVerified);
          expect(events.where((e) => e.currentStep == 'Complete'),
              hasLength(1));
          expect(events.last.currentTrack, 4);
        });
      }

      test('disc 2 numbered on from disc 1 is verified', () async {
        stub(twoDiscs(disc2FirstTrack: 3), bothDiscs);

        await build().execute('album-1').drain<void>();

        expect(written, allVerified);
      });

      test('a disc AccurateRip does not know leaves the other verified',
          () async {
        stub(twoDiscs(), {disc2.discId1: bothDiscs[disc2.discId1]!});

        await build().execute('album-1').drain<void>();

        expect(written.map((id, w) => MapEntry(id, w.status)), {
          'd1t1': 'not_found',
          'd1t2': 'not_found',
          'd2t1': 'verified',
          'd2t2': 'verified',
        });
      });

      test('an unreadable length on one disc leaves the other verified',
          () async {
        stub(twoDiscs(), bothDiscs);

        await build(
          metadataReader: (path) async => path == '/fake/d1t2.flac'
              ? null
              : FlacMetadata(totalSamples: sampleCounts[path]),
        ).execute('album-1').drain<void>();

        expect(queried, [disc2.discId1]);
        expect(written['d1t1']!.status, 'not_found');
        expect(written['d2t1']!.status, 'verified');
        expect(written['d2t2']!.status, 'verified');
      });

      test('a failed query for one disc leaves the other verified', () async {
        stub(twoDiscs(), bothDiscs);
        when(() => mockArClient.queryDisc(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.single as AccurateRipDiscId;
          if (id.discId1 == disc1.discId1) throw Exception('offline');
          return bothDiscs[id.discId1];
        });

        await build().execute('album-1').drain<void>();

        expect(written['d1t1']!.status, 'not_found');
        expect(written['d2t1']!.status, 'verified');
      });
    });

    group('CUE sheets (#163)', () {
      const image = '/fake/Album.flac';

      // INDEX 01 at frames 0, 13 and 31, which are not whole milliseconds.
      // Each track is over ten sectors, so the sectors that AccurateRip
      // skips on the first and last track do not overlap.
      const imageSheet = '''
FILE "Album.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    INDEX 00 00:00:12
    INDEX 01 00:00:13
  TRACK 03 AUDIO
    INDEX 01 00:00:31
''';
      const imageSamples = 588 * 50;
      const trackSamples = [588 * 13, 588 * 18, 588 * 19];

      /// Never silent, and different at every position.
      final imagePcm = Uint8List.fromList([
        for (var i = 0; i < imageSamples * 4; i++) (i * 31 + i ~/ 251) % 255 + 1,
      ]);

      /// The part of the image that holds the track at [index].
      Uint8List pcmOf(int index) {
        final start = trackSamples.take(index).fold(0, (a, b) => a + b);
        return imagePcm.sublist(start * 4, (start + trackSamples[index]) * 4);
      }

      final discId = AccurateRipDiscId.fromTrackSampleCounts(trackSamples);

      late List<AccurateRipDiscId> queried;
      late Map<String, ({String? status, int? confidence})> written;

      /// Analyses the tracks that a scan makes from [sheet]. AccurateRip
      /// knows the disc in the image when [known], with a different
      /// confidence for every track.
      Future<List<QualityAnalysisProgress>> analyse(
        String sheet, {
        bool known = true,
        bool realIsolates = false,
        Uint8List Function(String path)? decode,
        int? Function(String path)? samples,
        DefectDetector? detector,
      }) {
        queried = [];
        written = {};
        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => [
                  for (final plan
                      in planCueTracks(parseCueSheet(sheet)!, '/fake',
                          libraryRoot: '/fake'))
                    RipTrack(
                      id: 't${plan.trackNumber}',
                      ripAlbumId: 'album-1',
                      trackNumber: plan.trackNumber,
                      filePath: plan.filePath,
                      fileSizeBytes: 0,
                      updatedAt: 0,
                      startMs: plan.startMs,
                      endMs: plan.endMs,
                    ),
                ]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any())).thenAnswer((inv) async =>
            (decode ?? (_) => imagePcm)(
                inv.positionalArguments.single as String));
        when(() => mockArClient.queryDisc(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.single as AccurateRipDiscId;
          queried.add(id);
          if (!known || id.discId1 != discId.discId1) return null;
          return AccurateRipDiscResult(tracks: [
            for (var i = 0; i < trackSamples.length; i++)
              AccurateRipTrackResult(trackNumber: i + 1, entries: [
                AccurateRipEntry(
                  confidence: i + 5,
                  crc: computeArV2(pcmOf(i),
                      isFirstTrack: i == 0,
                      isLastTrack: i == trackSamples.length - 1),
                  frame450Crc: 0,
                ),
              ]),
          ]);
        });
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arConfidence: any(named: 'arConfidence'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((inv) async {
          written[inv.positionalArguments.single as String] = (
            status: inv.namedArguments[#arStatus] as String?,
            confidence: inv.namedArguments[#arConfidence] as int?,
          );
        });

        return AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: realIsolates ? null : _syncIsolateRunner,
          flacMetadataReader: (path) async => FlacMetadata(
              totalSamples: (samples ?? (_) => imageSamples)(path)),
          defectDetector: detector,
          canReadFile: (_) async => true,
        ).execute('album-1').toList();
      }

      for (final realIsolates in [false, true]) {
        test(
            'each track of an image is verified on its own part of it'
            '${realIsolates ? ', with the real Isolate.run' : ''}', () async {
          final events =
              await analyse(imageSheet, realIsolates: realIsolates);

          expect(queried.map((id) => (id.discId1, id.discId2, id.cddbDiscId)),
              [(discId.discId1, discId.discId2, discId.cddbDiscId)]);
          expect(written, {
            't1': (status: 'verified', confidence: 5),
            't2': (status: 'verified', confidence: 6),
            't3': (status: 'verified', confidence: 7),
          });
          expect(events.last.failedTracks, 0);
          verify(() => mockFlacDecoder.decode(image)).called(1);
        });
      }

      test('defects are counted on the part of the image a track holds',
          () async {
        final scanned = <Uint8List>[];

        await analyse(imageSheet, known: false, detector: (
          pcmData, {
          required format,
          required config,
        }) {
          scanned.add(pcmData);
          return add.analysePcm(pcmData, format: format, config: config);
        });

        expect(scanned, [pcmOf(0), pcmOf(1), pcmOf(2)]);
        expect(
            scanned.map((pcm) => pcm.buffer.lengthInBytes),
            trackSamples.map((samples) => samples * 4),
            reason: 'a view would send the whole image to every isolate');
      });

      test('an image that cannot be decoded is tried once', () async {
        final events = await analyse(imageSheet,
            decode: (path) => throw FlacDecodeException(path));

        expect(events.last.failedTracks, 3);
        expect(written.values.map((w) => w.status),
            ['not_checked', 'not_checked', 'not_checked']);
        verify(() => mockFlacDecoder.decode(image)).called(1);
      });

      test('tracks that an incomplete image does not hold fail', () async {
        // The image stops inside track 2.
        const samples = 588 * 20;

        final events = await analyse(imageSheet,
            samples: (_) => samples,
            decode: (_) => imagePcm.sublist(0, samples * 4));

        expect(queried, isEmpty);
        expect(events.last.failedTracks, 2);
        expect(written.map((id, w) => MapEntry(id, w.status)), {
          't1': 'not_found',
          't2': 'not_checked',
          't3': 'not_checked',
        });
      });

      test('a file that holds one track is still analysed whole', () async {
        // Track 2 starts after a pregap, which belongs to its file.
        const sheet = '''
FILE "1.flac" WAVE
  TRACK 01 AUDIO
    INDEX 01 00:00:00
FILE "2.flac" WAVE
  TRACK 02 AUDIO
    INDEX 00 00:00:00
    INDEX 01 00:00:20
''';
        final scanned = <int>[];

        await analyse(sheet, known: false, detector: (
          pcmData, {
          required format,
          required config,
        }) {
          scanned.add(pcmData.length);
          return add.analysePcm(pcmData, format: format, config: config);
        });

        expect(queried.single.discId1,
            AccurateRipDiscId.fromTrackSampleCounts(
                const [imageSamples, imageSamples]).discId1);
        expect(scanned, [imagePcm.length, imagePcm.length]);
      });
    });

    group('audio that is not in CD format (#166)', () {
      /// Samples in every file: odd, so that mono PCM is not a whole number
      /// of stereo samples.
      const samples = 588 * 20 + 1;
      const cd = FlacMetadata(
          totalSamples: samples,
          sampleRate: 44100,
          bitsPerSample: 16,
          channels: 2);

      late List<int> queried;
      late Map<String, String?> statuses;
      late List<({int rate, int bits, int channels, int samples})> scanned;

      /// Analyses [tracks] of files in the given [formats], with the real
      /// defect detector. AccurateRip knows none of the discs.
      Future<List<QualityAnalysisProgress>> analyse(
          List<RipTrack> tracks, Map<String, FlacMetadata?> formats) {
        queried = [];
        statuses = {};
        scanned = [];
        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any())).thenAnswer((inv) async {
          final format = formats[inv.positionalArguments.single];
          return Uint8List(samples * (format?.channels ?? 2) * 2);
        });
        when(() => mockArClient.queryDisc(any())).thenAnswer((inv) async {
          final id = inv.positionalArguments.single as AccurateRipDiscId;
          queried.add(id.trackCount);
          return null;
        });
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((inv) async {
          statuses[inv.positionalArguments.single as String] =
              inv.namedArguments[#arStatus] as String?;
        });

        return AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          flacMetadataReader: (path) async => formats[path],
          defectDetector: (pcmData, {required format, required config}) {
            scanned.add((
              rate: format.sampleRate,
              bits: format.bitDepth,
              channels: format.channels,
              samples: pcmData.length ~/ format.bytesPerFrame,
            ));
            return add.analysePcm(pcmData, format: format, config: config);
          },
        ).execute('album-1').toList();
      }

      for (final (name, rate, bits, channels) in [
        ('mono', 44100, 16, 1),
        ('96 kHz', 96000, 16, 2),
        ('24-bit', 44100, 24, 2),
        ('8 kHz 8-bit mono', 8000, 8, 1),
      ]) {
        test('$name audio is described as it is and not looked up', () async {
          final events = await analyse([
            _track(id: 't1', trackNumber: 1, filePath: '/fake/1.flac'),
          ], {
            '/fake/1.flac': FlacMetadata(
                totalSamples: samples,
                sampleRate: rate,
                bitsPerSample: bits,
                channels: channels),
          });

          expect(scanned, [
            // The decoder converts every bit depth to 16.
            (rate: rate, bits: 16, channels: channels, samples: samples),
          ]);
          expect(queried, isEmpty);
          expect(statuses, {'t1': 'not_found'});
          expect(events.last.failedTracks, 0);
        });
      }

      test('one track that is not CD audio leaves only its disc out',
          () async {
        await analyse([
          _track(id: 'd1t1', trackNumber: 1, filePath: '/fake/1.flac'),
          _track(id: 'd1t2', trackNumber: 2, filePath: '/fake/2.flac'),
          _track(
              id: 'd2t1',
              discNumber: 2,
              trackNumber: 1,
              filePath: '/fake/3.flac'),
        ], {
          '/fake/1.flac': cd,
          '/fake/2.flac': const FlacMetadata(
              totalSamples: samples,
              sampleRate: 48000,
              bitsPerSample: 16,
              channels: 2),
          '/fake/3.flac': cd,
        });

        expect(queried, [1]);
        expect(scanned.map((s) => s.rate), [44100, 48000, 44100]);
      });

      test('a file whose format is unknown is taken for CD audio', () async {
        await analyse([
          _track(id: 't1', trackNumber: 1, filePath: '/fake/1.flac'),
        ], {'/fake/1.flac': null});

        expect(scanned,
            [(rate: 44100, bits: 16, channels: 2, samples: samples)]);
      });

      test('a CUE image is cut at its own sample rate', () async {
        // Track 2 starts at sector 7 (93.3 ms, stored as 93).
        await analyse([
          _track(id: 't1', trackNumber: 1, filePath: '/fake/a.flac')
              .copyWith(startMs: 0, endMs: 93),
          _track(id: 't2', trackNumber: 2, filePath: '/fake/a.flac')
              .copyWith(startMs: 93),
        ], {
          '/fake/a.flac': const FlacMetadata(
              totalSamples: samples,
              sampleRate: 96000,
              bitsPerSample: 24,
              channels: 1),
        });

        const track2Start = 7 * 96000 ~/ 75;
        expect(scanned, [
          (rate: 96000, bits: 16, channels: 1, samples: track2Start),
          (rate: 96000, bits: 16, channels: 1, samples: samples - track2Start),
        ]);
        expect(queried, isEmpty);
      });
    });

    group('rip logs in the album folder', () {
      // Track lengths in CD sectors of 588 samples.
      const sectors = {
        'd1t1.flac': 100,
        'd1t2.flac': 200,
        'd2t1.flac': 300,
        'd2t2.flac': 400,
      };

      /// An EAC log that verifies every track of a disc. [lengths] are the
      /// track lengths in sectors, listed in the log's table of contents
      /// unless [withToc] is false.
      String eacLog(List<int> lengths,
          {required int confidence, bool withToc = true}) {
        final log = StringBuffer('Exact Audio Copy V1.6 from 23. October 2019\n'
            '\nEAC extraction logfile from 15. March 2026\n\n'
            'Used drive            : X   Adapter: 1   ID: 0\n\n');
        if (withToc) {
          log.write('TOC of the extracted CD\n\n'
              '     Track |   Start  |  Length  | Start sector | End sector\n'
              '    -------------------------------------------------------\n');
          var start = 0;
          for (final (i, length) in lengths.indexed) {
            log.write('        ${i + 1}  |  0:00.00 |  0:00.00 |'
                '  $start  |  ${start + length - 1}\n');
            start += length;
          }
        }
        for (var i = 1; i <= lengths.length; i++) {
          log.write('\nTrack  $i\n\n     Filename C:\\Music\\$i.flac\n\n'
              '     Copy CRC 882B01BE\n'
              '     Accurately ripped (confidence $confidence)  [F4E2268A]\n'
              '     Copy OK\n');
        }
        log.write('\nEnd of status report\n');
        return log.toString();
      }

      List<int> utf16le(String text) => [
            0xFF, 0xFE, // byte-order mark
            for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
          ];

      /// Analyses an album made of [tracks] in a folder holding [logs], and
      /// returns the last status and confidence written for each track.
      /// FLAC decoding is unavailable, so a track that no log verifies ends
      /// up as not_checked.
      Future<Map<String, (String?, int?)>> analyse(
        List<({String file, int disc, int number})> tracks,
        Map<String, List<int>> logs,
      ) async {
        final dir = await Directory.systemTemp.createTemp('mms_rip_logs_');
        addTearDown(() => dir.delete(recursive: true));
        for (final MapEntry(key: name, value: bytes) in logs.entries) {
          await File('${dir.path}/$name').writeAsBytes(bytes);
        }

        when(() => mockRepo.getTracksForAlbum('album-1')).thenAnswer((_) async =>
            [
              for (final (:file, :disc, :number) in tracks)
                _track(
                    id: file,
                    discNumber: disc,
                    trackNumber: number,
                    filePath: '${dir.path}/$file'),
            ]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        final written = <String, (String?, int?)>{};
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              arConfidence: any(named: 'arConfidence'),
              arCrcV1: any(named: 'arCrcV1'),
              arCrcV2: any(named: 'arCrcV2'),
              peakLevel: any(named: 'peakLevel'),
              trackQuality: any(named: 'trackQuality'),
              copyCrc: any(named: 'copyCrc'),
              ripLogSource: any(named: 'ripLogSource'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((inv) async {
          written[inv.positionalArguments.single as String] = (
            inv.namedArguments[#arStatus] as String?,
            inv.namedArguments[#arConfidence] as int?,
          );
        });

        await AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          flacMetadataReader: (path) async => FlacMetadata(
              totalSamples: sectors[File(path).uri.pathSegments.last]! * 588),
          canReadFile: (_) async => true,
        ).execute('album-1').drain<void>();
        return written;
      }

      const oneDisc = [
        (file: 'd1t1.flac', disc: 1, number: 1),
        (file: 'd1t2.flac', disc: 1, number: 2),
      ];
      const twoDiscs = [
        ...oneDisc,
        (file: 'd2t1.flac', disc: 2, number: 1),
        (file: 'd2t2.flac', disc: 2, number: 2),
      ];
      const notChecked = ('not_checked', null);

      test('a UTF-16 log, as EAC writes, is read (#164)', () async {
        final written = await analyse(oneDisc, {
          'rip.log': utf16le(eacLog([100, 200], confidence: 7)),
        });

        expect(written, {
          'd1t1.flac': ('verified', 7),
          'd1t2.flac': ('verified', 7),
        });
      });

      test('a log that cannot be decoded does not hide the others (#164)',
          () async {
        final written = await analyse(oneDisc, {
          // Marked as UTF-8 but not valid UTF-8.
          for (final name in ['a.log', 'z.log'])
            name: [0xEF, 0xBB, 0xBF, 0xFF, 0xFF],
          'rip.log': utf8.encode(eacLog([100, 200], confidence: 7)),
        });

        expect(written['d1t1.flac'], ('verified', 7));
      });

      test("one disc's log does not verify another disc (#187)", () async {
        final written = await analyse(twoDiscs, {
          'disc1.log': utf8.encode(eacLog([100, 200], confidence: 7)),
        });

        expect(written, {
          'd1t1.flac': ('verified', 7),
          'd1t2.flac': ('verified', 7),
          'd2t1.flac': notChecked,
          'd2t2.flac': notChecked,
        });
      });

      for (final disc2First in [1, 3]) {
        test(
            'each disc uses its own log when disc 2 starts at track '
            '$disc2First (#187)', () async {
          final written = await analyse([
            ...oneDisc,
            (file: 'd2t1.flac', disc: 2, number: disc2First),
            (file: 'd2t2.flac', disc: 2, number: disc2First + 1),
          ], {
            'disc1.log': utf8.encode(eacLog([100, 200], confidence: 7)),
            'disc2.log': utf8.encode(eacLog([300, 400], confidence: 9)),
          });

          expect(written, {
            'd1t1.flac': ('verified', 7),
            'd1t2.flac': ('verified', 7),
            'd2t1.flac': ('verified', 9),
            'd2t2.flac': ('verified', 9),
          });
        });
      }

      // Without a table of contents there is no telling which disc a log
      // is for, so AccurateRip has to check the audio.
      final unmatched = {
        'has no table of contents':
            eacLog([100, 200], confidence: 7, withToc: false),
        'has one track length that differs':
            eacLog([100, 201], confidence: 7),
        'has fewer tracks than the disc': eacLog([100], confidence: 7),
      };
      for (final MapEntry(key: name, value: log) in unmatched.entries) {
        test('a multi-disc album ignores a log that $name (#187)', () async {
          final written =
              await analyse(twoDiscs, {'rip.log': utf8.encode(log)});

          expect(written.values, everyElement(notChecked));
        });
      }
    });

    group('reports decode failures instead of failing silently', () {
      test(
          'execute_withFailingDecoder_reportsFailedTrackCountInFinalEvent',
          () async {
        // Arrange — decoding every track throws, as happened when the
        // decode closure captured the async* generator's unsendable
        // completer and every Isolate.run spawn failed instantly.
        final tracks = [
          _track(id: 'track-1', trackNumber: 1),
          _track(id: 'track-2', trackNumber: 2),
        ];

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenThrow(const FlacDecodeException('decode failed'));
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        final events = await useCase.execute('album-1').toList();

        // Assert — the final progress event reports both failures, and
        // the tracks are still stamped so re-analysis remains possible.
        expect(events.last.failedTracks, 2);
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_checked',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
        verify(() => mockRepo.updateTrackQuality(
              'track-2',
              arStatus: 'not_checked',
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
      });

      test('leaves tracks alone when their files are missing (#170)', () async {
        // An unplugged drive says nothing about the rip. Stamping the
        // tracks as checked would keep "Analyse All" from ever going back
        // to them, and lose an earlier result.
        when(() => mockRepo.getTracksForAlbum('album-1')).thenAnswer(
            (_) async => [
                  _track(id: 'track-1', trackNumber: 1),
                  _track(id: 'track-2', trackNumber: 2),
                ]);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        when(() => mockFlacDecoder.decode(any()))
            .thenThrow(const FlacDecodeException('no such file'));

        final events = await AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
          isolateRunner: _syncIsolateRunner,
          canReadFile: (_) async => false,
        ).execute('album-1').toList();

        expect(events.last.failedTracks, 2);
        verifyNever(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            ));
      });

      test('execute_withHealthyPipeline_reportsZeroFailedTracks', () async {
        // Arrange — no tracks at all still yields no failures; the field
        // must default to zero on ordinary progress events.
        final tracks = [_track(id: 'track-1', trackNumber: 1)];

        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => false);
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        final events = await useCase.execute('album-1').toList();

        // Assert
        expect(events.first.failedTracks, 0);
      });
    });

    group('runs its isolate computations with the real Isolate.run', () {
      test(
          'execute_withRealIsolateRunner_completesCrcAndDefectDetection',
          () async {
        // Regression: the CRC and defect-detection closures are handed to
        // Isolate.run. When such a closure captures the enclosing async*
        // generator frame it drags an unsendable _AsyncCompleter into the
        // isolate spawn message and the whole analysis dies. The sync
        // isolate runner used by the other tests can never catch that, so
        // this test runs the pipeline with the real Isolate.run.
        final realIsolateUseCase = AnalyseRipQualityUseCase(
          repository: mockRepo,
          flacDecoder: mockFlacDecoder,
          accurateRipClient: mockArClient,
        );

        final tracks = [_track(id: 'track-1', trackNumber: 1)];
        when(() => mockRepo.getTracksForAlbum('album-1'))
            .thenAnswer((_) async => tracks);
        when(() => mockFlacDecoder.isAvailable())
            .thenAnswer((_) async => true);
        // One second of silent 16-bit stereo PCM.
        when(() => mockFlacDecoder.decode(any()))
            .thenAnswer((_) async => Uint8List(176400));
        when(() => mockRepo.updateTrackQuality(
              any(),
              arStatus: any(named: 'arStatus'),
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).thenAnswer((_) async {});

        // Act
        final events =
            await realIsolateUseCase.execute('album-1').toList();

        // Assert — the pipeline reached defect detection and recorded a
        // result rather than dying on an unsendable isolate message.
        expect(events.last.failedTracks, 0);
        verify(() => mockRepo.updateTrackQuality(
              'track-1',
              arStatus: 'not_found',
              clickCount: any(named: 'clickCount'),
              popCount: any(named: 'popCount'),
              clippingCount: any(named: 'clippingCount'),
              dropoutCount: any(named: 'dropoutCount'),
              defectConfidence: any(named: 'defectConfidence'),
              qualityCheckedAt: any(named: 'qualityCheckedAt'),
            )).called(1);
      });
    });
  });
}
