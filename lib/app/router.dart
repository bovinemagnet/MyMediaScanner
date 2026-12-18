import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:mymediascanner/presentation/screens/batch/batch_placeholder_screen.dart';
import 'package:mymediascanner/presentation/screens/batch/batch_history_screen.dart';
import 'package:mymediascanner/presentation/screens/collection/collection_screen.dart';
import 'package:mymediascanner/presentation/screens/collection/statistics_screen.dart';
import 'package:mymediascanner/presentation/screens/dashboard/dashboard_screen.dart';
import 'package:mymediascanner/presentation/screens/disambiguation/disambiguation_screen.dart';
import 'package:mymediascanner/presentation/screens/import/import_screen.dart';
import 'package:mymediascanner/presentation/screens/item_detail/edit_item_screen.dart';
import 'package:mymediascanner/presentation/screens/item_detail/item_detail_screen.dart';
import 'package:mymediascanner/presentation/screens/manual_add/manual_add_screen.dart';
import 'package:mymediascanner/presentation/screens/metadata_confirm/metadata_confirm_screen.dart';
import 'package:mymediascanner/presentation/screens/rips/rips_screen.dart';
import 'package:mymediascanner/presentation/screens/scanner/scanner_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/backup_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/dedupe_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/settings_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/trash_screen.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/postgres_config_form.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/sync_log_viewer.dart';
import 'package:mymediascanner/presentation/screens/shelves/shelf_detail_screen.dart';
import 'package:mymediascanner/presentation/screens/shelves/shelves_screen.dart';
import 'package:mymediascanner/presentation/screens/wishlist/wishlist_screen.dart';
import 'package:mymediascanner/presentation/screens/locations/location_browser_screen.dart';
import 'package:mymediascanner/presentation/screens/series/series_list_screen.dart';
import 'package:mymediascanner/presentation/screens/series/series_detail_screen.dart';
import 'package:mymediascanner/presentation/screens/wishlist_suggestions/wishlist_suggestions_screen.dart';
import 'package:mymediascanner/presentation/screens/labels/label_print_screen.dart';
import 'package:mymediascanner/presentation/screens/export/static_export_screen.dart';
import 'package:mymediascanner/presentation/screens/about/about_screen.dart';
import 'package:mymediascanner/presentation/screens/borrowers/borrowers_screen.dart';
import 'package:mymediascanner/presentation/screens/borrowers/borrower_detail_screen.dart';
import 'package:mymediascanner/presentation/widgets/app_scaffold.dart';
import 'package:mymediascanner/presentation/widgets/branch_back_guard.dart';
import 'package:mymediascanner/domain/entities/tmdb_bridge_bucket.dart';
import 'package:mymediascanner/presentation/screens/tmdb/tmdb_bucket_screen.dart';
import 'package:mymediascanner/presentation/screens/tmdb/tmdb_resolve_conflicts_screen.dart';

/// Fade + slide up transition for detail/modal routes.
CustomTransitionPage<void> _fadeSlideTransition(
    GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final fadeIn = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
      );
      final slideUp = Tween<Offset>(
        begin: const Offset(0, 0.04),
        end: Offset.zero,
      ).animate(fadeIn);
      return FadeTransition(
        opacity: fadeIn,
        child: SlideTransition(position: slideUp, child: child),
      );
    },
    transitionDuration: const Duration(milliseconds: 250),
  );
}

final _rootNavigatorKey = GlobalKey<NavigatorState>();

