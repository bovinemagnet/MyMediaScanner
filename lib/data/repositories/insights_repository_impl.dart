// SQL aggregates behind the Insights screen and dashboard.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/drift.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/insights_data.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_insights_repository.dart';

/// Computes [InsightsData] with a handful of aggregate queries in one
/// read transaction, so a refresh costs milliseconds however large the
/// collection is, instead of reading and decoding every row.
///
/// Each query reproduces how the rows were read before:
/// - `media_type` is folded through [MediaType.fromString] in Dart, so
///   mixed-case and unknown values land where the mapper puts them.
/// - An `ownership_status` the app does not know reads as owned, as in the
///   mapper; "owned" is therefore "not any other known status".
/// - Genres count only the strings in a JSON array, as the mapper keeps;
///   anything else counts as no genres rather than failing the query.
/// - Months are local-time `yyyy-MM`, as `DateTime.fromMillisecondsSinceEpoch`
///   gives them.
/// - Loans to a deleted or missing item or borrower count under
///   `'Unknown'`, and equal titles or names share one entry.
///
/// Top-N lists order by count, then by key ascending.
class InsightsRepositoryImpl implements IInsightsRepository {
  InsightsRepositoryImpl(this._db);

  final AppDatabase _db;

  static const _topYears = 10;
  static const _topGenres = 10;
  static const _topBorrowers = 5;
  static const _topBorrowedItems = 5;
  static const _topValueItems = 5;

  static final _notOwned = [
    for (final s in OwnershipStatus.values)
      if (s != OwnershipStatus.owned) s.dbValue,
  ];

  /// SQL for "this row reads as owned", with one `?` per [_notOwned].
  static final _ownedSql = _notOwned.isEmpty
      ? '1'
      : 'ownership_status NOT IN (${List.filled(_notOwned.length, '?').join(', ')})';

  static String _localMonth(String msExpr) =>
      "strftime('%Y-%m', ($msExpr) / 1000, 'unixepoch', 'localtime')";

  /// Genres as a JSON array, or an empty one when the text is not one.
  /// `CASE` is evaluated lazily, so `json_type` never sees invalid JSON.
  static const _genreArray =
      'CASE WHEN json_valid(mi.genres) THEN '
      "CASE WHEN json_type(mi.genres) = 'array' THEN mi.genres ELSE '[]' END "
      "ELSE '[]' END";

