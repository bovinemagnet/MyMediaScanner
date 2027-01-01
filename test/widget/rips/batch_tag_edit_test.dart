/// Editing the tags of several rip albums at once, from the dialog to the
/// files and back.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/core/utils/metaflac_writer.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/batch_tag_editor_dialog.dart';

import '../../helpers/contrast.dart';

class _MockRepository extends Mock implements IRipLibraryRepository {}

/// Files that take a while to write, as real ones do.
class _FakeFiles implements MetaflacWriter {
  _FakeFiles(this.tags);

  final Map<String, Map<String, String>> tags;
  bool broken = false;
  int writes = 0;
  Duration writeTime = const Duration(milliseconds: 300);

  @override
  Future<void> setTags(String filePath, Map<String, String> changes) async {
    await Future<void>.delayed(writeTime);
    if (broken) throw const MetaflacWriteException('disk full');
    writes++;
    tags[filePath] = {...tags[filePath]!, ...changes};
  }

  @override
  Future<void> removeTag(String filePath, String tagKey) async {
    await Future<void>.delayed(writeTime);
    if (broken) throw const MetaflacWriteException('disk full');
    tags[filePath] = {...tags[filePath]!}..remove(tagKey);
  }
}

const _albums = [
  RipAlbum(
    id: 'a',
    libraryPath: '/a',
    trackCount: 1,
    totalSizeBytes: 0,
    lastScannedAt: 0,
    updatedAt: 0,
  ),
  RipAlbum(
    id: 'b',
    libraryPath: '/b',
    trackCount: 1,
    totalSizeBytes: 0,
    lastScannedAt: 0,
    updatedAt: 0,
  ),
];

