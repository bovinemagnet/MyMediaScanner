/// Help text, labels and "not analysed" marks can be read in every theme.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_album_card.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/api_key_form.dart';

import '../../../helpers/contrast.dart';

class _NoApiKeys extends ApiKeysNotifier {
  @override
  Future<Map<String, String?>> build() async => {};
}

const _album = RipAlbum(
  id: 'a',
  libraryPath: '/a',
  artist: 'Artist',
  albumTitle: 'Title',
  trackCount: 1,
  totalSizeBytes: 1,
  lastScannedAt: 0,
  updatedAt: 0,
);

const _track = RipTrack(
  id: 'a1',
  ripAlbumId: 'a',
  trackNumber: 1,
  filePath: '/a/1.flac',
  fileSizeBytes: 1,
  updatedAt: 0,
);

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

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    test('$name: secondary text on every surface', () {
      final colors = theme.colorScheme;
      for (final surface in [
        colors.surface,
        colors.surfaceContainerLowest,
        colors.surfaceContainerLow,
        colors.surfaceContainer,
        colors.surfaceContainerHigh,
        // Text fields are filled with this one.
        colors.surfaceContainerHighest,
      ]) {
        expect(
          contrast(colors.onSurfaceVariant, surface),
          greaterThanOrEqualTo(4.5),
          reason: '$surface',
        );
      }
    });

    testWidgets(name, (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          apiKeysProvider.overrideWith(_NoApiKeys.new),
          ripTracksProvider.overrideWith((ref, id) async => [_track]),
        ],
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ListView(
              children: [
                const SizedBox(
                  height: 208,
                  child: RipAlbumCard(album: _album),
                ),
                ColoredBox(
                  color: theme.colorScheme.surfaceContainerHigh,
                  child: const ApiKeyForm(),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      for (final text in [
        'NOT ANALYSED',
        'ACCURATERIP',
        '— / 1',
        'Music scans use MusicBrainz',
      ]) {
        expect(
          paintedContrast(tester, find.textContaining(text)),
          greaterThanOrEqualTo(4.5),
          reason: text,
        );
      }
    });
  }
}
