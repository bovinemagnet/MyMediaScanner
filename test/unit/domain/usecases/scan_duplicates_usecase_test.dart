import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/ownership_status.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/usecases/detect_duplicate_usecase.dart';
import 'package:mymediascanner/domain/usecases/scan_duplicates_usecase.dart';

class _MockRepo extends Mock implements IMediaItemRepository {}

MediaItem _i({
  required String id,
  required String barcode,
  required String title,
  int? year,
  bool deleted = false,
  OwnershipStatus ownership = OwnershipStatus.owned,
}) {
  return MediaItem(
    id: id,
    barcode: barcode,
    barcodeType: 'EAN-13',
    mediaType: MediaType.music,
    title: title,
    year: year,
    ownershipStatus: ownership,
    deleted: deleted,
    dateAdded: 1700000000,
    dateScanned: 1700000000,
    updatedAt: 1700000000,
  );
}

void main() {
  late _MockRepo repo;
  late ScanDuplicatesUseCase useCase;

  setUp(() {
    repo = _MockRepo();
    useCase = ScanDuplicatesUseCase(repository: repo);
  });

  test('groups exact barcode duplicates', () async {
    when(() => repo.watchAll(
          mediaType: any(named: 'mediaType'),
          searchQuery: any(named: 'searchQuery'),
          tagIds: any(named: 'tagIds'),
          sortBy: any(named: 'sortBy'),
          ascending: any(named: 'ascending'),
        )).thenAnswer((_) => Stream.value([
          _i(id: 'a', barcode: '111', title: 'Album'),
          _i(id: 'b', barcode: '111', title: 'Album Reissue'),
          _i(id: 'c', barcode: '222', title: 'Other'),
        ]));

    final groups = await useCase.execute();
    expect(groups, hasLength(1));
    expect(groups.first.kind, DuplicateKind.exactBarcode);
    expect(groups.first.items.map((i) => i.id), equals(['a', 'b']));
  });

  test('groups fuzzy title matches within same year', () async {
    when(() => repo.watchAll(
          mediaType: any(named: 'mediaType'),
          searchQuery: any(named: 'searchQuery'),
          tagIds: any(named: 'tagIds'),
          sortBy: any(named: 'sortBy'),
          ascending: any(named: 'ascending'),
        )).thenAnswer((_) => Stream.value([
          _i(id: 'a', barcode: '1', title: 'The Wall', year: 1979),
          _i(id: 'b', barcode: '2', title: 'The wall', year: 1979),
          _i(id: 'c', barcode: '3', title: 'Animals', year: 1977),
        ]));

    final groups = await useCase.execute();
    expect(groups, hasLength(1));
    expect(groups.first.kind, DuplicateKind.fuzzyTitle);
    expect(groups.first.items.map((i) => i.id), equals(['a', 'b']));
  });

  test('excludes deleted and wishlist items', () async {
    when(() => repo.watchAll(
          mediaType: any(named: 'mediaType'),
          searchQuery: any(named: 'searchQuery'),
          tagIds: any(named: 'tagIds'),
          sortBy: any(named: 'sortBy'),
          ascending: any(named: 'ascending'),
        )).thenAnswer((_) => Stream.value([
          _i(id: 'owned', barcode: '111', title: 'X'),
          _i(id: 'deleted', barcode: '111', title: 'X', deleted: true),
          _i(
            id: 'wish',
            barcode: '111',
            title: 'X',
            ownership: OwnershipStatus.wishlist,
          ),
        ]));

    final groups = await useCase.execute();
    expect(groups, isEmpty);
  });

  test('returns empty list when no duplicates exist', () async {
    when(() => repo.watchAll(
          mediaType: any(named: 'mediaType'),
          searchQuery: any(named: 'searchQuery'),
          tagIds: any(named: 'tagIds'),
          sortBy: any(named: 'sortBy'),
          ascending: any(named: 'ascending'),
        )).thenAnswer((_) => Stream.value([
          _i(id: 'a', barcode: '1', title: 'Alpha', year: 2000),
          _i(id: 'b', barcode: '2', title: 'Beta', year: 2001),
        ]));

    final groups = await useCase.execute();
    expect(groups, isEmpty);
  });

  group('matches the original all-pairs algorithm', () {
    const words = [
      'Blue', 'Night', 'River', 'Silver', 'Heart', 'Storm', 'Echo', 'Fire',
      'Glass', 'Paper', 'Iron', 'Dream', 'Wild', 'City', 'Café', 'Ünder',
    ];

    for (final seed in [1, 2, 3, 4, 5]) {
      test('on a seeded library ($seed)', () async {
        final random = Random(seed);
        String title() => List.generate(1 + random.nextInt(3),
            (_) => words[random.nextInt(words.length)]).join(' ');
        final items = <MediaItem>[];
        for (var n = 0; n < 400; n++) {
          final roll = random.nextInt(10);
          final source = items.isEmpty ? null : items[random.nextInt(items.length)];
          items.add(_i(
            id: 'i$n',
            // A few shared barcodes.
            barcode: roll == 0 && source != null ? source.barcode : 'b$n',
            // Near copies of an earlier title, exact copies, and fresh ones.
            title: switch (roll) {
              1 || 2 when source != null => '${source.title}!',
              3 when source != null => source.title.toUpperCase(),
              4 when source != null => source.title.substring(1),
              _ => title(),
            },
            // Mostly a handful of years, sometimes none.
            year: random.nextInt(8) == 0 ? null : 1990 + random.nextInt(4),
            deleted: random.nextInt(40) == 0,
            ownership: random.nextInt(30) == 0
                ? OwnershipStatus.wishlist
                : OwnershipStatus.owned,
          ));
        }
        when(() => repo.watchAll()).thenAnswer((_) => Stream.value(items));

        final actual = await useCase.execute();
        final expected = _referenceGroups(items, 0.85);

        String describe(List<DuplicateGroup> groups) => groups
            .map((g) => '${g.kind.name}:${g.items.map((i) => i.id).join(',')}')
            .join('\n');
        expect(describe(actual), describe(expected));
        expect(expected.length, greaterThan(10), reason: 'seed too sparse');
      });
    }
  });
}

