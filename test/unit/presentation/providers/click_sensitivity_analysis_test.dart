/// Which click detection sensitivity a quality analysis uses.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:dart_accuraterip/dart_accuraterip.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';

class _MockStorage extends Mock implements FlutterSecureStorage {}

class _MockRepository extends Mock implements IRipLibraryRepository {}

class _MockAccurateRip extends Mock implements AccurateRipClient {}

/// Two seconds of quiet noise with ticks from faint to loud.
class _FakeDecoder extends Fake implements FlacDecoder {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Uint8List> decode(String flacFilePath) async {
    final random = Random(1);
    final samples = Int16List(44100 * 2 * 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = random.nextInt(400) - 200;
    }
    for (var tick = 1; tick <= 40; tick++) {
      final at = tick * 2000 * 2;
      samples[at] = samples[at + 1] = tick * 100;
    }
    return samples.buffer.asUint8List();
  }
}

void main() {
  /// How many defects an analysis finds when nothing has read the setting
  /// before, as when Settings hasn't been opened.
  Future<int> defectsFound(Future<String?> Function() readSetting) async {
    final storage = _MockStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) => readSetting());
    final repo = _MockRepository();
    when(() => repo.runInTransaction(any())).thenAnswer(
        (i) => (i.positionalArguments.first as Future<void> Function())());
    when(() => repo.getTracksForAlbum('album')).thenAnswer((_) async => const [
          RipTrack(
            id: 'track',
            ripAlbumId: 'album',
            trackNumber: 1,
            filePath: '/none/1.flac',
            fileSizeBytes: 1,
            updatedAt: 0,
          ),
        ]);
    var found = -1;
    when(() => repo.updateTrackQuality(
          any(),
          arStatus: any(named: 'arStatus'),
          clickCount: any(named: 'clickCount'),
          popCount: any(named: 'popCount'),
          clippingCount: any(named: 'clippingCount'),
          dropoutCount: any(named: 'dropoutCount'),
          defectConfidence: any(named: 'defectConfidence'),
          qualityCheckedAt: any(named: 'qualityCheckedAt'),
        )).thenAnswer((i) async {
      found = (i.namedArguments[#clickCount] as int? ?? 0) +
          (i.namedArguments[#popCount] as int? ?? 0);
    });
    final container = ProviderContainer(overrides: [
      secureStorageProvider.overrideWithValue(storage),
      ripLibraryRepositoryProvider.overrideWithValue(repo),
      flacDecoderProvider.overrideWithValue(_FakeDecoder()),
      accurateRipClientProvider.overrideWithValue(_MockAccurateRip()),
    ]);
    addTearDown(container.dispose);
    await container
        .read(qualityAnalysisNotifierProvider.notifier)
        .analyse('album');
    expect(container.read(qualityAnalysisNotifierProvider).error, isNull);
    return found;
  }

  test('the first analysis uses the sensitivity saved in Settings', () async {
    final low = await defectsFound(() async => 'low');
    final medium = await defectsFound(() async => 'medium');
    final high = await defectsFound(() async => 'high');

    expect(medium, greaterThan(low));
    expect(high, greaterThan(medium));
  });

  test('uses medium, without delay, when the setting cannot be read',
      () async {
    final medium = await defectsFound(() async => null);
    final watch = Stopwatch()..start();
    final unreadable =
        await defectsFound(() async => throw Exception('keyring locked'));

    expect(unreadable, medium);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
