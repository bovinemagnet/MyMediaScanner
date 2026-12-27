// Integration tests for sidebar navigation.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/presentation/screens/batch/batch_placeholder_screen.dart';
import 'package:mymediascanner/presentation/screens/collection/collection_screen.dart';
import 'package:mymediascanner/presentation/screens/collection/statistics_screen.dart';
import 'package:mymediascanner/presentation/screens/dashboard/dashboard_screen.dart';
import 'package:mymediascanner/presentation/screens/locations/location_browser_screen.dart';
import 'package:mymediascanner/presentation/screens/rips/rips_screen.dart';
import 'package:mymediascanner/presentation/screens/scanner/scanner_screen.dart';
import 'package:mymediascanner/presentation/screens/series/series_list_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/settings_screen.dart';
import 'package:mymediascanner/presentation/screens/shelves/shelves_screen.dart';
import 'package:mymediascanner/presentation/screens/wishlist/wishlist_screen.dart';
import 'package:mymediascanner/presentation/screens/wishlist_suggestions/wishlist_suggestions_screen.dart';

import 'helpers/test_app.dart';

void main() {
  group('sidebar navigation', () {
    testWidgets('can navigate to all sidebar destinations', (tester) async {
      // Set a wide surface so the sidebar is expanded with labels visible
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpTestApp();
      await tester.pumpAndSettle();

      // Dashboard is the initial route
      expect(find.byType(DashboardScreen), findsOneWidget);

      // The sidebar always shows every label, so look for the screen itself.
      // Hidden branches stay mounted but offstage, where find skips them.
      const destinations = <String, Type>{
        'Library': CollectionScreen,
        'Scanner': ScannerScreen,
        'Shelves': ShelvesScreen,
        'Batch Editor': BatchPlaceholderScreen,
        'Insights': StatisticsScreen,
        'Settings': SettingsScreen,
        'Rips': RipsScreen,
        'Wishlist': WishlistScreen,
        'Locations': LocationBrowserScreen,
        'Series': SeriesListScreen,
        'Suggestions': WishlistSuggestionsScreen,
        'Dashboard': DashboardScreen,
      };
      for (final MapEntry(key: label, value: screen)
          in destinations.entries) {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
        expect(find.byType(screen), findsOneWidget, reason: label);
      }
    });
  });
}