/// The duplicate finder as first written: every pair compared, on the
/// calling isolate. Kept here as the specification for the faster one.
List<DuplicateGroup> _referenceGroups(List<MediaItem> all, double threshold) {
  final owned = all
      .where((i) => !i.deleted && i.ownershipStatus == OwnershipStatus.owned)
      .toList();
  final groups = <DuplicateGroup>[];
  final assigned = <String>{};
  final byBarcode = <String, List<MediaItem>>{};
  for (final item in owned) {
    byBarcode.putIfAbsent(item.barcode, () => []).add(item);
  }
  for (final entry in byBarcode.entries) {
    if (entry.value.length < 2) continue;
    groups.add(
        DuplicateGroup(kind: DuplicateKind.exactBarcode, items: entry.value));
    for (final item in entry.value) {
      assigned.add(item.id);
    }
  }
  final remaining = owned.where((i) => !assigned.contains(i.id)).toList();
  for (var i = 0; i < remaining.length; i++) {
    if (assigned.contains(remaining[i].id)) continue;
    final bucket = <MediaItem>[remaining[i]];
    for (var j = i + 1; j < remaining.length; j++) {
      if (assigned.contains(remaining[j].id)) continue;
      if (remaining[i].year != remaining[j].year) continue;
      if (_refSimilarity(remaining[i].title, remaining[j].title) >= threshold) {
        bucket.add(remaining[j]);
      }
    }
    if (bucket.length >= 2) {
      for (final item in bucket) {
        assigned.add(item.id);
      }
      groups.add(DuplicateGroup(kind: DuplicateKind.fuzzyTitle, items: bucket));
    }
  }
  return groups;
}

double _refSimilarity(String a, String b) {
  final s1 = a.toLowerCase();
  final s2 = b.toLowerCase();
  final d = _refLevenshtein(s1, s2);
  final maxLen = s1.length > s2.length ? s1.length : s2.length;
  if (maxLen == 0) return 1.0;
  return 1.0 - d / maxLen;
}

int _refLevenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  final cur = List<int>.filled(b.length + 1, 0);
  for (var i = 0; i < a.length; i++) {
    cur[0] = i + 1;
    for (var j = 0; j < b.length; j++) {
      final cost = a[i] == b[j] ? 0 : 1;
      cur[j + 1] = [cur[j] + 1, prev[j + 1] + 1, prev[j] + cost]
          .reduce((a, b) => a < b ? a : b);
    }
    for (var k = 0; k < cur.length; k++) {
      prev[k] = cur[k];
    }
  }
  return prev[b.length];
}