void main() {
  late _FakeFiles files;
  late Map<String, RipAlbum> library;
  late Map<String, List<String>> paths;

  setUpAll(() {
    registerFallbackValue(_albums.first);
    registerFallbackValue(() async {});
  });

  setUp(() {
    library = {for (final album in _albums) album.id: album};
    paths = {
      'a': ['/a/1.flac'],
      'b': ['/b/1.flac'],
    };
    files = _FakeFiles({
      '/a/1.flac': {'GENRE': 'Pop'},
      '/b/1.flac': {},
      '/a/1.mp3': {'ALBUMARTIST': 'Old'},
      '/b/1.mp3': {},
    });
  });

  Future<void> pumpApp(WidgetTester tester) async {
    final repo = _MockRepository();
    when(repo.getAllNonDeleted)
        .thenAnswer((_) async => library.values.toList());
    when(() => repo.runInTransaction(any())).thenAnswer((i) =>
        (i.positionalArguments.first as Future<void> Function())());
    when(() => repo.updateAlbum(any())).thenAnswer((i) async {
      final album = i.positionalArguments.first as RipAlbum;
      library[album.id] = album;
    });
    when(() => repo.getTracksForAlbum(any())).thenAnswer((i) async {
      final id = i.positionalArguments.first as String;
      return [
        for (final path in paths[id]!)
          RipTrack(
            id: path,
            ripAlbumId: id,
            trackNumber: 1,
            filePath: path,
            fileSizeBytes: 0,
            updatedAt: 0,
          ),
      ];
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ripLibraryRepositoryProvider.overrideWithValue(repo),
        metaflacWriterProvider.overrideWithValue(files),
        trackRawTagsProvider
            .overrideWith((ref, path) async => files.tags[path]!),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const BatchTagEditorDialog(
                  selectedAlbumIds: {'a', 'b'},
                  albums: _albums,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> enterGenre(WidgetTester tester, String genre) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Genre'), genre);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    // Long enough for the dialog to be gone and the files written.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  const updated = 'Tags updated on 2 tracks across 2 albums.';

  testWidgets('applies to every album, and can be undone', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Jazz'});
    expect(files.tags['/b/1.flac'], {'GENRE': 'Jazz'});
    expect(find.text(updated), findsOneWidget);

    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Pop'});
    expect(files.tags['/b/1.flac'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changes the album artist in the library too, and back',
      (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Album Artist'), 'Nina');
    await tap(tester, 'Apply');

    expect(files.tags['/b/1.flac'], {'ALBUMARTIST': 'Nina'});
    expect(library.values.map((a) => a.artist), ['Nina', 'Nina']);

    await tap(tester, 'Undo');

    expect(files.tags['/b/1.flac'], isEmpty);
    expect(library.values.map((a) => a.artist), [null, null]);
  });

  testWidgets('applies from the preview, and can be undone', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Preview Changes');
    expect(find.text('Preview — 2 Albums (2 tracks)'), findsOneWidget);
    await tap(tester, 'Confirm & Apply');

    expect(files.tags['/b/1.flac'], {'GENRE': 'Jazz'});
    expect(find.text(updated), findsOneWidget);

    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Pop'});
    expect(files.tags['/b/1.flac'], isEmpty);
  });

  testWidgets('undoes only the last of two edits', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await enterGenre(tester, 'Blues');
    await tap(tester, 'Apply');
    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Jazz'});
    expect(files.tags['/b/1.flac'], {'GENRE': 'Jazz'});
  });

  testWidgets('undoes the edit it was shown for, not one only previewed',
      (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await enterGenre(tester, 'Blues');
    await tap(tester, 'Preview Changes');
    await tap(tester, 'Back');
    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Pop'});
    expect(files.tags['/b/1.flac'], isEmpty);
  });

  testWidgets('offers to undo only the last edit', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await enterGenre(tester, 'Blues');
    await tap(tester, 'Apply');
    await tap(tester, 'Undo');

    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('offers it even if the message before was waiting its turn',
      (tester) async {
    await pumpApp(tester);
    ScaffoldMessenger.of(tester.element(find.text('Open'))).showSnackBar(
        const SnackBar(
            content: Text('Other'), duration: Duration(seconds: 6)));
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await enterGenre(tester, 'Blues');
    await tap(tester, 'Apply');
    expect(find.text('Other'), findsOneWidget);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Jazz'});
    expect(find.text('Undo'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('can be undone for 30 seconds', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await tester.pump(const Duration(seconds: 27));
    expect(find.text(updated), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.text(updated), findsNothing);
  });

  testWidgets('waits for the edit before to be written', (tester) async {
    await pumpApp(tester);
    files.writeTime = const Duration(seconds: 2);
    await enterGenre(tester, 'Jazz');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    await enterGenre(tester, 'Blues');
    await tester.tap(find.text('Apply'));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(files.tags['/a/1.flac'], {'GENRE': 'Blues'});
    expect(files.tags['/b/1.flac'], {'GENRE': 'Blues'});
    files.writeTime = Duration.zero;
    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Jazz'});
    expect(files.tags['/b/1.flac'], {'GENRE': 'Jazz'});
  });

  testWidgets('can be cancelled while it waits', (tester) async {
    await pumpApp(tester);
    files.writeTime = const Duration(seconds: 2);
    await enterGenre(tester, 'Jazz');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    await enterGenre(tester, 'Blues');
    await tester.tap(find.text('Apply'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(tester.takeException(), isNull);
    expect(files.tags['/b/1.flac'], {'GENRE': 'Jazz'});
    expect(find.text(updated), findsOneWidget);
  });

  testWidgets('goes back to the tags in the file, not those read earlier',
      (tester) async {
    await pumpApp(tester);
    final container =
        ProviderScope.containerOf(tester.element(find.text('Open')));
    await container.read(trackRawTagsProvider('/a/1.flac').future);
    files.tags['/a/1.flac'] = {'GENRE': 'Soul'};

    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    await tap(tester, 'Undo');

    expect(files.tags['/a/1.flac'], {'GENRE': 'Soul'});
  });

  testWidgets('shows the new tags wherever the old ones were on screen',
      (tester) async {
    await pumpApp(tester);
    final container =
        ProviderScope.containerOf(tester.element(find.text('Open')));
    final shown = container.listen(
        trackRawTagsProvider('/a/1.flac'), (_, _) {});
    addTearDown(shown.close);

    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    expect(shown.read().value, {'GENRE': 'Jazz'});

    await tap(tester, 'Undo');
    expect(shown.read().value, {'GENRE': 'Pop'});
  });

  testWidgets('says when the files could not be written', (tester) async {
    files.broken = true;
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');

    final message = find.textContaining('Failed to update 2 track(s)');
    expect(message, findsOneWidget);
    expect(paintedContrast(tester, message), greaterThanOrEqualTo(4.5));
  });

  testWidgets('says when the changes could not be undone', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tap(tester, 'Apply');
    files.broken = true;
    await tap(tester, 'Undo');

    expect(find.textContaining('Undo failed for 2 track(s)'), findsOneWidget);
  });

  const waiting = 'Waiting for the changes before these to be written…';

  testWidgets('says that it waits for the edit before', (tester) async {
    await pumpApp(tester);
    files.writeTime = const Duration(seconds: 2);
    await enterGenre(tester, 'Jazz');
    await tester.tap(find.text('Apply'));
    await tester.pump();
    expect(find.text(waiting), findsNothing);
    await tester.pumpAndSettle();
    await enterGenre(tester, 'Blues');
    expect(find.text(waiting), findsNothing);
    await tester.tap(find.text('Apply'));
    await tester.pump();
    expect(find.text(waiting), findsOneWidget);
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text(waiting), findsNothing);
  });

  group('MP3 files', () {
    const artist = 'Album Artist';
    const note = 'tags are only written to FLAC files.';

    testWidgets('are not counted as updated', (tester) async {
      paths = {
        'a': ['/a/1.flac', '/a/1.mp3'],
        'b': ['/b/1.mp3'],
      };
      await pumpApp(tester);
      await enterGenre(tester, 'Jazz');
      await tap(tester, 'Apply');

      expect(
        find.text('Tags updated on 1 track across 1 album. '
            '2 MP3 files were left as they were: $note'),
        findsOneWidget,
      );
    });

    testWidgets('are not counted in the preview', (tester) async {
      paths['b'] = ['/b/1.mp3'];
      await pumpApp(tester);
      await enterGenre(tester, 'Jazz');
      await tap(tester, 'Preview Changes');

      expect(find.text('Preview — 1 Album (1 track)'), findsOneWidget);
      expect(find.text('The following tags will be written to 1 track:'),
          findsOneWidget);
      expect(find.text('1 MP3 file will be left as it is: $note'),
          findsOneWidget);
    });

    for (final button in ['Apply', 'Preview Changes']) {
      testWidgets('alone leave nothing to do for $button', (tester) async {
        paths = {
          'a': ['/a/1.mp3'],
          'b': ['/b/1.mp3'],
        };
        await pumpApp(tester);
        await enterGenre(tester, 'Jazz');
        await tap(tester, button);

        expect(find.text('Nothing to change: $note'), findsOneWidget);
        expect(find.text('Undo'), findsNothing);
        // Still open, with what was typed.
        expect(find.text('Jazz'), findsOneWidget);
      });
    }

    testWidgets('alone get a new album artist in the library only',
        (tester) async {
      paths = {
        'a': ['/a/1.mp3'],
        'b': ['/b/1.mp3'],
      };
      await pumpApp(tester);
      await enterGenre(tester, 'Jazz');
      await tester.enterText(find.widgetWithText(TextField, artist), 'Nina');
      await tap(tester, 'Preview Changes');
      expect(
          find.text('The album artist will be changed in the library only:'),
          findsOneWidget);
      expect(find.text('Old'), findsOneWidget);
      expect(find.text('GENRE'), findsNothing);
      await tap(tester, 'Confirm & Apply');

      expect(
        find.text('Album artist changed in the library only. '
            '2 MP3 files were left as they were: $note'),
        findsOneWidget,
      );
      expect(library.values.map((a) => a.artist), ['Nina', 'Nina']);
      expect(files.writes, 0);

      await tap(tester, 'Undo');
      expect(library.values.map((a) => a.artist), [null, null]);
    });
  });

  testWidgets('applies once when tapped twice', (tester) async {
    await pumpApp(tester);
    await enterGenre(tester, 'Jazz');
    await tester.tap(find.text('Apply'));
    await tap(tester, 'Apply');

    expect(files.writes, 2);
    expect(find.text('Open'), findsOneWidget);
  });
}
