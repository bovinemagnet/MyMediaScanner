import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/presentation/providers/batch_editor_provider.dart';
import 'package:mymediascanner/presentation/providers/scanner_provider.dart';
import 'package:mymediascanner/presentation/screens/scanner/mobile_scan_screen.dart';

/// Stands in for the device camera and records whether it is running. It
/// takes a moment to start, as a real one does, so that a second start while
/// the first is under way is caught.
class _FakeCamera extends MobileScannerPlatform {
  bool isRunning = false;
  int startCount = 0;

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    startCount++;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    isRunning = true;
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(1920, 1080),
    );
  }

  @override
  Future<void> stop() async => isRunning = false;

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async => isRunning = false;
}

/// Answers every barcode with [outcome] instead of a metadata lookup.
class _FakeScannerNotifier extends ScannerNotifier {
  ScanState outcome = ScanState.found;

  @override
  Future<void> onBarcodeScanned(String barcode, {MediaType? typeHint}) async {
    state = state.copyWith(state: ScanState.lookingUp);
    state = state.copyWith(
      state: outcome,
      result: outcome == ScanState.error
          ? null
          : ScanResult.single(
              metadata: MetadataResult(barcode: barcode, barcodeType: 'ean13'),
              isDuplicate: outcome == ScanState.duplicate,
            ),
    );
  }

  @override
  Future<void> queueToBatch(ScanResult result) async => incrementBatchCount();
}

class _EmptyBatchEditor extends BatchEditorNotifier {
  @override
  Future<BatchEditorState> build() async => const BatchEditorState();
}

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

/// WCAG contrast ratio of the text [label] as painted over [backdrop].
double _contrastOf(WidgetTester tester, String label, Color backdrop) {
  final text = tester.renderObject<RenderParagraph>(find.text(label)).text;
  final painted = Color.alphaBlend(text.style!.color!, backdrop);
  final a = painted.computeLuminance() + 0.05;
  final b = backdrop.computeLuminance() + 0.05;
  return a > b ? a / b : b / a;
}

