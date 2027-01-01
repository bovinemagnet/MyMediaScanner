/// The album artist set in the batch tag editor also reaches the library, and
/// undoing it puts the old one back.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/batch_metadata_edit_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';

class _MockWriter extends Mock implements MetaflacWriter {}

void main() {
  late AppDatabase db;
  late _MockWriter writer;
  late ProviderContainer container;

  setUp(() async {
    writer = _MockWriter();
    when(() => writer.setTags(any(), any())).thenAnswer((_) async {});
    when(() => writer.removeTag(any(), any())).thenAnswer((_) async {});
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      metaflacWriterProvider.overrideWithValue(writer),
    ]);
    addTearDown(container.dispose);
    final repo = container.read(ripLibraryRepositoryProvider);
    for (final (id, type) in [('a', 'flac'), ('b', 'flac'), ('m', 'mp3')]) {
      await repo.insertAlbumWithTracks(
        RipAlbum(
          id: id,
          libraryPath: id,
          artist: 'Artist $id',
          trackCount: 2,
          totalSizeBytes: 0,
          lastScannedAt: 0,
          updatedAt: 0,
        ),
        [
          for (final n in [1, 2])
            RipTrack(
              id: '$id$n',
              ripAlbumId: id,
              trackNumber: n,
              filePath: '/$id/$n.$type',
              fileSizeBytes: 0,
              updatedAt: 0,
            ),
        ],
      );
    }
  });

  Future<RipAlbum> album(String id) async =>
      (await container.read(ripLibraryRepositoryProvider).getAllNonDeleted())
          .singleWhere((a) => a.id == id);

  /// Applies [tags] to both tracks of each of [albums]. None of the files has
  /// an album artist yet, so the library's comes from elsewhere.
  Future<BatchMetadataEditState> apply(
    List<String> albums, [
    Map<String, String> tags = const {'ALBUMARTIST': 'New'},
  ]) async {
    final tracks = [
      for (final id in albums) ...['${id}1', '${id}2'],
    ];
    final notifier = container.read(batchMetadataEditProvider.notifier)
      ..prepareBatchEdit(
        pendingChanges: {for (final t in tracks) t: tags},
        originalValues: {for (final t in tracks) t: {}},
        affectedTrackCount: tracks.length,
        affectedAlbumCount: albums.length,
      );
    await notifier.applyChanges();
    return container.read(batchMetadataEditProvider);
  }

  Future<void> undo() =>
      container.read(batchMetadataEditProvider.notifier)
          .undoChanges(container.read(batchMetadataEditProvider));

  void failOn(String path) {
    when(() => writer.setTags(path, any())).thenThrow(Exception('disk full'));
    when(() => writer.removeTag(path, any())).thenThrow(Exception('disk full'));
  }

  test('reaches the edited albums only, and undo puts the old ones back',
      () async {
    await apply(['a', 'm']);
    expect((await album('a')).artist, 'New');
    expect((await album('m')).artist, 'New');
    expect((await album('b')).artist, 'Artist b');

    await undo();
    expect((await album('a')).artist, 'Artist a');
    expect((await album('m')).artist, 'Artist m');
  });

  test('leaves the album alone when another tag is edited', () async {
    await apply(['a'], {'GENRE': 'Jazz'});
    await undo();

    final a = await album('a');
    expect(a.artist, 'Artist a');
    expect(a.updatedAt, 0);
  });

  test('changes only the albums with a file that could be written', () async {
    failOn('/a/1.flac');
    failOn('/b/1.flac');
    failOn('/b/2.flac');
    final state = await apply(['a', 'b']);

    expect(state.status, BatchEditStatus.error);
    expect((await album('a')).artist, 'New');
    expect((await album('b')).artist, 'Artist b');
  });

  test('stays when none of the files could be put back', () async {
    await apply(['a', 'b']);
    failOn('/a/1.flac');
    failOn('/b/1.flac');
    failOn('/b/2.flac');
    await undo();

    expect((await album('a')).artist, 'Artist a');
    expect((await album('b')).artist, 'New');
  });

  test('keeps a link made while the files were being written', () async {
    await container.read(databaseProvider).customStatement(
        'INSERT INTO media_items (id, barcode, barcode_type, media_type, '
        'title, date_added, date_scanned, updated_at) '
        "VALUES ('item', '1', 'ean13', 'music', 'T', 0, 0, 0)");
    final repo = container.read(ripLibraryRepositoryProvider);
    when(() => writer.setTags(any(), any()))
        .thenAnswer((_) => repo.linkToMediaItem('a', 'item'));
    await apply(['a']);

    final a = await album('a');
    expect(a.artist, 'New');
    expect(a.mediaItemId, 'item');
  });
}
