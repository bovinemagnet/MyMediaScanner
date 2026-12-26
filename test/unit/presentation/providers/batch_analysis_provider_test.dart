import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/presentation/providers/batch_analysis_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';

/// Fails the album it is told to, as when its files can't be read.
class _FakeQualityAnalysisNotifier extends QualityAnalysisNotifier {
  final analysed = <String>[];

  @override
  Future<void> analyse(
    String ripAlbumId, {
    FlacDecoder? decoderOverride,
  }) async {
    analysed.add(ripAlbumId);
    state = QualityAnalysisState(
      status: QualityAnalysisStatus.complete,
      error: ripAlbumId == 'broken' ? 'could not be decoded' : null,
    );
  }
}

void main() {
  ProviderContainer makeContainer() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  group('BatchAnalysisNotifier', () {
    test('build_initialState_isIdle', () {
      final container = makeContainer();

      final state = container.read(batchAnalysisProvider);

      expect(state.status, BatchStatus.idle);
      expect(state.albumStatuses, isEmpty);
      expect(state.usingNativeDecoder, isFalse);
    });

    test('queueAlbums_setsAlbumStatusesAsQueued', () {
      final container = makeContainer();

      container
          .read(batchAnalysisProvider.notifier)
          .queueAlbums(['album-1', 'album-2', 'album-3']);

      final state = container.read(batchAnalysisProvider);
      expect(state.albumStatuses['album-1'], AlbumAnalysisStatus.queued);
      expect(state.albumStatuses['album-2'], AlbumAnalysisStatus.queued);
      expect(state.albumStatuses['album-3'], AlbumAnalysisStatus.queued);
    });

    test('cancel_resetsStateToIdle', () {
      final container = makeContainer();
      final notifier = container.read(batchAnalysisProvider.notifier);

      notifier.queueAlbums(['album-1', 'album-2']);
      notifier.cancel();

      final state = container.read(batchAnalysisProvider);
      expect(state.status, BatchStatus.idle);
      expect(state.albumStatuses, isEmpty);
    });

    test('a second tap leaves a batch that is starting alone', () async {
      final analysis = _FakeQualityAnalysisNotifier();
      final container = ProviderContainer(overrides: [
        bulkFlacDecoderProvider.overrideWith((ref) async => null),
        qualityAnalysisNotifierProvider
            .overrideWith(() => analysis),
      ]);
      addTearDown(container.dispose);
      final notifier = container.read(batchAnalysisProvider.notifier);

      notifier.queueAlbums(['fine']);
      final first = notifier.startAnalysis();
      expect(
          container.read(batchAnalysisProvider).status, BatchStatus.running);
      notifier.queueAlbums(['other']);
      await Future.wait([first, notifier.startAnalysis()]);

      expect(container.read(batchAnalysisProvider).albumStatuses,
          {'fine': AlbumAnalysisStatus.done});
      expect(analysis.analysed, ['fine']);
    });

    test('a batch cancelled while starting stays cancelled', () async {
      final container = ProviderContainer(overrides: [
        bulkFlacDecoderProvider.overrideWith((ref) async => null),
        qualityAnalysisNotifierProvider
            .overrideWith(_FakeQualityAnalysisNotifier.new),
      ]);
      addTearDown(container.dispose);
      final notifier = container.read(batchAnalysisProvider.notifier);

      notifier.queueAlbums(['fine']);
      final run = notifier.startAnalysis();
      notifier.cancel();
      await run;

      expect(container.read(batchAnalysisProvider).status, BatchStatus.idle);
    });

    test('counts an album whose analysis failed as an error', () async {
      final container = ProviderContainer(overrides: [
        bulkFlacDecoderProvider.overrideWith((ref) async => null),
        qualityAnalysisNotifierProvider
            .overrideWith(_FakeQualityAnalysisNotifier.new),
      ]);
      addTearDown(container.dispose);
      final notifier = container.read(batchAnalysisProvider.notifier);

      notifier.queueAlbums(['fine', 'broken']);
      await notifier.startAnalysis();

      expect(container.read(batchAnalysisProvider).albumStatuses, {
        'fine': AlbumAnalysisStatus.done,
        'broken': AlbumAnalysisStatus.error,
      });
    });
  });
}
