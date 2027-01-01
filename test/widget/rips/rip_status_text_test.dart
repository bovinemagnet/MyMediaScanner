/// The coloured status text on the Rips screen can be read in every theme.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_coverage.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/rip_coverage_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_health_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_card.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_coverage_view.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_health_widgets.dart';

import '../../helpers/contrast.dart';

RipAlbum _album(String id) => RipAlbum(
      id: id,
      libraryPath: '/$id',
      albumTitle: 'Title',
      trackCount: 1,
      totalSizeBytes: 1,
      lastScannedAt: 0,
      updatedAt: 0,
    );

RipTrack _track(String albumId, {String? accurateRip, int clicks = 0}) =>
    RipTrack(
      id: '$albumId-1',
      ripAlbumId: albumId,
      trackNumber: 1,
      filePath: '/$albumId/1.flac',
      fileSizeBytes: 1,
      updatedAt: 0,
      accurateRipStatus: accurateRip,
      clickCount: clicks,
      qualityCheckedAt: accurateRip == null ? null : 1,
    );

final _tracks = {
  'verified': [_track('verified', accurateRip: 'verified')],
  'attention': [_track('attention', accurateRip: 'notFound', clicks: 3)],
  'mismatch': [_track('mismatch', accurateRip: 'mismatch')],
  'none': [_track('none')],
};

final _coverage = [
  for (final status in CoverageStatus.values)
    RipCoverageEntry(
      item: MediaItem(
        id: status.name,
        barcode: '1',
        barcodeType: 'ean13',
        mediaType: MediaType.music,
        title: 'Title',
        dateAdded: 0,
        dateScanned: 0,
        updatedAt: 0,
      ),
      album: null,
      status: status,
    ),
];

final _themes = <String, ThemeData>{
  'Classic light': AppTheme.light(),
  'Classic dark': AppTheme.dark(),
  'Popcorn light': AppTheme.popcornLight(),
  'Popcorn dark': AppTheme.popcornDark(),
  'Kinetic light': AppTheme.kineticLight(),
  'Kinetic dark': AppTheme.kineticDark(),
  'Vault light': AppTheme.vaultLight(),
  'Vault dark': AppTheme.vaultDark(),
  'Index light': AppTheme.indexLight(),
  'Index dark': AppTheme.indexDark(),
};

/// Every text in [texts] that falls short of 4.5, with its contrast.
Map<String, String> _tooFaint(WidgetTester tester, Map<String, Finder> texts) {
  final result = <String, String>{};
  for (final MapEntry(key: name, value: text) in texts.entries) {
    final measured = paintedContrast(tester, text);
    if (measured < 4.5) result[name] = measured.toStringAsFixed(2);
  }
  return result;
}

Finder _onCard(String id, String text) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.text(text),
    );

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    testWidgets('$name: rip cards and the counts above them', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          ripTracksProvider.overrideWith((ref, id) async => _tracks[id]!),
          allRipAlbumsProvider.overrideWith(
              (ref) => Stream.value([for (final id in _tracks.keys) _album(id)])),
          ripAllTracksByAlbumProvider
              .overrideWith((ref) => Stream.value(_tracks)),
        ],
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                const RipHealthStatCards(),
                for (final id in _tracks.keys)
                  SizedBox(
                    key: ValueKey(id),
                    width: 400,
                    height: 208,
                    child: RipAlbumCard(album: _album(id)),
                  ),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        _tooFaint(tester, {
          'VERIFIED': _onCard('verified', 'VERIFIED'),
          'ATTENTION': _onCard('attention', 'ATTENTION'),
          'MISMATCH': _onCard('mismatch', 'MISMATCH'),
          'NOT ANALYSED': _onCard('none', 'NOT ANALYSED'),
          'verified tracks': _onCard('verified', '1 / 1'),
          'unverified tracks': _onCard('attention', '0 / 1'),
          'mismatched tracks': _onCard('mismatch', '0 / 1'),
          'no defects': _onCard('verified', '0 defects'),
          'defects': _onCard('attention', '3 defects'),
          'Analyse': _onCard('none', 'Analyse'),
          'albums needing attention': find
              .descendant(
                of: find.byType(RipHealthStatCards),
                matching: find.text('1'),
              )
              .last,
        }),
        isEmpty,
      );
    });

    testWidgets('$name: coverage rows', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [ripCoverageEntriesProvider.overrideWithValue(_coverage)],
        child: MaterialApp(
          theme: theme,
          home: const Scaffold(body: RipCoverageView()),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        _tooFaint(tester, {
          for (final label in [
            'NOT RIPPED',
            'PARTIALLY RIPPED',
            'FULLY RIPPED',
            'QUALITY ISSUES',
          ])
            label: find.text(label),
        }),
        isEmpty,
      );
    });
  }
}