void main() {
  late _FakeCamera camera;
  late _FakeScannerNotifier scanner;
  late GoRouter router;

  final scanBox = find.byType(TextField, skipOffstage: false);

  setUp(() {
    final original = MobileScannerPlatform.instance;
    addTearDown(() => MobileScannerPlatform.instance = original);
    MobileScannerPlatform.instance = camera = _FakeCamera();
  });

  /// Opens the scan screen in the shape the real router gives it, a shell
  /// branch that stays mounted while another is shown.
  Future<void> pumpScanScreen(WidgetTester tester, {ThemeData? theme}) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final rootKey = GlobalKey<NavigatorState>();
    router = GoRouter(
      navigatorKey: rootKey,
      initialLocation: '/scan',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => Scaffold(body: shell),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(path: '/', builder: (_, _) => const Text('dashboard')),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: '/scan',
                builder: (_, _) => const MobileScanScreen(),
                routes: [
                  GoRoute(
                    path: 'confirm',
                    parentNavigatorKey: rootKey,
                    builder: (_, _) => const Scaffold(body: Text('confirm')),
                  ),
                ],
              ),
            ]),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    scanner = _FakeScannerNotifier();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        scannerProvider.overrideWith(() => scanner),
        batchEditorProvider.overrideWith(_EmptyBatchEditor.new),
      ],
      child: MaterialApp.router(theme: theme, routerConfig: router),
    ));
    await tester.pumpAndSettle();
  }

  /// Opens the scan screen and switches it to external scanner mode.
  Future<void> pumpExternalMode(WidgetTester tester, {ThemeData? theme}) async {
    await pumpScanScreen(tester, theme: theme);
    await tester.tap(find.byIcon(Icons.bluetooth));
    await tester.pumpAndSettle();
  }

  /// Types a barcode and Enter the way a scanner does, without tapping first.
  Future<void> scan(WidgetTester tester) async {
    tester.testTextInput.enterText('5051892002233');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  void expectReadyForNextScan(WidgetTester tester) {
    expect(tester.widget<TextField>(scanBox).focusNode!.hasFocus, isTrue,
        reason: 'the scan box should have focus');
    expect(camera.isRunning, isFalse,
        reason: 'the camera should stay off in external scanner mode');
  }

  group('external scanner mode is ready for the next scan', () {
    testWidgets('when it is switched on', (tester) async {
      await pumpExternalMode(tester);

      expectReadyForNextScan(tester);
    });

    testWidgets('after a batch scan', (tester) async {
      await pumpExternalMode(tester);
      scanner.toggleBatchMode();
      await tester.pumpAndSettle();

      await scan(tester);

      expect(scanner.state.batchCount, 1);
      expectReadyForNextScan(tester);
    });

    testWidgets('after a failed lookup', (tester) async {
      await pumpExternalMode(tester);
      scanner.outcome = ScanState.error;

      await scan(tester);

      expectReadyForNextScan(tester);
    });

    testWidgets('after declining a duplicate', (tester) async {
      await pumpExternalMode(tester);
      scanner.outcome = ScanState.duplicate;

      await scan(tester);
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Scan again'),
      ));
      await tester.pumpAndSettle();

      expectReadyForNextScan(tester);
    });

    testWidgets('after the confirm page is closed', (tester) async {
      await pumpExternalMode(tester);
      await scan(tester);
      expect(find.text('confirm'), findsOneWidget);

      router.go('/scan');
      scanner.reset();
      await tester.pumpAndSettle();

      expectReadyForNextScan(tester);
    });

    testWidgets('after a save and a return from the dashboard',
        (tester) async {
      await pumpExternalMode(tester);
      await scan(tester);

      scanner.reset();
      router.go('/');
      await tester.pumpAndSettle();
      expect(find.text('dashboard'), findsOneWidget);
      router.go('/scan');
      await tester.pumpAndSettle();

      expectReadyForNextScan(tester);
    });
  });

  group('switching back to the camera', () {
    final cameraButton = find.byTooltip('Use camera');

    testWidgets('starts the camera once', (tester) async {
      await pumpExternalMode(tester);
      final startsBefore = camera.startCount;

      await tester.tap(cameraButton);
      // Show the viewfinder before the camera has had time to start.
      await tester.pump();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(scanBox, findsNothing);
      expect(camera.isRunning, isTrue);
      expect(camera.startCount - startsBefore, 1);
    });

    testWidgets('allows a return to the external scanner', (tester) async {
      await pumpExternalMode(tester);
      await tester.tap(cameraButton);
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.bluetooth));
      await tester.pumpAndSettle();

      expectReadyForNextScan(tester);
    });

    testWidgets('is not offered during a lookup', (tester) async {
      await pumpExternalMode(tester);
      scanner.outcome = ScanState.lookingUp;

      tester.testTextInput.enterText('5051892002233');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(find.text('Cancel'), findsOneWidget);
      expect(cameraButton, findsNothing);
    });
  });

  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    group('in $name', () {
      testWidgets('text over the camera is readable', (tester) async {
        await pumpScanScreen(tester, theme: theme);

        // The hardest case: a white picture behind the overlay's dark tint.
        final picture = Color.alphaBlend(
            Colors.black.withValues(alpha: 0.6), Colors.white);
        for (final label in ['MyMediaScanner', 'Batch', 'Wishlist', 'ISBN']) {
          expect(_contrastOf(tester, label, picture),
              greaterThanOrEqualTo(4.5),
              reason: label);
        }
      });

      testWidgets('the lookup message over the camera is readable',
          (tester) async {
        await pumpScanScreen(tester, theme: theme);
        scanner.outcome = ScanState.lookingUp;
        await scanner.onBarcodeScanned('5051892002233');
        await tester.pump();

        // The strip's own tint over the same white picture.
        final strip = Color.alphaBlend(Colors.black.withValues(alpha: 0.84),
            Colors.white);
        expect(_contrastOf(tester, 'SCANNING METADATA\u2026', strip),
            greaterThanOrEqualTo(4.5));
      });

      testWidgets('the bar is readable in external scanner mode',
          (tester) async {
        await pumpExternalMode(tester, theme: theme);

        expect(_contrastOf(tester, 'Batch', theme.scaffoldBackgroundColor),
            greaterThanOrEqualTo(4.5));
        final statusBar = tester
            .widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            ))
            .value;
        expect(
          statusBar.statusBarIconBrightness,
          theme.brightness == Brightness.light
              ? Brightness.dark
              : Brightness.light,
        );
      });
    });
  }

  testWidgets('rotating the phone does not bring a hidden keyboard back',
      (tester) async {
    await pumpExternalMode(tester);
    tester.widget<TextField>(scanBox).focusNode!.unfocus();
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(1200, 1100);
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(scanBox).focusNode!.hasFocus, isFalse);
  });
}
