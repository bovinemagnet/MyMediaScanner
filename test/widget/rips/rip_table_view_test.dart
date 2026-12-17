/// Widget tests for the rips table view.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_health_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_table_view.dart';

class MockRipLibraryRepository extends Mock implements IRipLibraryRepository {}

RipAlbum _album(String id) => RipAlbum(
      id: id,
      libraryPath: '/library/$id',
      artist: 'Artist $id',
      albumTitle: 'Album $id',
      trackCount: 2,
      totalSizeBytes: 1024,
      lastScannedAt: 0,
      updatedAt: 0,
    );

RipTrack _track(String albumId, int n, {String? status}) => RipTrack(
      id: '$albumId-$n',
      ripAlbumId: albumId,
      trackNumber: n,
      filePath: '/library/$albumId/$n.flac',
      fileSizeBytes: 512,
      updatedAt: 0,
      accurateRipStatus: status,
    );

void main() {
  testWidgets(
      'AccurateRip column comes from the library-wide track stream, '
      'with no per-album track query', (tester) async {
    final repo = MockRipLibraryRepository();
    // A per-album lookup would never resolve, leaving the column blank.
    when(() => repo.getTracksForAlbum(any()))
        .thenAnswer((_) => Completer<List<RipTrack>>().future);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        ripLibraryRepositoryProvider.overrideWithValue(repo),
        ripAllTracksByAlbumProvider.overrideWith((ref) => Stream.value({
              'a': [_track('a', 1, status: 'verified'), _track('a', 2)],
              'b': [
                _track('b', 1, status: 'verified'),
                _track('b', 2, status: 'verified'),
              ],
            })),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 600,
            child: RipTableView(
              albums: [_album('a'), _album('b')],
              onAlbumTap: (_) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('2/2'), findsOneWidget);
    verifyNever(() => repo.getTracksForAlbum(any()));
  });
}
