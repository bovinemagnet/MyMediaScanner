// Widget tests for the back buttons on the TMDB list and conflict screens.
//
// Each is its own shell branch, opened on mobile from the TMDB section of
// Settings, so there is no route to pop and no automatic back button.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/domain/entities/tmdb_bridge_bucket.dart';
import 'package:mymediascanner/presentation/providers/tmdb_account_sync_provider.dart';
import 'package:mymediascanner/presentation/screens/tmdb/tmdb_bucket_screen.dart';
import 'package:mymediascanner/presentation/screens/tmdb/tmdb_resolve_conflicts_screen.dart';

void main() {
  Future<void> pumpAt(WidgetTester tester, Widget screen) async {
    final router = GoRouter(
      initialLocation: '/tmdb',
      routes: [
        GoRoute(
          path: '/settings',
          builder: (_, _) => const Scaffold(body: Text('settings')),
        ),
        GoRoute(path: '/tmdb', builder: (_, _) => screen),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tmdbBridgeBucketProvider.overrideWith(
            (ref, bucket) => Stream.value(const []),
          ),
          tmdbConflictedRowsProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> expectBackToSettings(WidgetTester tester) async {
    final back = find.descendant(
      of: find.byType(AppBar),
      matching: find.byIcon(Icons.arrow_back),
    );
    expect(back, findsOneWidget);

    await tester.tap(back);
    await tester.pumpAndSettle();

    expect(find.text('settings'), findsOneWidget);
  }

  for (final bucket in TmdbBridgeBucket.values) {
    testWidgets(
      'the ${bucket.name} list has a back button that returns to Settings',
      (tester) async {
        await pumpAt(tester, TmdbBucketScreen(bucket: bucket));
        await expectBackToSettings(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'the conflicts screen has a back button that returns to Settings',
    (tester) async {
      await pumpAt(tester, const TmdbResolveConflictsScreen());
      await expectBackToSettings(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
