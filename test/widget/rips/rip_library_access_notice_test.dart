// Tests for the notice shown while the rip library folder can't be read,
// and for the rips toolbar holding back work that needs the folder (#170).
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/core/utils/flac_decoder.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/presentation/providers/batch_analysis_provider.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_access_notice.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_library_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../_fakes/fake_file_picker.dart';

const _title = 'Can’t find the rip library folder';
const _failed = 'Still can’t open the rip library folder';

/// Reports whatever the test says, after a delay when checking again.
class _FakeAccess extends RipLibraryAccessNotifier {
  _FakeAccess(this.readable);

  bool readable;
  RipLibraryAccess problem = RipLibraryAccess.missing;

  @override
  Future<RipLibraryAccess> build() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return readable ? RipLibraryAccess.available : problem;
  }
}

class _FakePath extends RipLibraryPathNotifier {
  String path = '/Volumes/Music/FLAC';

  @override
  Future<String?> build() async => path;

  @override
  Future<void> setPickedPath(String path) async {
    this.path = path;
    ref.invalidateSelf();
  }
}

class _FakeScan extends RipScanNotifier {
  final scanned = <String>[];

  @override
  Future<void> startScan(String rootPath) async => scanned.add(rootPath);
}

class _FakeBatch extends BatchAnalysisNotifier {
  var started = 0;

  @override
  Future<void> startAnalysis() async => started++;
}

class _FakeAnalysis extends QualityAnalysisNotifier {
  final analysed = <String>[];

  @override
  Future<void> analyse(
    String ripAlbumId, {
    FlacDecoder? decoderOverride,
  }) async =>
      analysed.add(ripAlbumId);
}