  @override
  Stream<void> watchChanges() => _db
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          _db.mediaItemsTable,
          _db.loansTable,
          _db.borrowersTable,
          _db.ripAlbumsTable,
        ]),
      )
      .map((_) {});

  Future<List<QueryRow>> _rows(String sql, [List<Object?> args = const []]) =>
      _db
          .customSelect(sql, variables: [for (final a in args) Variable(a)])
          .get();

  @override
  Future<InsightsData> load({required DateTime now, int overdueDays = 30}) {
    // A loan is overdue once `now - lentAt` is more than [overdueDays]
    // whole days, i.e. at least overdueDays + 1 days to the millisecond.
    final overdueCutoff =
        now.millisecondsSinceEpoch -
        (overdueDays + 1) * Duration.millisecondsPerDay;

    return _db.transaction(() async {
      final overview = (await _rows(
        'SELECT COUNT(*) AS total, COUNT(user_rating) AS rated, '
        'AVG(user_rating) AS average '
        'FROM media_items WHERE deleted = 0',
      )).single;

      final byMediaType = <MediaType, int>{};
      for (final row in await _rows(
        'SELECT media_type, COUNT(*) AS n FROM media_items '
        'WHERE deleted = 0 GROUP BY media_type',
      )) {
        final type = MediaType.fromString(row.read<String>('media_type'));
        byMediaType[type] = (byMediaType[type] ?? 0) + row.read<int>('n');
      }

      final byYear = {
        for (final row in await _rows(
          'SELECT year, COUNT(*) AS n FROM media_items '
          'WHERE deleted = 0 AND year IS NOT NULL '
          'GROUP BY year ORDER BY n DESC, year ASC LIMIT $_topYears',
        ))
          row.read<int>('year'): row.read<int>('n'),
      };

      final byGenre = {
        for (final row in await _rows(
          'SELECT g.value AS genre, COUNT(*) AS n '
          'FROM media_items mi, json_each($_genreArray) g '
          "WHERE mi.deleted = 0 AND g.type = 'text' "
          'GROUP BY g.value ORDER BY n DESC, genre ASC LIMIT $_topGenres',
        ))
          row.read<String>('genre'): row.read<int>('n'),
      };

      final monthlyGrowth = {
        for (final row in await _rows(
          'SELECT ${_localMonth('date_added')} AS month, COUNT(*) AS n '
          'FROM media_items WHERE deleted = 0 GROUP BY month',
        ))
          row.read<String>('month'): row.read<int>('n'),
      };

      final loans = (await _rows(
        'SELECT COUNT(*) AS total, '
        'COALESCE(SUM(returned_at IS NULL), 0) AS active, '
        'COALESCE(SUM(returned_at IS NULL AND lent_at <= ?), 0) AS overdue '
        'FROM loans WHERE deleted = 0',
        [overdueCutoff],
      )).single;

      final topBorrowers = {
        for (final row in await _rows(
          "SELECT COALESCE(b.name, 'Unknown') AS borrower_name, "
          'COUNT(*) AS n FROM loans l '
          'LEFT JOIN borrowers b ON b.id = l.borrower_id AND b.deleted = 0 '
          'WHERE l.deleted = 0 AND l.returned_at IS NULL '
          'GROUP BY borrower_name ORDER BY n DESC, borrower_name ASC '
          'LIMIT $_topBorrowers',
        ))
          row.read<String>('borrower_name'): row.read<int>('n'),
      };

      final mostBorrowedItems = {
        for (final row in await _rows(
          "SELECT COALESCE(mi.title, 'Unknown') AS item_title, "
          'COUNT(*) AS n FROM loans l '
          'LEFT JOIN media_items mi '
          'ON mi.id = l.media_item_id AND mi.deleted = 0 '
          'WHERE l.deleted = 0 '
          'GROUP BY item_title ORDER BY n DESC, item_title ASC '
          'LIMIT $_topBorrowedItems',
        ))
          row.read<String>('item_title'): row.read<int>('n'),
      };

      final rips = (await _rows(
        'SELECT COUNT(*) AS total, COUNT(media_item_id) AS matched, '
        'COALESCE(SUM(total_size_bytes), 0) AS size '
        'FROM rip_albums WHERE deleted = 0',
      )).single;

      // Music items, and those with a live rip linked, across every
      // stored spelling of "music".
      var totalMusicItems = 0;
      var musicItemsWithRips = 0;
      for (final row in await _rows(
        'SELECT mi.media_type, COUNT(*) AS n, '
        'SUM(EXISTS (SELECT 1 FROM rip_albums r '
        'WHERE r.media_item_id = mi.id AND r.deleted = 0)) AS ripped '
        'FROM media_items mi WHERE mi.deleted = 0 '
        "AND LOWER(mi.media_type) = 'music' GROUP BY mi.media_type",
      )) {
        if (MediaType.fromString(row.read<String>('media_type')) !=
            MediaType.music) {
          continue;
        }
        totalMusicItems += row.read<int>('n');
        musicItemsWithRips += row.read<int>('ripped');
      }

      const pricedOwned = 'deleted = 0 AND price_paid IS NOT NULL';
      final valueByMediaType = <MediaType, double>{};
      var pricedCount = 0;
      var totalValue = 0.0;
      for (final row in await _rows(
        'SELECT media_type, COUNT(*) AS n, SUM(price_paid) AS total '
        'FROM media_items WHERE $pricedOwned AND $_ownedSql '
        'GROUP BY media_type',
        _notOwned,
      )) {
        final type = MediaType.fromString(row.read<String>('media_type'));
        final sum = row.read<double>('total');
        valueByMediaType[type] = (valueByMediaType[type] ?? 0) + sum;
        pricedCount += row.read<int>('n');
        totalValue += sum;
      }

      final topValueItems = [
        for (final row in await _rows(
          'SELECT id, title, media_type, price_paid FROM media_items '
          'WHERE $pricedOwned AND $_ownedSql '
          'ORDER BY price_paid DESC, title ASC, id ASC LIMIT $_topValueItems',
          _notOwned,
        ))
          (
            id: row.read<String>('id'),
            title: row.read<String>('title'),
            mediaType: MediaType.fromString(row.read<String>('media_type')),
            pricePaid: row.read<double>('price_paid'),
          ),
      ];

      final valueByAcquisitionMonth = {
        for (final row in await _rows(
          'SELECT ${_localMonth('COALESCE(acquired_at, date_added)')} '
          'AS month, SUM(price_paid) AS total FROM media_items '
          'WHERE $pricedOwned AND $_ownedSql GROUP BY month',
          _notOwned,
        ))
          row.read<String>('month'): row.read<double>('total'),
      };

      final totalRips = rips.read<int>('total');
      final matchedRips = rips.read<int>('matched');
      return InsightsData(
        totalItems: overview.read<int>('total'),
        byMediaType: byMediaType,
        byYear: byYear,
        byGenre: byGenre,
        averageRating: overview.read<double?>('average'),
        ratedCount: overview.read<int>('rated'),
        monthlyGrowth: monthlyGrowth,
        activeLoansCount: loans.read<int>('active'),
        overdueCount: loans.read<int>('overdue'),
        totalLoansAllTime: loans.read<int>('total'),
        topBorrowers: topBorrowers,
        mostBorrowedItems: mostBorrowedItems,
        totalRipAlbums: totalRips,
        matchedRipAlbums: matchedRips,
        unmatchedRipAlbums: totalRips - matchedRips,
        totalRipSizeBytes: rips.read<int>('size'),
        musicItemsWithRips: musicItemsWithRips,
        totalMusicItems: totalMusicItems,
        totalValue: pricedCount == 0 ? null : totalValue,
        topValueItems: topValueItems,
        valueByMediaType: valueByMediaType,
        valueByAcquisitionMonth: valueByAcquisitionMonth,
      );
    });
  }
}
