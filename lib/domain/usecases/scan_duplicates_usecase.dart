// Scans the whole library for duplicate items, grouping matches.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:isolate';
import 'dart:typed_data';

import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/usecases/detect_duplicate_usecase.dart';

/// A set of items that match each other under [kind]. Always two or more.
class DuplicateGroup {
  const DuplicateGroup({required this.kind, required this.items});

  final DuplicateKind kind;
  final List<MediaItem> items;
}

class ScanDuplicatesUseCase {
  const ScanDuplicatesUseCase({
    required IMediaItemRepository repository,
    double fuzzyThreshold = 0.85,
  })  : _repo = repository,
        _fuzzyThreshold = fuzzyThreshold;

  final IMediaItemRepository _repo;
  final double _fuzzyThreshold;

  /// Returns groups of duplicates — items sharing a barcode, or fuzzy
  /// title matches within the same year. Singletons are omitted.
  Future<List<DuplicateGroup>> execute() async {
    final all = await _repo.watchAll().first;
    final owned = all
        .where((i) =>
            !i.deleted &&
            i.ownershipStatus == OwnershipStatus.owned)
        .toList();

    final groups = <DuplicateGroup>[];
    final assigned = <String>{};

    // Exact-barcode buckets first.
    final byBarcode = <String, List<MediaItem>>{};
    for (final item in owned) {
      byBarcode.putIfAbsent(item.barcode, () => []).add(item);
    }
    for (final entry in byBarcode.entries) {
      if (entry.value.length < 2) continue;
      groups.add(DuplicateGroup(
        kind: DuplicateKind.exactBarcode,
        items: entry.value,
      ));
      for (final item in entry.value) {
        assigned.add(item.id);
      }
    }

    // Fuzzy title within same year, excluding items already exact-matched.
    // Comparing titles is the expensive part, so it runs on another
    // isolate with just the titles and years; the result is index groups.
    final remaining =
        owned.where((i) => !assigned.contains(i.id)).toList();
    final fuzzy = await _fuzzyTitleGroupsOffIsolate(
      [for (final item in remaining) item.title],
      [for (final item in remaining) item.year],
      _fuzzyThreshold,
    );
    for (final indices in fuzzy) {
      groups.add(DuplicateGroup(
        kind: DuplicateKind.fuzzyTitle,
        items: [for (final i in indices) remaining[i]],
      ));
    }

    return groups;
  }

  /// Static, so the [Isolate.run] closure captures only its arguments.
  static Future<List<List<int>>> _fuzzyTitleGroupsOffIsolate(
    List<String> titles,
    List<int?> years,
    double threshold,
  ) =>
      Isolate.run(() => fuzzyTitleGroups(titles, years, threshold));
}

/// Groups items whose titles are at least [threshold] similar
/// (1 − Levenshtein distance ÷ longer length, case-insensitive) and whose
/// years are equal, including both null.
///
/// Greedy, like the original all-pairs scan: in index order, each item not
/// yet grouped collects every later ungrouped item similar to it. Returns
/// the groups as index lists, ordered by their first index. Only items of
/// the same year are compared, pairs whose lengths alone rule out a match
/// are skipped, and the distance stops early once a match is impossible,
/// none of which changes the result.
List<List<int>> fuzzyTitleGroups(
  List<String> titles,
  List<int?> years,
  double threshold,
) {
  final lowered = [for (final t in titles) t.toLowerCase()];
  final byYear = <int?, List<int>>{};
  for (var i = 0; i < titles.length; i++) {
    byYear.putIfAbsent(years[i], () => []).add(i);
  }

  final groups = <List<int>>[];
  final assigned = List<bool>.filled(titles.length, false);
  final distance = _BoundedLevenshtein();
  for (final bucket in byYear.values) {
    for (var x = 0; x < bucket.length; x++) {
      final i = bucket[x];
      if (assigned[i]) continue;
      final group = [i];
      for (var y = x + 1; y < bucket.length; y++) {
        final j = bucket[y];
        if (assigned[j]) continue;
        if (distance.similarEnough(lowered[i], lowered[j], threshold)) {
          group.add(j);
        }
      }
      if (group.length >= 2) {
        for (final k in group) {
          assigned[k] = true;
        }
        groups.add(group);
      }
    }
  }
  groups.sort((a, b) => a.first.compareTo(b.first));
  return groups;
}

/// Levenshtein distance over UTF-16 code units with reusable rows.
class _BoundedLevenshtein {
  Int32List _prev = Int32List(64);
  Int32List _cur = Int32List(64);

  /// Whether `1 − distance(a, b) ÷ max(length)` is at least [threshold].
  bool similarEnough(String a, String b, double threshold) {
    final maxLen = a.length > b.length ? a.length : b.length;
    if (maxLen == 0 || a == b) return 1.0 >= threshold;
    final diff = (a.length - b.length).abs();
    // The distance is at least the difference in length.
    if (1.0 - diff / maxLen < threshold) return false;

    if (_prev.length <= b.length) {
      _prev = Int32List(b.length + 1);
      _cur = Int32List(b.length + 1);
    }
    var prev = _prev;
    var cur = _cur;
    for (var j = 0; j <= b.length; j++) {
      prev[j] = j;
    }
    for (var i = 0; i < a.length; i++) {
      cur[0] = i + 1;
      var rowMin = cur[0];
      final ai = a.codeUnitAt(i);
      for (var j = 0; j < b.length; j++) {
        final cost = ai == b.codeUnitAt(j) ? 0 : 1;
        var best = cur[j] + 1;
        final up = prev[j + 1] + 1;
        if (up < best) best = up;
        final diag = prev[j] + cost;
        if (diag < best) best = diag;
        cur[j + 1] = best;
        if (best < rowMin) rowMin = best;
      }
      // The final distance is at least this row's minimum.
      if (1.0 - rowMin / maxLen < threshold) return false;
      final swap = prev;
      prev = cur;
      cur = swap;
    }
    return 1.0 - prev[b.length] / maxLen >= threshold;
  }
}
