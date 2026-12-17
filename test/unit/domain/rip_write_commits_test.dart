// Checks that rescans and quality analysis commit in batches.
//
// Every commit to rip_albums or rip_tracks re-runs the library-wide
// streams behind the rips screens, each of which reads every track. On a
// 2,000-album library one commit per album (rescan) or per track
// (analysis) made those writes take minutes while the screens were open.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_defect_detector/audio_defect_detector.dart' as add;
import 'package:dart_accuraterip/dart_accuraterip.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/usecases/analyse_rip_quality_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_rip_library_usecase.dart';

class _FakeDecoder extends Fake implements FlacDecoder {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Uint8List> decode(String filePath) async => Uint8List(4);
}

class _MockArClient extends Mock implements AccurateRipClient {}

const _albums = 30;
const _tracksPerAlbum = 12;

void main() {
  late AppDatabase db;
  late RipLibraryRepositoryImpl repo;
  late Directory library;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    repo = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    library = await Directory.systemTemp.createTemp('rip_commits_');
    addTearDown(() => library.delete(recursive: true));
    for (var a = 0; a < _albums; a++) {
      final dir = await Directory('${library.path}/Artist $a/Album $a')
          .create(recursive: true);
      for (var t = 1; t <= _tracksPerAlbum; t++) {
        final n = t.toString().padLeft(2, '0');
        await File('${dir.path}/$n track.flac').writeAsBytes([0, 1, 2, 3]);
      }
    }
  });

  /// Counts re-runs of the album and track streams while [body] runs.
  Future<({int albums, int tracks})> countReruns(
      Future<void> Function() body) async {
    var albums = 0;
    var tracks = 0;
    final subs = [
      db.ripLibraryDao.watchAll().listen((_) => albums++),
      db.ripLibraryDao.watchAllTracksByAlbum().listen((_) => tracks++),
    ];
    await pumpEventQueue();
    albums = 0;
    tracks = 0;
    await body();
    await pumpEventQueue();
    for (final s in subs) {
      await s.cancel();
    }
    return (albums: albums, tracks: tracks);
  }

  Future<void> scan() =>
      ScanRipLibraryUseCase(repository: repo).execute(library.path).drain();

  test('a first scan commits once, not once per album', () async {
    final reruns = await countReruns(scan);

    expect((await repo.getAllNonDeleted()), hasLength(_albums));
    expect(reruns.albums, 1);
    expect(reruns.tracks, 1);
  });

  test('a rescan commits once, not once per album', () async {
    await scan();

    final reruns = await countReruns(scan);

    expect(reruns.albums, 1);
    expect(reruns.tracks, 1);
  });

  test('removed albums are soft-deleted in one commit', () async {
    await scan();
    for (var a = 0; a < 5; a++) {
      await Directory('${library.path}/Artist $a').delete(recursive: true);
    }

    final reruns = await countReruns(scan);

    expect(await repo.getAllNonDeleted(), hasLength(_albums - 5));
    // One for the rescanned albums, one for the soft-deletes.
    expect(reruns.albums, lessThanOrEqualTo(2));
  });

  test('analysing an album commits its track results once', () async {
    await scan();
    final albumId = (await repo.getAllNonDeleted()).first.id;
    final useCase = AnalyseRipQualityUseCase(
      repository: repo,
      flacDecoder: _FakeDecoder(),
      accurateRipClient: _MockArClient(),
      isolateRunner: <R>(FutureOr<R> Function() run) async => await run(),
      flacMetadataReader: (_) async => null,
      defectDetector: (pcm, {required format, required config}) =>
          const add.AnalysisResult(
        defects: [],
        aggregateConfidence: 0,
        metadata: add.AudioMetadata(
          sampleRate: 44100,
          bitDepth: 16,
          channels: 2,
          duration: Duration(milliseconds: 1),
        ),
      ),
    );

    final reruns =
        await countReruns(() => useCase.execute(albumId).drain());

    final tracks = await repo.getTracksForAlbum(albumId);
    expect(tracks, hasLength(_tracksPerAlbum));
    expect(tracks.every((t) => t.qualityCheckedAt != null), isTrue);
    expect(reruns.tracks, 1);
  });
}
