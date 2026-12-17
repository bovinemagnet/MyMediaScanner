import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_defect_detector/audio_defect_detector.dart' as add;
import 'package:dart_accuraterip/dart_accuraterip.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/repositories/rip_library_repository_impl.dart';
import 'package:mymediascanner/domain/usecases/analyse_rip_quality_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_rip_library_usecase.dart';

/// Times the rip-library write paths, a rescan with nothing changed and
/// a quality analysis, while the library-wide streams the rips screens
/// watch are listened to, and counts each stream's emissions. Drift merges
/// re-runs that queue up behind a slow one, so the emission count can
/// understate the work; the watched time is the measure to compare.
///
/// Both go through the production use cases: the rescan over a real
/// directory tree of placeholder FLAC files, the analysis with a fake
/// decoder and detector so only the database work is measured.
///
/// Run with `flutter test benchmark/`; compare runs on the same machine.
///
/// Author: Paul Snow
/// Since: 0.0.0
const _ripAlbums = 2000;
const _tracksPerAlbum = 12;
const _analysedAlbums = 10;

class _FakeDecoder implements FlacDecoder {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Uint8List> decode(String filePath) async => Uint8List(4);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedArClient implements AccurateRipClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late Directory library;
  late AppDatabase db;
  late RipLibraryRepositoryImpl repo;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('rip_write_bench');
    library = await Directory('${dir.path}/library').create();
    for (var a = 0; a < _ripAlbums; a++) {
      final album = await Directory('${library.path}/Artist $a/Album $a')
          .create(recursive: true);
      for (var t = 1; t <= _tracksPerAlbum; t++) {
        final n = t.toString().padLeft(2, '0');
        await File('${album.path}/$n track.flac').writeAsBytes(const [0]);
      }
    }
    // A file database on a background isolate, as the app uses.
    db = AppDatabase.forTesting(
        NativeDatabase.createInBackground(File('${dir.path}/bench.db')));
    repo = RipLibraryRepositoryImpl(ripLibraryDao: db.ripLibraryDao);
    await ScanRipLibraryUseCase(repository: repo).execute(library.path).drain();
  });

  tearDownAll(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  /// Listens to the streams behind the rips screens and counts emissions.
  Future<({String Function() emissions, Future<void> Function() cancel})>
      listen() async {
    final counts = List.filled(4, 0);
    final subs = <StreamSubscription<Object?>>[
      db.ripLibraryDao.watchAllTracksByAlbum().listen((_) => counts[0]++),
      db.ripLibraryDao.watchAll().listen((_) => counts[1]++),
      db.ripLibraryDao.watchRippedMediaItemIds().listen((_) => counts[2]++),
      db.ripLibraryDao.watchTracksByMediaItem().listen((_) => counts[3]++),
    ];
    await Future<void>.delayed(const Duration(seconds: 2));
    counts.fillRange(0, 4, 0);
    return (
      emissions: () => counts.join('/'),
      cancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
  }

  /// Waits for queued stream re-runs to finish, so their cost is counted.
  Future<void> drain() async {
    await db.customSelect('SELECT 1').get();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  Future<void> rescan() =>
      ScanRipLibraryUseCase(repository: repo).execute(library.path).drain();

  Future<void> analyse() async {
    final useCase = AnalyseRipQualityUseCase(
      repository: repo,
      flacDecoder: _FakeDecoder(),
      accurateRipClient: _UnusedArClient(),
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
    final albums = await repo.getAllNonDeleted();
    for (final album in albums.take(_analysedAlbums)) {
      await useCase.execute(album.id).drain();
    }
  }

  Future<void> report(String name, Future<void> Function() body) async {
    var sw = Stopwatch()..start();
    await body();
    await drain();
    final quiet = sw.elapsedMilliseconds;

    final l = await listen();
    sw = Stopwatch()..start();
    await body();
    await drain();
    final watched = sw.elapsedMilliseconds;
    final emissions = l.emissions();
    await l.cancel();

    // ignore: avoid_print
    print('${quiet.toString().padLeft(7)} ms unwatched  '
        '${watched.toString().padLeft(7)} ms watched  '
        '${emissions.padLeft(15)} emissions  $name');
  }

  test('rip write paths', () async {
    // ignore: avoid_print
    print('\n$_ripAlbums rip albums, ${_ripAlbums * _tracksPerAlbum} '
        'tracks; emissions per stream: tracks by album / albums / '
        'ripped ids / tracks by item\n');
    await report('rescan, nothing changed ($_ripAlbums albums)', rescan);
    await report(
        'quality analysis ($_analysedAlbums albums, '
        '${_analysedAlbums * _tracksPerAlbum} tracks)',
        analyse);
  }, timeout: const Timeout(Duration(minutes: 60)));
}
