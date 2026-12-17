// Writes domain entities straight into an AppDatabase, so tests can state
// a collection as entities and read it back through the SQL aggregates.
//
// Author: Paul Snow
// Since: 0.0.0

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/borrower.dart';
import 'package:mymediascanner/domain/entities/loan.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';

/// Inserts [items], [loans], [borrowers] and [ripAlbums] in one batch,
/// keeping each entity's `deleted` flag. [rawMediaTypes] and
/// [rawGenres] override the stored `media_type` / `genres` text by item
/// id, for rows the app would not write itself (mixed case, unknown
/// types, malformed JSON).
Future<void> seedInsights(
  AppDatabase db, {
  List<MediaItem> items = const [],
  List<Loan> loans = const [],
  List<Borrower> borrowers = const [],
  List<RipAlbum> ripAlbums = const [],
  Map<String, String> rawMediaTypes = const {},
  Map<String, String> rawGenres = const {},
  Map<String, String> rawOwnership = const {},
}) {
  return db.batch((b) {
    b.insertAll(db.mediaItemsTable, [
      for (final i in items)
        MediaItemsTableCompanion.insert(
          id: i.id,
          barcode: i.barcode,
          barcodeType: i.barcodeType,
          mediaType: rawMediaTypes[i.id] ?? i.mediaType.name,
          title: i.title,
          year: Value(i.year),
          genres: Value(rawGenres[i.id] ?? jsonEncode(i.genres)),
          userRating: Value(i.userRating),
          dateAdded: i.dateAdded,
          dateScanned: i.dateScanned,
          updatedAt: i.updatedAt,
          deleted: Value(i.deleted ? 1 : 0),
          ownershipStatus: Value(rawOwnership[i.id] ?? i.ownershipStatus.name),
          pricePaid: Value(i.pricePaid),
          acquiredAt: Value(i.acquiredAt),
        ),
    ]);
    b.insertAll(db.loansTable, [
      for (final l in loans)
        LoansTableCompanion.insert(
          id: l.id,
          mediaItemId: l.mediaItemId,
          borrowerId: l.borrowerId,
          lentAt: l.lentAt,
          returnedAt: Value(l.returnedAt),
          updatedAt: l.updatedAt,
          deleted: Value(l.deleted ? 1 : 0),
        ),
    ]);
    b.insertAll(db.borrowersTable, [
      for (final p in borrowers)
        BorrowersTableCompanion.insert(
          id: p.id,
          name: p.name,
          updatedAt: p.updatedAt,
          deleted: Value(p.deleted ? 1 : 0),
        ),
    ]);
    b.insertAll(db.ripAlbumsTable, [
      for (final r in ripAlbums)
        RipAlbumsTableCompanion.insert(
          id: r.id,
          libraryPath: r.libraryPath,
          trackCount: r.trackCount,
          totalSizeBytes: r.totalSizeBytes,
          mediaItemId: Value(r.mediaItemId),
          lastScannedAt: r.lastScannedAt,
          updatedAt: r.updatedAt,
          deleted: Value(r.deleted ? 1 : 0),
        ),
    ]);
  });
}