/// Route branches (indices must match sidebar/bottom-nav mapping in
/// [AppScaffold]):
///
///   0  = Dashboard      (desktop sidebar + mobile bottom nav)
///   1  = Collection     (desktop sidebar + mobile bottom nav as "Library")
///   2  = Scanner        (mobile bottom nav only)
///   3  = Shelves        (desktop sidebar only)
///   4  = Batch Editor   (desktop sidebar only)
///   5  = Insights       (desktop sidebar + mobile bottom nav)
///   6  = Settings       (desktop sidebar only)
///   7  = Rips           (desktop sidebar only)
///   8  = Wishlist       (desktop sidebar only)
///   9  = Locations      (desktop sidebar only)
///   10 = Series         (desktop sidebar only)
///   11 = Wishlist Suggestions (desktop sidebar only)
///   12 = TMDB Watchlist (desktop sidebar, shown when TMDB connected)
///   13 = TMDB Rated     (desktop sidebar, shown when TMDB connected)
///   14 = TMDB Favourites (desktop sidebar, shown when TMDB connected)
///   15 = TMDB Saved        (desktop sidebar, shown when TMDB connected)
///   16 = TMDB Resolve Conflicts (desktop sidebar, shown when TMDB connected
///        AND conflict policy == askUser AND conflicts.length > 0)
final router = GoRouter(
  navigatorKey: _rootNavigatorKey,
  initialLocation: '/',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) => ShellBackScope(
        navigationShell: navigationShell,
        child: AppScaffold(navigationShell: navigationShell),
      ),
      branches: [
        // 0 — Dashboard
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) =>
                  const BranchBackGuard(child: DashboardScreen()),
            ),
          ],
        ),

        // 1 — Collection / Library
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/collection',
              builder: (context, state) =>
                  const BranchBackGuard(child: CollectionScreen()),
              routes: [
                GoRoute(
                  path: 'statistics',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const StatisticsScreen()),
                ),
                GoRoute(
                  path: 'add-manual',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const ManualAddScreen()),
                ),
                GoRoute(
                  path: 'item/:id',
                  builder: (context, state) => ItemDetailScreen(
                    itemId: state.pathParameters['id']!,
                  ),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      parentNavigatorKey: _rootNavigatorKey,
                      pageBuilder: (context, state) => _fadeSlideTransition(
                        state,
                        EditItemScreen(
                          itemId: state.pathParameters['id']!,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),

        // 2 — Scanner
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/scan',
              builder: (context, state) =>
                  const BranchBackGuard(child: ScannerScreen()),
              routes: [
                GoRoute(
                  path: 'confirm',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) => _fadeSlideTransition(
                      state, const MetadataConfirmScreen()),
                ),
                GoRoute(
                  path: 'disambiguate',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) => _fadeSlideTransition(
                      state, const DisambiguationScreen()),
                ),
              ],
            ),
          ],
        ),

        // 3 — Shelves
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/shelves',
              builder: (context, state) =>
                  const BranchBackGuard(child: ShelvesScreen()),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) => ShelfDetailScreen(
                    shelfId: state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
          ],
        ),

        // 4 — Batch Editor
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/batch',
              builder: (context, state) => const BranchBackGuard(
                  child: BatchPlaceholderScreen()),
              routes: [
                GoRoute(
                  path: 'history',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) => _fadeSlideTransition(
                      state, const BatchHistoryScreen()),
                ),
              ],
            ),
          ],
        ),

        // 5 — Insights (Statistics)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/insights',
              builder: (context, state) =>
                  const BranchBackGuard(child: StatisticsScreen()),
            ),
          ],
        ),

        // 6 — Settings
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/settings',
              builder: (context, state) =>
                  const BranchBackGuard(child: SettingsScreen()),
              routes: [
                GoRoute(
                  path: 'postgres',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) => _fadeSlideTransition(
                      state, const PostgresConfigForm()),
                ),
                GoRoute(
                  path: 'sync-log',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const SyncLogViewer()),
                ),
                GoRoute(
                  path: 'about',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const AboutScreen()),
                ),
                GoRoute(
                  path: 'borrowers',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const BorrowersScreen()),
                ),
                GoRoute(
                  path: 'import',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const ImportScreen()),
                ),
                GoRoute(
                  path: 'labels',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const LabelPrintScreen()),
                ),
                GoRoute(
                  path: 'export',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) => _fadeSlideTransition(
                      state, const StaticExportScreen()),
                ),
                GoRoute(
                  path: 'trash',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const TrashScreen()),
                ),
                GoRoute(
                  path: 'dedupe',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const DedupeScreen()),
                ),
                GoRoute(
                  path: 'backup',
                  parentNavigatorKey: _rootNavigatorKey,
                  pageBuilder: (context, state) =>
                      _fadeSlideTransition(state, const BackupScreen()),
                ),
              ],
            ),
          ],
        ),

        // 7 — Rips
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/rips',
              builder: (context, state) =>
                  const BranchBackGuard(child: RipsScreen()),
            ),
          ],
        ),

        // 8 — Wishlist (desktop sidebar only)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/wishlist',
              builder: (context, state) =>
                  const BranchBackGuard(child: WishlistScreen()),
            ),
          ],
        ),

        // 9 — Locations (desktop sidebar only)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/locations',
              builder: (context, state) => const BranchBackGuard(
                  child: LocationBrowserScreen()),
            ),
          ],
        ),

        // 10 — Series (desktop sidebar only)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/series',
              builder: (context, state) =>
                  const BranchBackGuard(child: SeriesListScreen()),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (context, state) => SeriesDetailScreen(
                    seriesId: state.pathParameters['id']!,
                  ),
                ),
              ],
            ),
          ],
        ),

        // 11 — Wishlist suggestions (desktop sidebar only)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/wishlist-suggestions',
              builder: (context, state) => const BranchBackGuard(
                  child: WishlistSuggestionsScreen()),
            ),
          ],
        ),

        // 12 — TMDB Watchlist (desktop sidebar, shown when TMDB connected)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tmdb/watchlist',
              pageBuilder: (context, state) => const NoTransitionPage(
                  child: BranchBackGuard(
                      child: TmdbBucketScreen(
                          bucket: TmdbBridgeBucket.watchlist))),
            ),
          ],
        ),

        // 13 — TMDB Rated (desktop sidebar, shown when TMDB connected)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tmdb/rated',
              pageBuilder: (context, state) => const NoTransitionPage(
                  child: BranchBackGuard(
                      child: TmdbBucketScreen(
                          bucket: TmdbBridgeBucket.rated))),
            ),
          ],
        ),

        // 14 — TMDB Favourites (desktop sidebar, shown when TMDB connected)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tmdb/favourites',
              pageBuilder: (context, state) => const NoTransitionPage(
                  child: BranchBackGuard(
                      child: TmdbBucketScreen(
                          bucket: TmdbBridgeBucket.favourite))),
            ),
          ],
        ),

        // 15 — TMDB Saved (desktop sidebar, shown when TMDB connected)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tmdb/saved',
              pageBuilder: (context, state) => const NoTransitionPage(
                  child: BranchBackGuard(
                      child: TmdbBucketScreen(
                          bucket: TmdbBridgeBucket.saved))),
            ),
          ],
        ),

        // 16 — TMDB Resolve Conflicts (desktop sidebar, conditional on
        //       TMDB connected + policy==askUser + conflicts.length > 0)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tmdb/conflicts',
              pageBuilder: (context, state) => const NoTransitionPage(
                  child: BranchBackGuard(child: TmdbResolveConflictsScreen())),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/borrowers/:id',
      parentNavigatorKey: _rootNavigatorKey,
      pageBuilder: (context, state) => _fadeSlideTransition(
        state,
        BorrowerDetailScreen(
          borrowerId: state.pathParameters['id']!,
        ),
      ),
    ),
  ],
);
