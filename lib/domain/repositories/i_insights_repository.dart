// Collection-wide aggregates behind the Insights screen and dashboard.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:mymediascanner/domain/entities/insights_data.dart';

/// Computes [InsightsData] with aggregate queries instead of reading every
/// item, loan and rip album.
abstract interface class IInsightsRepository {
  /// Aggregates the whole collection as of [now]. A loan counts as overdue
  /// once it has been out for more than [overdueDays] whole days.
  Future<InsightsData> load({required DateTime now, int overdueDays = 30});

  /// Emits after every commit to a table [load] reads.
  Stream<void> watchChanges();
}
