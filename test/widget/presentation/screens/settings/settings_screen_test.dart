/// Widget tests for [SettingsScreen] and its constituent section widgets:
/// the API key form, theme-mode toggle, and sync configuration section.
///
/// Each test isolates exactly the behaviour under scrutiny by overriding all
/// providers that would otherwise attempt I/O (secure storage, shared prefs,
/// database).  The FLAC Library section is rendered because tests run on
/// Linux (desktop), so the relevant rip providers are also stubbed.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/services/audio/replay_gain_service.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/replay_gain_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/screens/settings/settings_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/api_key_form.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audio_defect_detector/audio_defect_detector.dart';

import '../../../../_fakes/fake_file_picker.dart';

// ---------------------------------------------------------------------------
// Mocks
// ---------------------------------------------------------------------------

class MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

// ---------------------------------------------------------------------------
// Fake notifiers — extend the real class so overrideWith type checks pass
// ---------------------------------------------------------------------------

class _FakeApiKeysNotifier extends ApiKeysNotifier {
  @override
  Future<Map<String, String?>> build() async => <String, String?>{
        'tmdb': null,
        'discogs': null,
        'upcitemdb': null,
        'google_books': null,
        'tvdb': null,
        'fanart': null,
      };
}

class _FakeThemeChoiceNotifier extends ThemeChoiceNotifier {
  @override
  ThemeChoice build() => ThemeChoice.defaults;
}

class _FakePostgresConfigNotifier extends PostgresConfigNotifier {
  @override
  Future<PostgresConfig?> build() async => null;
}

class _FakeRipLibraryPathNotifier extends RipLibraryPathNotifier {
  @override
  Future<String?> build() async => null;
}

class _LostRipLibraryPathNotifier extends RipLibraryPathNotifier {
  String path = '/Volumes/Music/FLAC';

  @override
  Future<String?> build() async => path;

  @override
  Future<void> setPath(String path) => setPickedPath(path);

  @override
  Future<void> setPickedPath(String path) async {
    this.path = path;
    ref.invalidateSelf();
  }
}

class _LostRipLibraryAccessNotifier extends RipLibraryAccessNotifier {
  @override
  Future<RipLibraryAccess> build() async => RipLibraryAccess.missing;
}

class _FakeRipScanNotifier extends RipScanNotifier {
  final scanned = <String>[];

  @override
  Future<void> startScan(String rootPath) async => scanned.add(rootPath);
}

class _FakeFlacBinaryPathNotifier extends FlacBinaryPathNotifier {
  @override
  Future<String?> build() async => null;
}

class _FakeClickDetectionSensitivityNotifier
    extends ClickDetectionSensitivityNotifier {
  @override
  Future<Sensitivity> build() async => Sensitivity.medium;
}

class _FakeReplayGainModeNotifier extends ReplayGainModeNotifier {
  @override
  ReplayGainMode build() => ReplayGainMode.off;
}

class _FakeReplayGainPreampNotifier extends ReplayGainPreampNotifier {
  @override
  double build() => 0.0;
}

class _FakePreventClippingNotifier extends PreventClippingNotifier {
  @override
  bool build() => true;
}

// ---------------------------------------------------------------------------
// Helper — build the full SettingsScreen with all providers stubbed
// ---------------------------------------------------------------------------

