# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project: MyMediaScanner

Cross-platform Flutter/Dart application for scanning barcodes on physical media (CDs, DVDs, Blu-rays, books, video games) and building a personal collection catalogue. Supports Android, iOS, macOS, Windows, and Linux. Data is stored locally in SQLite with optional sync to self-hosted PostgreSQL.

### Additional Features

- Lending tracker (borrowers and loans management)
- Critic scores from TMDB, Discogs, and Google Books
- FLAC/MP3 rip library scanner with CUE sheet support and coverage comparison against physical collection
- Rip album artwork: extracted at scan time (folder image `cover|folder|album|front`.`jpg|jpeg|png` preferred, embedded FLAC PICTURE fallback) and cached under Application Support/`rip_covers`; path stored in `rip_albums.cover_path`
- Audio quality analysis (AccurateRip verification + click/pop/clipping/dropout detection via `audio_defect_detector`)
- Insights & analytics dashboard with CSV/JSON export
- Camera + Bluetooth/USB scanner support on mobile; webcam scanning on all desktop platforms
- Media type filter on scan screen
- Batch scanning mode with queue-based review and bulk save
- IMDb ID lookup (tt1234567) via TMDB find endpoint
- Cover OCR text recognition (ML Kit on Android/iOS, Vision framework on macOS)
- Theme selector: palette family (Classic / Popcorn / Kinetic / Vault / Index) × brightness (system/light/dark) persisted to SharedPreferences
- Resizable master-detail split with drag divider (persisted to SharedPreferences)
- Keyboard navigation in collection and rips tables (arrow keys, Enter, Delete, Escape)
- Auto-collapse sidebar to drawer on narrow desktop windows

## Technology Stack

- **UI:** Flutter (all platforms), custom design system with five palette families: Classic (Obsidian Lens dark + Precision Editorial light), Popcorn (vibrant coral/mint/periwinkle, light + dark), Kinetic (electric green, technical mono), Vault (warm brass, spotlit shelf), and Index/Cobalt (cool cobalt, data-forward). Built on Material 3 with hand-crafted colour schemes, Manrope + Inter typography, glassmorphism, and tonal container architecture. Media-type colours flow through the `AppMediaColors` theme extension so adding new palettes is hex-only.
- **State:** Riverpod 3.x with hand-written providers (Notifier and AsyncNotifier); `riverpod_generator` is not used due to incompatibility with `drift_dev`
- **Local DB:** Drift (SQLite) with type-safe DAOs
- **Remote DB:** PostgreSQL via `postgres` Dart package (direct connection, no intermediary API)
- **HTTP:** Dio + Retrofit for metadata API clients (TMDB, TVDB, Discogs, MusicBrainz, TheAudioDB, Fanart, Google Books, Open Library, UPCitemdb)
- **Navigation:** GoRouter with StatefulShellRoute; desktop sidebar + glassmorphism mobile bottom nav
- **Models:** Freezed for immutable entities and sealed classes
- **Scanning:** mobile_scanner (ML Kit) on Android/iOS/macOS; camera_desktop + flutter_zxing on Windows/Linux; keyboard-wedge USB scanner on all desktop platforms
- **OCR:** Google ML Kit text recognition (Android/iOS); macOS Vision framework via method channel (`com.mymediascanner/vision_ocr`); Windows/Linux desktop OCR not currently wired (`TesseractOcrService` is a no-op stub)
- **Secrets:** flutter_secure_storage for Postgres credentials and API keys. Non-secrets (rip library path, its sandbox bookmark) live in SharedPreferences — macOS Keychain items do not survive relaunches of ad-hoc-signed debug builds, so never park settings that must persist in secure storage
- **Fonts:** Manrope and Inter bundled in `assets/fonts/` (no google_fonts runtime dependency)

## Build & Development Commands

```bash
# Run code generation after schema, annotation, or model changes
dart run build_runner build

# Run all tests
flutter test

# Run a single test file
flutter test test/unit/domain/scan_barcode_usecase_test.dart

# Run tests matching a name pattern
flutter test --name "should return metadata"

# Run the app
flutter run

# Analyse code
flutter analyze

# Build Android APK (debug, dev flavour)
flutter build apk --debug --flavor dev

# Build Android APK (release, prod flavour)
flutter build apk --release --flavor prod

# Build iOS (without codesigning)
flutter build ios --no-codesign

# Build macOS
flutter build macos --debug
```

## Testing