void main() {
  late _FakeAccess access;
  late _FakePath path;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    access = _FakeAccess(false);
    path = _FakePath();
  });

  Future<void> pumpNotice(
    WidgetTester tester, {
    double textScale = 1,
    bool showPath = true,
  }) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ripLibraryAccessProvider.overrideWith(() => access),
        ripLibraryPathProvider.overrideWith(() => path),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            child: Column(
              children: [
                RipLibraryAccessNotice(showPath: showPath),
                const Text('below'),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  group('RipLibraryAccessNotice', () {
    testWidgets('takes no space while the folder can be read', (tester) async {
      access.readable = true;
      await pumpNotice(tester);

      expect(find.text(_title), findsNothing);
      expect(tester.getTopLeft(find.text('below')).dy, 0);
    });

    testWidgets('names the folder that is out of reach', (tester) async {
      await pumpNotice(tester);

      expect(find.text(_title), findsOneWidget);
      expect(find.text('/Volumes/Music/FLAC'), findsOneWidget);
    });

    testWidgets('Try again says so when the folder is still out of reach, '
        'and the notice stays put meanwhile', (tester) async {
      await pumpNotice(tester);
      final belowAt = tester.getTopLeft(find.text('below'));

      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(_title), findsOneWidget);
      expect(tester.getTopLeft(find.text('below')), belowAt);
      final button = find.widgetWithText(TextButton, 'Try again');
      expect(tester.widget<TextButton>(button).onPressed, isNull);

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.widgetWithText(SnackBar, _failed), findsOneWidget);
      expect(tester.widget<TextButton>(button).onPressed, isNotNull);
    });

    testWidgets('fades out as its space closes, rather than leaving a gap',
        (tester) async {
      await pumpNotice(tester);
      final openAt = tester.getTopLeft(find.text('below')).dy;

      access.readable = true;
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      final belowAt = tester.getTopLeft(find.text('below')).dy;
      expect(belowAt, inExclusiveRange(0, openAt));
      expect(find.text(_title), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text(_title), findsNothing);
      expect(tester.getTopLeft(find.text('below')).dy, 0);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('leaves the path out where it is already on screen',
        (tester) async {
      await pumpNotice(tester, showPath: false);

      expect(find.text(_title), findsOneWidget);
      expect(find.text('/Volumes/Music/FLAC'), findsNothing);
    });

    testWidgets('does not blame the drive when access was refused',
        (tester) async {
      access.problem = RipLibraryAccess.denied;
      await pumpNotice(tester);

      expect(find.text('No permission to open the rip library folder'),
          findsOneWidget);
      expect(find.textContaining('drive'), findsNothing);
    });

    testWidgets('Choose folder stores the folder',
        (tester) async {
      installFakeFilePicker(tester).directoryPath = '/Volumes/Other/FLAC';
      await pumpNotice(tester);

      await tester.tap(find.text('Choose folder…'));
      await tester.pumpAndSettle();

      expect(path.path, '/Volumes/Other/FLAC');
    });

    testWidgets('cancelling Choose folder changes nothing', (tester) async {
      installFakeFilePicker(tester);
      await pumpNotice(tester);

      await tester.tap(find.text('Choose folder…'));
      await tester.pumpAndSettle();

      expect(path.path, '/Volumes/Music/FLAC');
    });

    testWidgets('its buttons grow with large text', (tester) async {
      await pumpNotice(tester, textScale: 2);

      final label = tester.getSize(find.text('Try again')).height;
      final button = tester
          .getSize(find.descendant(
            of: find.widgetWithText(TextButton, 'Try again'),
            matching: find.byType(Material),
          ))
          .height;
      expect(button, greaterThanOrEqualTo(label + 12));
    });

    testWidgets('fits a narrow space at double text size', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpNotice(tester, textScale: 2);

      expect(tester.takeException(), isNull);
      expect(find.text('Choose folder…').hitTestable(), findsOneWidget);
    });
  });

  group('rips toolbar', () {
    late _FakeScan scan;
    late _FakeBatch batch;
    late _FakeAnalysis analysis;

    Future<void> pumpView(WidgetTester tester) async {
      tester.view
        // Wide, as letters in the test font are.
        ..physicalSize = const Size(2000, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase(DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ));
      addTearDown(db.close);
      await db.customStatement('''
        INSERT INTO rip_albums (id, library_path, artist, album_title,
          track_count, total_size_bytes, last_scanned_at, updated_at, deleted)
        VALUES ('a', '/x', 'A', 'B', 1, 1, 1, 1, 0)''');
      await db.customStatement('''
        INSERT INTO rip_tracks (id, rip_album_id, track_number, disc_number,
          title, file_path, file_size_bytes, updated_at)
        VALUES ('t', 'a', 1, 1, 'T', '/x/1.flac', 1, 1)''');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          ripLibraryAccessProvider.overrideWith(() => access),
          ripLibraryPathProvider.overrideWith(() => path),
          ripScanNotifierProvider.overrideWith(() => scan = _FakeScan()),
          batchAnalysisProvider.overrideWith(() => batch = _FakeBatch()),
          qualityAnalysisNotifierProvider
              .overrideWith(() => analysis = _FakeAnalysis()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                RipLibraryAccessNotice(),
                Expanded(child: RipLibraryView()),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tapAndCheck(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 150));
    }

    testWidgets('does not scan or analyse a folder that is out of reach',
        (tester) async {
      await pumpView(tester);

      await tapAndCheck(tester, 'Scan Library');
      expect(find.widgetWithText(SnackBar, _failed), findsOneWidget);
      expect(scan.scanned, isEmpty);

      await tapAndCheck(tester, 'Analyse All');
      expect(batch.started, 0);
    });

    testWidgets('nor analyse one album of it', (tester) async {
      await pumpView(tester);

      await tapAndCheck(tester, 'Analyse');
      expect(find.widgetWithText(SnackBar, _failed), findsOneWidget);

      await tester.tap(find.text('B'));
      await tester.pumpAndSettle();
      await tapAndCheck(tester, 'Analyse Quality');
      expect(analysis.analysed, isEmpty);

      access.readable = true;
      await tapAndCheck(tester, 'Analyse Quality');
      expect(analysis.analysed, ['a']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('scans and analyses once the folder is back', (tester) async {
      await pumpView(tester);
      access.readable = true;

      await tapAndCheck(tester, 'Scan Library');
      expect(scan.scanned, ['/Volumes/Music/FLAC']);

      await tapAndCheck(tester, 'Analyse All');
      expect(batch.started, 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