Widget _buildSettings({
  MockFlutterSecureStorage? storage,
  ThemeChoiceNotifier Function()? themeNotifierFactory,
  double textScale = 1.0,
  RipScanNotifier? lostLibraryScan,
}) {
  final mockStorage = storage ?? MockFlutterSecureStorage();
  when(() => mockStorage.read(key: any(named: 'key')))
      .thenAnswer((_) async => null);

  return ProviderScope(
    overrides: [
      secureStorageProvider.overrideWithValue(mockStorage),
      apiKeysProvider.overrideWith(_FakeApiKeysNotifier.new),
      themeChoiceProvider.overrideWith(
        themeNotifierFactory ?? _FakeThemeChoiceNotifier.new,
      ),
      postgresConfigProvider.overrideWith(_FakePostgresConfigNotifier.new),
      syncRepositoryProvider.overrideWithValue(null),
      if (lostLibraryScan == null)
        ripLibraryPathProvider.overrideWith(_FakeRipLibraryPathNotifier.new)
      else ...[
        ripLibraryPathProvider.overrideWith(_LostRipLibraryPathNotifier.new),
        ripLibraryAccessProvider
            .overrideWith(_LostRipLibraryAccessNotifier.new),
      ],
      ripScanNotifierProvider
          .overrideWith(() => lostLibraryScan ?? RipScanNotifier()),
      flacBinaryPathOverrideProvider.overrideWith(
          _FakeFlacBinaryPathNotifier.new),
      clickDetectionSensitivityProvider.overrideWith(
          _FakeClickDetectionSensitivityNotifier.new),
      replayGainModeProvider.overrideWith(_FakeReplayGainModeNotifier.new),
      replayGainPreampProvider
          .overrideWith(_FakeReplayGainPreampNotifier.new),
      preventClippingProvider.overrideWith(_FakePreventClippingNotifier.new),
    ],
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: const SettingsScreen(),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  // -------------------------------------------------------------------------
  // Test 1 — API key section: MusicBrainz built-in help note
  // -------------------------------------------------------------------------

  testWidgets(
      'renders the API key section with MusicBrainz built-in help note',
      (tester) async {
    await tester.pumpWidget(_buildSettings());
    await tester.pumpAndSettle();

    // Scroll until the API Integrations section is visible.
    await tester.scrollUntilVisible(
      find.textContaining('MusicBrainz'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.textContaining('MusicBrainz'), findsWidgets);
    // The help note says "needs no key" for MusicBrainz.
    expect(find.textContaining('no key'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 2 — saving a TMDB key calls the api-keys notifier
  // -------------------------------------------------------------------------

  testWidgets('saving a TMDB key calls the api-keys notifier with the value',
      (tester) async {
    // Capture the TMDB key written to secure storage.
    final mockStorage = MockFlutterSecureStorage();
    when(() => mockStorage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() => mockStorage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        )).thenAnswer((_) async {});

    await tester.pumpWidget(_buildSettings(storage: mockStorage));
    await tester.pumpAndSettle();

    // Scroll until the TMDB field is visible.
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'TMDB Read Access Token (v4)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'TMDB Read Access Token (v4)'),
      'my-tmdb-key',
    );
    await tester.pump();

    // Tap the save icon associated with the TMDB field.
    // The _keyField helper renders the fields in order: TMDB, Discogs, UPC,
    // so the first Icons.save in the tree belongs to the TMDB field.
    final saveIconFinder = find.byIcon(Icons.save).first;
    await tester.ensureVisible(saveIconFinder);
    await tester.tap(saveIconFinder);
    await tester.pumpAndSettle();

    // Verify secure storage was asked to write the key value.
    verify(() => mockStorage.write(
          key: 'api_key_tmdb',
          value: 'my-tmdb-key',
        )).called(1);

    // Snackbar should confirm the save.
    expect(
        find.textContaining('TMDB Read Access Token (v4) saved'),
        findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 3 — theme mode toggle updates the provider
  // -------------------------------------------------------------------------

  testWidgets('theme brightness toggle updates the provider', (tester) async {
    final capturedBrightnesses = <ThemeBrightness>[];

    await tester.pumpWidget(_buildSettings(
      themeNotifierFactory: () => _CapturingThemeChoiceNotifier(
        onSetBrightness: capturedBrightnesses.add,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(SegmentedButton<ThemeBrightness>),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final segmentedButton = find.byType(SegmentedButton<ThemeBrightness>);
    final lightSegment = find.descendant(
      of: segmentedButton,
      matching: find.byIcon(Icons.light_mode),
    );
    await tester.ensureVisible(lightSegment);
    await tester.tap(lightSegment);
    await tester.pumpAndSettle();

    expect(capturedBrightnesses, contains(ThemeBrightness.light));

    final darkSegment = find.descendant(
      of: segmentedButton,
      matching: find.byIcon(Icons.dark_mode),
    );
    await tester.ensureVisible(darkSegment);
    await tester.tap(darkSegment);
    await tester.pumpAndSettle();

    expect(capturedBrightnesses, contains(ThemeBrightness.dark));
  });

  testWidgets('palette cards render and switch family', (tester) async {
    final capturedFamilies = <ThemeFamily>[];

    await tester.pumpWidget(_buildSettings(
      themeNotifierFactory: () => _CapturingThemeChoiceNotifier(
        onSetFamily: capturedFamilies.add,
      ),
    ));
    await tester.pumpAndSettle();

    // Scroll the Preferences section into view by the Palette heading.
    await tester.scrollUntilVisible(
      find.text('Palette'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // All five palette cards are present.
    expect(find.text('Classic'), findsOneWidget);
    expect(find.text('Popcorn'), findsOneWidget);
    expect(find.text('Kinetic'), findsOneWidget);
    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('Index'), findsOneWidget);

    // Tap Popcorn.
    await tester.tap(find.text('Popcorn'));
    await tester.pumpAndSettle();
    expect(capturedFamilies, contains(ThemeFamily.popcorn));

    // Tap Classic.
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    expect(capturedFamilies, contains(ThemeFamily.classic));

    // Tap Kinetic.
    await tester.scrollUntilVisible(
      find.text('Kinetic'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Kinetic'));
    await tester.pumpAndSettle();
    expect(capturedFamilies, contains(ThemeFamily.kinetic));

    // Tap Vault.
    await tester.scrollUntilVisible(
      find.text('Vault'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Vault'));
    await tester.pumpAndSettle();
    expect(capturedFamilies, contains(ThemeFamily.vault));

    // Tap Index.
    await tester.scrollUntilVisible(
      find.text('Index'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Index'));
    await tester.pumpAndSettle();
    expect(capturedFamilies, contains(ThemeFamily.cobalt));
  });

  testWidgets('Theme tile title stays on a single line (#98)', (tester) async {
    await tester.pumpWidget(_buildSettings());
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(SegmentedButton<ThemeBrightness>),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text('Theme'));
    expect(title.maxLines, 1);
  });

  testWidgets(
      'ReplayGain Mode label keeps a usable width at 150% text scale',
      (tester) async {
    // A phone-width surface — the segmented button and the label are only
    // in contention when the row is narrow.
    tester.view.physicalSize = const Size(411 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildSettings(textScale: 1.5));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(SegmentedButton<ReplayGainMode>),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // The segmented button's labels scale too, and as `trailing` it takes
    // its intrinsic width before the title column gets what is left. At
    // 1.5x that left roughly 110px, so "ReplayGain Mode" wrapped one or
    // two characters per line. Anything under half the row is unreadable.
    final width = tester.getSize(find.text('ReplayGain Mode')).width;
    expect(
      width,
      greaterThan(205),
      reason: 'label squeezed to ${width}px — it will wrap mid-word',
    );
  });

  testWidgets('a rip library folder out of reach can be chosen again (#170)',
      (tester) async {
    installFakeFilePicker(tester).directoryPath = '/Volumes/Other/FLAC';
    await tester.pumpWidget(
        _buildSettings(lostLibraryScan: _FakeRipScanNotifier()));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Choose folder…'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Choose folder…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose folder…'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, '/Volumes/Other/FLAC'),
        findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the path field follows a folder chosen on another screen',
      (tester) async {
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(ValueListenableBuilder(
      valueListenable: visible,
      builder: (_, on, child) => TickerMode(enabled: on, child: child!),
      child: _buildSettings(lostLibraryScan: _FakeRipScanNotifier()),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Scan Now'), 200,
        scrollable: find.byType(Scrollable).first);
    final field = find.widgetWithText(TextField, '/Volumes/Music/FLAC');
    expect(field, findsOneWidget);

    // Another screen is showing, as the shell keeps this one alive.
    visible.value = false;
    await tester.pump();
    await ProviderScope.containerOf(tester.element(field))
        .read(ripLibraryPathProvider.notifier)
        .setPickedPath('/Volumes/Other/FLAC');
    await tester.pump();
    visible.value = true;
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, '/Volumes/Other/FLAC'),
        findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('Scan Now leaves a folder that is out of reach alone (#170)',
      (tester) async {
    final scan = _FakeRipScanNotifier();
    await tester.pumpWidget(_buildSettings(lostLibraryScan: scan));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Scan Now'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Scan Now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
        find.widgetWithText(SnackBar, 'Still can’t open the rip library folder'),
        findsOneWidget);
    expect(scan.scanned, isEmpty);
  }, variant: TargetPlatformVariant.desktop());

  // -------------------------------------------------------------------------
  // Test 4 — sync section shows not-configured state when no postgres config
  // -------------------------------------------------------------------------

  testWidgets(
      'sync section shows not-configured state when postgresConfig is null',
      (tester) async {
    await tester.pumpWidget(_buildSettings());
    await tester.pumpAndSettle();

    expect(find.text('Sync not configured'), findsOneWidget);
    expect(
        find.text('Set up PostgreSQL connection first'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Test 5 — ApiKeyForm in isolation: MusicBrainz note and field labels
  // -------------------------------------------------------------------------

  testWidgets(
      'ApiKeyForm renders MusicBrainz built-in help note and TMDB field',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    final mockStorage = MockFlutterSecureStorage();
    when(() => mockStorage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(mockStorage),
          apiKeysProvider.overrideWith(_FakeApiKeysNotifier.new),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ApiKeyForm()),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.textContaining('MusicBrainz'), findsOneWidget);
    expect(find.textContaining('no key'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'TMDB Read Access Token (v4)'), findsOneWidget);
  });

  testWidgets('ApiKeyForm shows and saves the PriceCharting token',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues(
        {'api_key_pricecharting': 'token-1'});
    const storage = FlutterSecureStorage();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [secureStorageProvider.overrideWithValue(storage)],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ApiKeyForm()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final field = find.widgetWithText(TextField, 'PriceCharting Token');
    expect(tester.widget<TextField>(field).controller?.text, 'token-1');

    await tester.ensureVisible(field);
    await tester.enterText(field, 'token-2');
    await tester.tap(
        find.descendant(of: field, matching: find.byTooltip('Save')));
    await tester.pumpAndSettle();

    expect(await storage.read(key: 'api_key_pricecharting'), 'token-2');
  });
}

// ---------------------------------------------------------------------------
// Capturing notifier for theme-mode tests
// ---------------------------------------------------------------------------

class _CapturingThemeChoiceNotifier extends ThemeChoiceNotifier {
  _CapturingThemeChoiceNotifier({
    this.onSetFamily,
    this.onSetBrightness,
  });

  final void Function(ThemeFamily)? onSetFamily;
  final void Function(ThemeBrightness)? onSetBrightness;

  @override
  ThemeChoice build() => ThemeChoice.defaults;

  @override
  Future<void> setFamily(ThemeFamily family) async {
    state = state.copyWith(family: family);
    onSetFamily?.call(family);
  }

  @override
  Future<void> setBrightness(ThemeBrightness brightness) async {
    state = state.copyWith(brightness: brightness);
    onSetBrightness?.call(brightness);
  }
}
