/// The tags of a track are read again after the app has written to its file.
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
import 'package:mymediascanner/domain/entities/gnudb_disc.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/gnudb_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';

class _MockWriter extends Mock implements MetaflacWriter {}

const _album = RipAlbum(
  id: 'a',
  libraryPath: 'a',
  mediaItemId: 'm',
  trackCount: 1,
  totalSizeBytes: 0,
  lastScannedAt: 0,
  updatedAt: 0,
);

const _track = RipTrack(
  id: 't',
  ripAlbumId: 'a',
  trackNumber: 1,
  filePath: '/a/1.flac',
  fileSizeBytes: 0,
  updatedAt: 0,
);

const _candidate = GnudbCandidate(
  discId: 'abcdef01',
  category: 'rock',
  disc: GnudbDisc(
    discId: 'abcdef01',
    artist: 'New artist',
    albumTitle: 'New album',
    trackTitles: ['New title'],
  ),
);

void main() {
  late Map<String, String> inFile;
  late _MockWriter writer;
  late ProviderContainer container;
  final tags = trackRawTagsProvider(_track.filePath);

  setUp(() async {
    inFile = {};
    writer = _MockWriter();
    when(() => writer.setTags(any(), any())).thenAnswer((i) async =>
        inFile.addAll(i.positionalArguments[1] as Map<String, String>));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      metaflacWriterProvider.overrideWithValue(writer),
      trackRawTagsProvider.overrideWith((ref, path) async => {...inFile}),
    ]);
    addTearDown(container.dispose);
    container.listen(tags, (_, _) {});
    await container.read(tags.future);
  });

  test('after an artist edit', () async {
    await container
        .read(ripMetadataEditNotifierProvider.notifier)
        .saveAlbumMetadata(
            album: _album, tracks: [_track], artist: 'New artist');

    expect(await container.read(tags.future), {'ALBUMARTIST': 'New artist'});
  });

  test('after an artist edit that failed for another file', () async {
    when(() => writer.setTags('/a/2.flac', any()))
        .thenThrow(Exception('disk full'));
    final error = await container
        .read(ripMetadataEditNotifierProvider.notifier)
        .saveAlbumMetadata(
      album: _album,
      tracks: [_track, _track.copyWith(id: 'u', filePath: '/a/2.flac')],
      artist: 'New artist',
    );

    expect(error, contains('disk full'));
    expect(await container.read(tags.future), {'ALBUMARTIST': 'New artist'});
  });

  test('after a title edit', () async {
    await container
        .read(ripMetadataEditNotifierProvider.notifier)
        .saveTrackTitle(track: _track, title: 'New title');

    expect(await container.read(tags.future), {'TITLE': 'New title'});
  });

  test('after a GnuDB lookup', () async {
    await container
        .read(gnudbLookupNotifierProvider.notifier)
        .selectCandidate(_album, [_track], _candidate);

    expect(container.read(gnudbLookupNotifierProvider).status,
        GnudbLookupStatus.complete);
    expect(await container.read(tags.future), {
      'ALBUMARTIST': 'New artist',
      'ALBUM': 'New album',
      'TITLE': 'New title',
    });
  });

  test('after a GnuDB lookup that failed part way', () async {
    when(() => writer.setTags(any(), {'TITLE': 'New title'}))
        .thenThrow(Exception('disk full'));
    await container
        .read(gnudbLookupNotifierProvider.notifier)
        .selectCandidate(_album, [_track], _candidate);

    expect(container.read(gnudbLookupNotifierProvider).status,
        GnudbLookupStatus.error);
    expect(await container.read(tags.future),
        {'ALBUMARTIST': 'New artist', 'ALBUM': 'New album'});
  });
}
