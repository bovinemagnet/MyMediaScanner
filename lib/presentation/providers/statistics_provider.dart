// Collection statistics provider.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';

/// Plain Dart class holding collection statistics.
class CollectionStatistics {
  const CollectionStatistics({
    required this.totalItems,
    required this.byMediaType,
    required this.byYear,
    required this.byGenre,
    required this.averageRating,
    required this.ratedCount,
  });

  final int totalItems;
  final Map<MediaType, int> byMediaType;
  final Map<int, int> byYear;
  final Map<String, int> byGenre;
  final double? averageRating;
  final int ratedCount;
}

/// Collection statistics for the dashboard, taken from [insightsProvider]
/// so both share one set of aggregate queries.
final statisticsProvider = FutureProvider<CollectionStatistics>((ref) async {
  final insights = await ref.watch(insightsProvider.future);
  return CollectionStatistics(
    totalItems: insights.totalItems,
    byMediaType: insights.byMediaType,
    byYear: insights.byYear,
    byGenre: insights.byGenre,
    averageRating: insights.averageRating,
    ratedCount: insights.ratedCount,
  );
});

/// Default overdue threshold in days.
const overdueThresholdDays = 30;

/// Insights, from aggregate queries over the collection, loans and rip
/// library. They run again 500 ms after the last commit to any of those
/// tables, so a burst of writes (a batch save, a sync, a rescan) costs one
/// refresh.
class DebouncedInsightsNotifier extends AsyncNotifier<InsightsData> {
  static const _debounceDelay = Duration(milliseconds: 500);

  @override
  Future<InsightsData> build() async {
    final repo = ref.watch(insightsRepositoryProvider);
    Future<InsightsData> load() =>
        repo.load(now: DateTime.now(), overdueDays: overdueThresholdDays);

    // Each refresh takes a number; only the newest may write state, so a
    // slow load cannot overwrite a later one.
    var generation = 0;
    Timer? debounce;
    final changes = repo.watchChanges().listen((_) {
      debounce?.cancel();
      debounce = Timer(_debounceDelay, () async {
        final mine = ++generation;
        try {
          final data = await load();
          if (ref.mounted && mine == generation) state = AsyncData(data);
        } catch (error, stack) {
          if (ref.mounted && mine == generation) {
            state = AsyncError(error, stack);
          }
        }
      });
    });
    ref.onDispose(() {
      debounce?.cancel();
      changes.cancel();
    });

    return load();
  }
}

final insightsProvider =
    AsyncNotifierProvider<DebouncedInsightsNotifier, InsightsData>(
      () => DebouncedInsightsNotifier(),
    );
