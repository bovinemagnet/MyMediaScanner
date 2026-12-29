import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/scan_result.dart';
import 'package:mymediascanner/presentation/providers/scanner_provider.dart';
import 'package:mymediascanner/presentation/screens/scanner/desktop_scan_screen.dart';

/// Lets a test put the scanner into any state without a metadata lookup.
class _TestScannerNotifier extends ScannerNotifier {
  void emit(ScannerState next) => state = next;
}

void main() {
  // The scan box in the shape the real router gives it: a branch of an
  // indexed-stack shell, which stays mounted while another branch is shown,
  // with the confirm page on the root navigator.
  late GoRouter router;

  final scanBox = find.byType(TextField, skipOffstage: false);

  Future<_TestScannerNotifier> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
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
                builder: (_, _) => const DesktopScanScreen(),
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

    final notifier = _TestScannerNotifier();
    await tester.pumpWidget(ProviderScope(
      overrides: [scannerProvider.overrideWith(() => notifier)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    return notifier;
  }

  bool boxHasFocus(WidgetTester tester) =>
      tester.widget<TextField>(scanBox).focusNode!.hasFocus;

  testWidgets('the scan box has focus when the screen opens', (tester) async {
    await pumpShell(tester);

    expect(boxHasFocus(tester), isTrue);
  });

  testWidgets('the scan box takes focus again on return from another section',
      (tester) async {
    await pumpShell(tester);

    router.go('/');
    await tester.pumpAndSettle();
    expect(find.text('dashboard'), findsOneWidget);
    expect(boxHasFocus(tester), isFalse);

    router.go('/scan');
    await tester.pumpAndSettle();
    expect(boxHasFocus(tester), isTrue);
  });

  testWidgets('the scan box takes focus again after a save to the dashboard',
      (tester) async {
    final scanner = await pumpShell(tester);

    scanner.emit(const ScannerState(
      state: ScanState.found,
      result: ScanResult.single(
        metadata: MetadataResult(barcode: '1', barcodeType: 'ean13'),
        isDuplicate: false,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('confirm'), findsOneWidget);

    scanner.reset();
    router.go('/');
    await tester.pumpAndSettle();
    expect(boxHasFocus(tester), isFalse);

    router.go('/scan');
    await tester.pumpAndSettle();
    expect(boxHasFocus(tester), isTrue);
  });
}