The project has ~1,790 unit/widget tests covering domain logic, data layer, presentation providers, and widget tests, plus integration tests (18 files) covering full-app user flows. Run `flutter test` to execute the unit/widget suite. Run the integration tests with `flutter test integration_test -d macos` (or `linux`), or one file with `flutter test integration_test/<file>.dart -d macos`; CI runs them all on Linux. Tests use `mocktail` for mocking and `ProviderContainer` with overrides for provider testing.

Query timings on a synthetic large library (20,000 items, 2,000 rip albums) live in `benchmark/`, outside the default suite, together with the rip write paths (rescan, quality analysis) timed while the library-wide streams are listened to, the library-wide matching jobs (duplicate finder, rip matching), and the Insights load and saves made while it is open, each with the longest stall it causes on the calling isolate: run `flutter test benchmark/` before and after a change to the database, the collection/rips queries or the rip writes, on the same machine.

### Runtime UI Automation (Marionette MCP)

The app is instrumented with [Marionette](https://github.com/leancodepl/marionette_mcp) so AI agents can drive a running debug build (inspect the widget tree, tap, enter text, scroll, screenshot, read logs, hot reload). Intended primarily for exploratory/smoke testing of the desktop app; codify anything worth keeping as a real integration test.

- `marionette_flutter` is a normal dependency; `MarionetteBinding.ensureInitialized()` is called in `main.dart` behind `kDebugMode`, so nothing ships in release builds. `.withMaterialUi()` from `marionette_material` makes it recognise the `material_ui` widgets; without it, buttons and fields are listed only as anonymous parts. Chips, list tiles and `GradientButton` are still listed as an `InkWell` plus their text, and can be tapped by text.
- The MCP server is registered in `.mcp.json` as `dart pub global run marionette_mcp` — it requires a one-off `dart pub global activate marionette_mcp` on each machine (the bare `marionette_mcp` command is not used because `~/.pub-cache/bin` may not be on PATH). `connect` refuses unless its version is exactly that of `marionette_flutter` in `pubspec.lock`: after upgrading either, activate the matching one with `dart pub global activate marionette_mcp <version>` and restart the MCP server.
- To use: run the app in debug mode (e.g. `flutter run -d macos`), copy the VM service URI from the console, and pass the WebSocket form (`ws://127.0.0.1:<port>/<token>/ws`) to the `connect` tool.
- Available tools include `tap`, `enter_text`, `scroll_to`, `press_key` (useful for the table keyboard-navigation flows), `take_screenshots`, `get_logs`, `hot_reload`, and `hot_restart`.

## Architecture

Clean architecture with strict dependency rules: `domain/` has zero dependencies on `data/` or `presentation/`.

```
lib/
  app/
    theme/      → Custom design system (app_colors, app_typography, app_theme, app_theme_extensions, app_media_colors, app_layout_extension, app_shapes)
    app.dart    → MaterialApp.router with palette × brightness theme choice
    router.dart → GoRouter with 8 StatefulShellBranch routes
  core/
    constants/  → App constants, breakpoints, window dimensions
    services/
      camera/   → CameraService abstraction, MobileScannerCameraService, NativeCameraService, BarcodeDetector
    utils/      → Platform utils, barcode utils, cover OCR helper, Vision OCR channel, Tesseract OCR service
  data/
    local/      → Drift database, tables, DAOs
    remote/
      api/      → Retrofit API clients (tmdb/, discogs/, google_books/, open_library/, upc/)
      sync/     → PostgreSQL sync client, conflict resolution
    mappers/    → DTO → domain entity converters
    repositories/ → Concrete implementations of domain interfaces
  domain/
    entities/   → Pure Dart models (@freezed), enums
    repositories/ → Abstract interfaces (prefixed with I)
    usecases/   → Business logic orchestrators
  presentation/
    providers/  → Riverpod providers (hand-written), including batch_editor_provider, split_ratio_provider
    screens/
      dashboard/      → Landing page with hero text, quick scan CTA, recent additions
      collection/     → Library grid/table view with master-detail, statistics/insights
      scanner/        → Mobile camera scanner + desktop keyboard/webcam scanner
      shelves/        → Shelf management with drag-reorder
      batch/          → Batch editor with queue review, conflict resolution, bulk save
      item_detail/    → Item detail with cover art hero, metadata sections, lending, rip status
      metadata_confirm/ → Post-scan metadata review and editing
      disambiguation/   → Multi-match candidate selection
      settings/       → API keys, sync config, theme mode toggle, FLAC library config
      rips/           → Rip library browser with coverage and quality analysis
      about/          → App info, features list, licences
    widgets/    → Shared widgets (app_scaffold with sidebar/drawer/glassmorphism nav, glass_container, gradient_button, screen_header, master_detail_layout with resizable split, table_keyboard_navigation, empty/error/loading states)
```

## Navigation Structure

Routes are organised as 17 `StatefulShellBranch` entries. Only branches 0,
1, 2 and 5 own a mobile bottom-nav destination; every other branch is
reached from within one of those:

| Branch | Route | Screen | Desktop Sidebar | Mobile Bottom Nav |
|--------|-------|--------|-----------------|-------------------|
| 0 | `/` | Dashboard | Yes | Yes (Home) |
| 1 | `/collection` | Collection/Library | Yes | Yes (Library) |
| 2 | `/scan` | Scanner | Yes | Yes |
| 3 | `/shelves` | Shelves | Yes | No (accessible from Library AppBar) |
| 4 | `/batch` | Batch Editor | Yes | No (from the scan screen) |
| 5 | `/insights` | Insights/Statistics | Yes | Yes |
| 6 | `/settings` | Settings | Yes | No (from the dashboard gear) |
| 7 | `/rips` | Rips (desktop only) | Yes | No |
| 8 | `/wishlist` | Wishlist | Yes | No (from Library AppBar) |
| 9 | `/locations` | Locations | Yes | No (desktop only) |
| 10 | `/series` | Series | Yes | No (desktop only) |
| 11 | `/wishlist-suggestions` | Wishlist suggestions | Yes | No (from the dashboard) |
| 12–15 | `/tmdb/{watchlist,rated,favourites,saved}` | TMDB account lists | When TMDB connected | No (from Settings) |
| 16 | `/tmdb/conflicts` | TMDB sync conflicts | When conflicts exist | No (from Settings) |

Item detail routes are nested under collection: `/collection/item/:id`

Adding a branch means touching three places, and two of them fail
silently if you miss them:

1. Both mappings in `presentation/widgets/app_scaffold.dart` —
   `shellIndexToMobileIndex` (which bottom-nav tab highlights) and
   `shellIndexToBackBranch` (where system back goes). A branch with no
   entry falls back to Home, which reads as the nav highlighting an
   unrelated tab.
2. Wrap the branch's **root** route builder in `BranchBackGuard` in
   `app/router.dart`. This is what consults `shellIndexToBackBranch`;
   without it, system back closes the app from that branch on Android
   15+. The shell builder also wraps `AppScaffold` in `ShellBackScope`,
   which covers every branch with no per-branch change — keep both. On
   Android 15+ the OS hands back to Flutter only if the last
   `NavigationNotification` said the framework can handle it, and
   switching back to an already-mounted branch sends one only from the
   root navigator: `ShellBackScope` makes that one right, the guard makes
   the branch's own right. A shell-level guard on its own (#116) let back
   close the app on an Android 16 device, so do not replace the
   per-branch guards with it. Nested routes (item detail, shelf detail)
   need no guard — their branch navigator pops them first.
3. Give the branch-root screen an explicit `leading` back button, since
   there is no route to pop.

Widget tests that press back with `handlePopRoute` use the legacy pop
channel and cannot see any of this; the tests in
`branch_back_guard_test.dart` that record
`SystemNavigator.setFrameworkHandlesBack` can. Still verify back
navigation on a real Android 15+ device or emulator —
`adb logcat -s WindowOnBackDispatcher` shows whether Flutter's callback
(`FlutterActivity`) or the activity's default is on top.

## Design System

The app exposes five palette families, each with a light and dark variant.
The user picks a `ThemeFamily` and a `ThemeBrightness` (system / light / dark)
independently from Settings.

**Classic — editorial, restrained**
- **Dark ("Obsidian Lens"):** Deep obsidian surfaces (#0e0e0e), electric cyan primary (#6dddff), Inter body text
- **Light ("Precision Editorial"):** Off-white surfaces (#f5f6f7), deep teal primary (#00647a), Manrope throughout

**Popcorn — vibrant, friendly**
- **Light:** Warm ivory surface (#FFF6EC), coral primary (#FF5E3A), mint secondary (#00C4B8), periwinkle tertiary. Chunkier radii, full-pill chips, floating mobile nav with raised scan FAB.
- **Dark:** Warm charcoal surface (#161416), lifted coral (#FF7A5C), ivory ink.

**Kinetic — technical, monochrome** (`ThemeFamily.kinetic`)
- **Dark:** Near-black surfaces (#0a0b0d), electric green primary (#00e5a0), cool-slate neutrals.
- **Light:** Muted sage surfaces (#eaeeec), mint green primary (#00c389).

**Vault — warm, atmospheric** (`ThemeFamily.vault`)
- **Dark:** Deep espresso surfaces (#100e0f), warm brass primary (#e3a85a), sepia neutrals.
- **Light:** Warm parchment surfaces (#f0e9db), amber-brown primary (#9a6a37).

**Index / Cobalt — precise, data-forward** (`ThemeFamily.cobalt`)
- **Dark:** Cool navy surfaces (#0e1116), cobalt blue primary (#5b7bff).
- **Light:** Cool blue-grey surfaces (#eef0f3), deep cobalt primary (#2742c8).

Design principles: "no-line" rule (tonal shifts instead of borders), glassmorphism for navigation, gradient CTAs, ghost borders, ambient shadows. Three `ThemeExtension`s carry the non-Material tokens:
- `AppDesignExtension` — glassmorphism, gradient, ghost-border, shadow.
- `AppMediaColors` — per-media-type hues (film/tv/music/book/game) plus soft and ink variants. Widgets read via `context.mediaColors.film` or `context.mediaColors.solidFor(type)`.
- `AppLayoutExtension` — feature flags that gate Popcorn-only polish (floating nav, hero glow, procedural cover placeholders, pill chips, gradient detail hero). All other themes set all flags to `false`.

Shape tokens live in `AppShapes` (chunkier Popcorn radii) and the hero-numeric `AppTypography.displayNumeric()` helper supplies the oversized stat-card number style.

## Key Conventions

- Repository interfaces live in `domain/repositories/` and are prefixed with `I` (e.g. `IMediaItemRepository`)
- All Riverpod providers are hand-written using Riverpod 3.x Notifier/AsyncNotifier classes (`riverpod_generator` is not used)
- Import Material from `package:material_ui/material_ui.dart`, never `package:flutter/material.dart` (deprecated since Flutter 3.50). Its types are distinct from the SDK copy, so a dependency whose public API takes Material types (e.g. `data_table_2`'s `DataRow`/`DataCell`, or `go_router` detecting `MaterialApp`) must be on its `material_ui` release. `MaterialApp` takes `GlobalMaterialLocalizations.delegates` from `material_ui`; the gen-l10n output (`lib/l10n/app_localizations.dart`) still references the deprecated `flutter_localizations` delegates, so it is excluded from analysis and its `localizationsDelegates` list is not used
- Platform checks use `core/utils/platform_utils.dart` — never use `dart:io Platform` directly in presentation layer
- Bulk rip-library writes go through `IRipLibraryRepository.runInTransaction`: every commit to `rip_albums` or `rip_tracks` re-runs the library-wide streams behind the rips screens, each reading every track, so a rescan commits per chunk of albums and quality analysis per album, never per row
- Collection-wide figures (Insights, the dashboard counters) come from aggregate SQL in `InsightsRepositoryImpl`, reloaded 500 ms after the last commit to `media_items`, `loans`, `borrowers` or `rip_albums`; never derive them from `watchAll()`, which reads and decodes every row on each write. The queries mirror the row mappers (case-folded `media_type`, unknown `ownership_status` as owned, string-only genres), and `test/unit/data/insights_repository_test.dart` checks them against the old Dart computation on random collections
- Cover thumbnails in grids and lists pass `coverDecodeWidth` (`presentation/widgets/cover_decode_width.dart`) as `cacheWidth` / `memCacheWidth`, so a 1000 px poster is not held in memory at full size behind a 40 px tile; it is left out only where the image is shown large (item-detail hero, metadata-confirm previews, disambiguation candidates) or the source is already small (TMDB `w92` posters)
- Soft deletes only: set `deleted = 1`, never hard-delete rows; deleted records are included in sync
- Metadata lookup follows a tiered strategy: cache check → barcode type detection → specialist API → UPCitemdb fallback
- Sync uses last-write-wins per-field conflict resolution based on `updated_at` timestamps, with user-facing conflict resolution UI for concurrent edits within a configurable threshold
- Database schema changes require a new migration branch in `AppDatabase._runUpgrade` (runs inside a transaction). Any `addColumn` there must use `_addColumnIfMissing` — the v2/v4/v17 branches create tables from the *current* Dart definition, so later columns may already exist and an unguarded add bricks the upgrade with `duplicate column name`
- Current schema version is 27 with 19 tables: `media_items`, `tags`, `media_item_tags`, `shelves`, `shelf_items`, `barcode_cache`, `sync_log`, `borrowers`, `loans`, `rip_albums`, `rip_tracks`, `batch_sessions`, `batch_queue_items`, `playlists`, `playlist_tracks`, `locations`, `series`, `tmdb_account_sync_items`, `sync_conflicts` (plus the `media_items_fts` FTS5 virtual table)
- Desktop screens use inline `ScreenHeader` widget instead of AppBar; mobile screens keep AppBar for back navigation
- Sections use tonal containers (`surfaceContainerHigh`) with uppercase label headers, not dividers

## External APIs

Users supply their own API keys (stored in secure storage) for TMDB, Discogs, UPCitemdb, TVDB, and Fanart. Google Books, Open Library, MusicBrainz, and TheAudioDB require no keys.

## Metadata Lookup Order

1. Check `barcode_cache` (SQLite) — return if < 7 days old
2. Detect barcode type (EAN-13, UPC-A, ISBN-10/13, IMDb ID)
3. Route by type:
   - IMDb ID (tt*) → TMDB `/find/{external_id}` endpoint
   - ISBN → Google Books → Open Library
   - EAN/UPC → specialist API by type hint (TMDB for film/TV, Discogs for music, MusicBrainz as music fallback)
4. Fallback to UPCitemdb if specialist returns nothing
4b. Enrich with artwork from Fanart and metadata from TheAudioDB where available
5. Cache raw response, map to `MetadataResult` domain entity

## Known Constraints

- macOS runs in the App Sandbox: the FLAC library folder is only readable via a security-scoped bookmark captured when the user picks it with Choose folder… (method channel `com.mymediascanner/secure_bookmarks` in `MainFlutterWindow.swift`, re-armed by `ripLibraryAccessProvider`, which `app.dart` starts; a bookmark that fails is kept, as an unplugged drive makes it fail only until it is back). Typed paths cannot be granted access; spawned child processes do not inherit the grant
- Closures passed to `Isolate.run` must not be created inside `async*` methods or capture `this`/fields — the generator's `_AsyncCompleter` makes the spawn message unsendable and the call fails instantly ("object is unsendable"). Create them in a plain frame capturing only sendable values; note `FlacDecoder.decode` already runs in its own isolate, so never wrap it in another
- `file_picker` pinned to `>=10.3.10 <11.0.0` — v11 has a broken Android Gradle config (missing kotlin-android plugin)
- Android builds need JDK 21 (Gradle 9.5 / AGP 9.3 / Kotlin 2.4). On 17, release lint crashes (`List.removeLast()`); on 25, `camera_android_camerax` fails to compile. Flutter prefers Android Studio's bundled JDK (currently 25) over `JAVA_HOME`, so set `flutter config --jdk-dir=<JDK 21>`. CI and `release-android.yml` use 21
- `android/gradle.properties` keeps `android.builtInKotlin=false` and `android.newDsl=false` (Flutter's own template does too) because `camera_android_camerax`, `file_picker`, `mobile_scanner` and `package_info_plus` still apply the Kotlin Gradle Plugin; the build prints a "migrate to Built-in Kotlin" warning until they move
- Every workflow reads the Flutter version from `.flutter-version`; bump it deliberately, in its own PR
- Code generation is freezed 4 / drift_dev 2.36 / build_runner 2.17 on `sdk: ^3.13.0`. Keep `drift` and `drift_dev` on the same minor version: a newer `drift_dev` emits calls the older runtime lacks (e.g. `$_getPrefetchedDataByColumns`), and neither this nor a language-version break in generated code shows up in `flutter analyze` — only `flutter test` / a build catches it. build_runner 2.17 dropped `--delete-conflicting-outputs`
- iOS deployment target is 15.5 (required by google_mlkit_commons)
- macOS deployment target is 12.0 (required by Flutter 3.50)
- Google ML Kit ships no arm64-**simulator** binary, so Flutter builds the iOS simulator app as x86_64 — which cannot run on Apple-Silicon iOS 26+ simulators. Physical devices (arm64) build and run normally. To run on a simulator, use `scripts/ios_sim.sh`, which temporarily overrides `google_mlkit_text_recognition` with the pure-Dart stub in `tool/mlkit_text_recognition_stub` (cover OCR returns no text on the simulator; barcode scanning is unaffected)
- Google ML Kit text recognition not available on desktop — macOS uses Vision framework via method channel; Windows/Linux desktop OCR is not currently wired (`TesseractOcrService` is a no-op; `flutter_tesseract_ocr` was removed because it had no desktop native implementation and its `SwiftyTesseract` pod lacked an arm64-simulator slice, breaking iOS simulator builds)
- Cover OCR on desktop uses gallery file picker (not camera capture) since `ImagePicker.camera` is unreliable on desktop
- `flutter_zxing` uses native FFI — its barcode detection cannot be unit-tested; requires integration tests
- `camera_desktop` image streaming not available on Windows — uses periodic still-frame capture for barcode detection instead
