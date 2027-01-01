/// Coloured labels and status marks can be read in every theme.
///
/// The Rips screen has its own test, `rips/rip_status_text_test.dart`.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/domain/entities/borrower.dart';
import 'package:mymediascanner/domain/entities/import_row.dart';
import 'package:mymediascanner/domain/entities/import_source.dart';
import 'package:mymediascanner/domain/entities/loan.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/metadata_candidate.dart';
import 'package:mymediascanner/domain/entities/metadata_result.dart';
import 'package:mymediascanner/domain/entities/recommendation.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/entities/rip_track.dart';
import 'package:mymediascanner/domain/entities/sync_conflict.dart';
import 'package:mymediascanner/domain/repositories/i_borrower_repository.dart';
import 'package:mymediascanner/domain/repositories/i_loan_repository.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:mymediascanner/domain/repositories/i_tag_repository.dart';
import 'package:mymediascanner/presentation/providers/batch_analysis_provider.dart';
import 'package:mymediascanner/presentation/providers/batch_editor_provider.dart';
import 'package:mymediascanner/presentation/providers/batch_history_provider.dart';
import 'package:mymediascanner/presentation/providers/connection_health_provider.dart';
import 'package:mymediascanner/presentation/providers/import_provider.dart';
import 'package:mymediascanner/presentation/providers/metadata_provider.dart';
import 'package:mymediascanner/presentation/providers/recommendations_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';
import 'package:mymediascanner/presentation/screens/batch/batch_history_screen.dart';
import 'package:mymediascanner/presentation/screens/batch/batch_placeholder_screen.dart';
import 'package:mymediascanner/presentation/screens/borrowers/borrower_detail_screen.dart';
import 'package:mymediascanner/presentation/screens/borrowers/borrowers_screen.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/media_item_card.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/media_type_pie_chart.dart';
import 'package:mymediascanner/presentation/screens/dashboard/widgets/recommendations_section.dart';
import 'package:mymediascanner/presentation/screens/disambiguation/widgets/candidate_card.dart';
import 'package:mymediascanner/presentation/screens/import/import_screen.dart';
import 'package:mymediascanner/presentation/screens/item_detail/item_detail_screen.dart';
import 'package:mymediascanner/presentation/screens/item_detail/widgets/current_value_section.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/batch_analysis_panel.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/quality_widgets.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/speed_control_popup.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/postgres_config_form.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/sync_conflict_dialog.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/sync_log_viewer.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/sync_status_tile.dart';
import 'package:mymediascanner/presentation/screens/wishlist_suggestions/wishlist_suggestions_screen.dart';
import 'package:mymediascanner/presentation/widgets/ocr_confidence_indicator.dart';
import 'package:mymediascanner/presentation/widgets/sync_badge.dart';

import '../helpers/app_fonts.dart';
import '../helpers/app_themes.dart';
import '../helpers/contrast.dart';

class _MockSync extends Mock implements ISyncRepository {}

class _MockItems extends Mock implements IMediaItemRepository {}

class _MockLoans extends Mock implements ILoanRepository {}

class _MockBorrowers extends Mock implements IBorrowerRepository {}

class _MockRips extends Mock implements IRipLibraryRepository {}

class _MockTags extends Mock implements ITagRepository {}

class _Health extends ConnectionHealthNotifier {
  _Health(this.health);

  final ConnectionHealth health;

  @override
  ConnectionHealth build() => health;
}

class _NoConfig extends PostgresConfigNotifier {
  @override
  Future<PostgresConfig?> build() async => null;
}

class _History extends BatchHistoryNotifier {
  @override
  Future<List<BatchSessionSummary>> build() async => [
        for (final status in ['completed', 'discarded'])
          BatchSessionSummary(
            id: status,
            createdAt: DateTime(2026, 12, 31, 10),
            status: status,
            itemCount: BatchItemStatus.values.length,
            savedCount: 1,
            items: _batchItems,
          ),
      ];

  @override
  bool get hasMore => false;
}

class _Editor extends BatchEditorNotifier {
  @override
  Future<BatchEditorState> build() async => BatchEditorState(
        items: [
          for (final item in _batchItems)
            // Saved rows are dimmed on purpose: nothing can be done to them.
            if (item.status != BatchItemStatus.saved) item,
        ],
      );
}

class _Import extends ImportNotifier {
  @override
  ImportState build() => ImportState(
        phase: ImportPhase.ready,
        rows: [
          for (final status in ImportRowStatus.values)
            ImportRow(
              sourceRowId: status.name,
              source: ImportSource.goodreads,
              mediaType: MediaType.book,
              rawTitle: 'Title ${status.name}',
              status: status,
              enriched: status == ImportRowStatus.enriched
                  ? const MetadataResult(
                      barcode: '1', barcodeType: 'ean13', title: 'Found title')
                  : null,
              errorMessage:
                  status == ImportRowStatus.error ? 'Lookup failed' : null,
            ),
        ],
      );
}

class _Analysis extends BatchAnalysisNotifier {
  @override
  BatchAnalysisState build() => const BatchAnalysisState(
        status: BatchStatus.running,
        albumStatuses: {
          'done': AlbumAnalysisStatus.done,
          'error': AlbumAnalysisStatus.error,
        },
      );
}

final _batchItems = [
  for (final status in BatchItemStatus.values)
    BatchItem(
      id: status.name,
      barcode: '501234567890${status.index}',
      barcodeType: 'ean13',
      status: status,
      scannedAt: DateTime(2026),
    ),
];

const _item = MediaItem(
  id: 'item-1',
  barcode: '1',
  barcodeType: 'ean13',
  mediaType: MediaType.music,
  title: 'Album',
  extraMetadata: {
    'track_listing': ['a', 'b', 'c', 'd', 'e'],
  },
  dateAdded: 0,
  dateScanned: 0,
  updatedAt: 0,
);

RipAlbum _ripAlbum(int tracks) => RipAlbum(
      id: 'rip-1',
      libraryPath: 'Artist/Album',
      trackCount: tracks,
      totalSizeBytes: 1,
      lastScannedAt: 1,
      updatedAt: 1,
    );

RipTrack _ripTrack(int number, String? status, {int clicks = 0}) => RipTrack(
      id: 'track-$number',
      ripAlbumId: 'rip-1',
      trackNumber: number,
      filePath: '/$number.flac',
      fileSizeBytes: 1,
      updatedAt: 0,
      accurateRipStatus: status,
      clickCount: clicks,
      qualityCheckedAt: status == null ? null : 1,
    );

final _ripTracks = [
  _ripTrack(1, 'verified'),
  _ripTrack(2, 'mismatch'),
  _ripTrack(3, 'not_found', clicks: 2),
  _ripTrack(4, 'not_found'),
  _ripTrack(5, null),
];

Loan _loan({required bool overdue}) => Loan(
      id: 'loan-1',
      mediaItemId: 'item-1234567890',
      borrowerId: 'b1',
      lentAt: 0,
      dueAt: overdue
          ? DateTime.now()
              .subtract(const Duration(days: 3, hours: 1))
              .millisecondsSinceEpoch
          : null,
      updatedAt: 0,
    );

List<Override> _lending() {
  final loans = _MockLoans();
  final borrowers = _MockBorrowers();
  const borrower = Borrower(id: 'b1', name: 'Alice', updatedAt: 0);
  final overdue = [_loan(overdue: true)];
  when(loans.watchActiveLoans).thenAnswer((_) => Stream.value(overdue));
  when(loans.watchOverdueLoans).thenAnswer((_) => Stream.value(overdue));
  when(loans.watchAll).thenAnswer((_) => Stream.value(overdue));
  when(() => loans.watchLoansForBorrower(any()))
      .thenAnswer((_) => Stream.value(overdue));
  when(() => loans.watchActiveLoanForItem(any()))
      .thenAnswer((_) => Stream.value(overdue.single));
  when(() => loans.watchLoansForItem(any()))
      .thenAnswer((_) => Stream.value(overdue));
  when(borrowers.watchAll).thenAnswer((_) => Stream.value([borrower]));
  when(() => borrowers.getById(any())).thenAnswer((_) async => borrower);
  return [
    loanRepositoryProvider.overrideWithValue(loans),
    borrowerRepositoryProvider.overrideWithValue(borrowers),
  ];
}

List<Override> _itemDetail({required int rippedTracks}) {
  final rips = _MockRips();
  final tags = _MockTags();
  when(() => rips.watchByMediaItemId(any()))
      .thenAnswer((_) => Stream.value(_ripAlbum(rippedTracks)));
  when(tags.watchAll).thenAnswer((_) => Stream.value([]));
  when(() => tags.getTagIdsForMediaItem(any())).thenAnswer((_) async => []);
  return [
    ..._lending(),
    mediaItemRepositoryProvider.overrideWithValue(_MockItems()),
    ripLibraryRepositoryProvider.overrideWithValue(rips),
    tagRepositoryProvider.overrideWithValue(tags),
    mediaItemProvider(_item.id).overrideWith((_) async => _item),
    ripTracksProvider.overrideWith((ref, id) async => _ripTracks),
  ];
}

List<Override> _sync(
  SyncStatus status, [
  ConnectionHealth health = ConnectionHealth.connected,
]) =>
    [
      syncRepositoryProvider.overrideWithValue(_MockSync()),
      syncStatusProvider.overrideWith((ref) => Stream.value(status)),
      syncProgressProvider.overrideWith((ref) => Stream.value(SyncProgress.idle)),
      connectionHealthProvider.overrideWith(() => _Health(health)),
    ];

Finder _dot(Type within) => find.descendant(
      of: find.byType(within),
      matching: find.byWidgetPredicate((widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).shape == BoxShape.circle &&
          (widget.decoration as BoxDecoration).color != null),
    );

/// A label inside the row of [title].
Finder _inRow(String title, String label) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
      matching: find.text(label),
    );

/// Shows [home] in each theme and fails with everything in [text] under 4.5,
/// and everything in [icons] and [dots] under 3.
void _readable(
  String description, {
  required Widget Function() home,
  List<Override> Function()? overrides,
  Map<String, Finder> text = const {},
  Map<String, Finder> icons = const {},
  Map<String, Finder> dots = const {},
  Future<void> Function(WidgetTester tester)? open,
  Size size = const Size(1200, 1800),
  TargetPlatform platform = TargetPlatform.macOS,
}) {
  testWidgets(description, (tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final faint = <String>[];
    for (final MapEntry(key: name, value: theme) in appThemes.entries) {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: overrides?.call() ?? const [],
        child: MaterialApp(theme: theme, home: home()),
      ));
      // Not pumpAndSettle, as some of these show a progress indicator.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await open?.call(tester);

      void check(Map<String, Finder> parts, double minimum,
          double Function(WidgetTester, Finder) measure) {
        for (final MapEntry(key: part, value: finder) in parts.entries) {
          final measured = measure(tester, finder);
          if (measured < minimum) {
            faint.add('$name: $part ${measured.toStringAsFixed(2)}');
          }
        }
      }

      check(text, 4.5, paintedContrast);
      check(icons, 3, paintedContrast);
      check(dots, 3, fillContrast);
    }
    expect(faint, isEmpty);
  }, variant: TargetPlatformVariant.only(platform));
}

void main() {
  setUpAll(loadAppFonts);

  _readable(
    'sync log',
    home: () => const SyncLogViewer(),
    overrides: () => [
      syncRepositoryProvider.overrideWithValue(null),
      syncHistoryProvider(0).overrideWith((ref) async => [
            for (final (id, synced, error) in [
              ('synced', true, null),
              ('pending', false, null),
              ('error', false, 'Connection refused'),
            ])
              SyncLogEntry(
                id: id,
                entityType: id,
                entityId: id,
                operation: 'upsert',
                createdAt: 0,
                synced: synced,
                errorMessage: error,
                direction: 'push',
              ),
          ]),
    ],
    open: (tester) async {
      await tester.tap(find.text('upsert — error'));
      await tester.pumpAndSettle();
    },
    text: {
      'Synced': find.text('Synced'),
      'Pending': find.text('Pending'),
      'Error': find.text('Error'),
      'error message': find.text('Connection refused'),
    },
  );

  for (final (health, name) in [
    (ConnectionHealth.connected, 'connected'),
    (ConnectionHealth.timeout, 'timed out'),
    (ConnectionHealth.disconnected, 'disconnected'),
    (ConnectionHealth.unconfigured, 'not set up'),
  ]) {
    _readable(
      'sync status when $name',
      home: () => const Scaffold(body: SyncStatusTile()),
      overrides: () => _sync(const SyncStatus(pendingCount: 1), health),
      icons: {'cloud': find.byIcon(Icons.cloud_done)},
      dots: {'health dot': _dot(SyncStatusTile)},
    );
  }

  _readable(
    'sync status when failed',
    home: () => const Scaffold(body: SyncStatusTile()),
    overrides: () => _sync(
      const SyncStatus(pendingCount: 1, error: 'No route to host'),
    ),
    icons: {'error icon': find.byIcon(Icons.error)},
    text: {'error message': find.text('No route to host')},
  );

  for (final (status, name) in [
    (const SyncStatus(pendingCount: 0), 'synced'),
    (const SyncStatus(pendingCount: 1), 'pending'),
    (const SyncStatus(pendingCount: 1, conflictCount: 1), 'conflict'),
    (const SyncStatus(pendingCount: 0, error: 'x'), 'error'),
  ]) {
    _readable(
      'sync badge when $name',
      home: () => const Scaffold(body: SyncBadge()),
      overrides: () => _sync(status),
      icons: {'icon': find.byType(Icon)},
    );
  }

  for (final (works, message) in [
    (true, 'Connection successful!'),
    (false, 'Connection failed'),
  ]) {
    _readable(
      'connection test: $message',
      home: () => const PostgresConfigForm(),
      overrides: () {
        final sync = _MockSync();
        when(sync.testConnection).thenAnswer((_) async => works);
        return [
          postgresConfigProvider.overrideWith(_NoConfig.new),
          syncRepositoryProvider.overrideWithValue(sync),
          syncStatusProvider.overrideWith(
              (ref) => Stream.value(const SyncStatus(pendingCount: 0))),
        ];
      },
      open: (tester) async {
        await tester.tap(find.text('Test Connection'));
        await tester.pump();
        await tester.pump();
      },
      text: {message: find.text(message)},
    );
  }

  _readable(
    'sync conflicts',
    home: () => const Scaffold(
      body: SyncConflictDialog(conflicts: [
        SyncConflict(
          entityType: 'media_item',
          entityId: 'item-1',
          fieldName: 'title',
          localValue: 'Here',
          remoteValue: 'There',
          localUpdatedAt: 1,
          remoteUpdatedAt: 2,
        ),
      ]),
    ),
    text: {'Local': find.text('Local'), 'Remote': find.text('Remote')},
    icons: {'warning': find.byIcon(Icons.warning_amber)},
  );

  for (final confidence in [0.9, 0.6, 0.2]) {
    _readable(
      'cover text recognised with confidence $confidence',
      home: () => Scaffold(
        body: Column(
          children: [OcrConfidenceIndicator(confidence: confidence)],
        ),
      ),
      text: {
        'heading': find.textContaining('Text recognised'),
        'advice': find.textContaining('confidence —'),
      },
      icons: {'icon': find.byType(Icon)},
    );
  }

  _readable(
    'batch history',
    home: () => const BatchHistoryScreen(),
    overrides: () => [batchHistoryProvider.overrideWith(_History.new)],
    open: (tester) async {
      await tester.tap(find.text('COMPLETED'));
      await tester.pumpAndSettle();
    },
    text: {
      for (final label in [
        'COMPLETED',
        'DISCARDED',
        'CONFIRMED',
        'CONFLICT',
        'NOTFOUND',
        'DUPLICATE',
        'SAVED',
      ])
        label: find.text(label),
    },
    icons: {
      'completed': find.byIcon(Icons.check_circle),
      'discarded': find.byIcon(Icons.cancel),
      'saved tick': find.byIcon(Icons.check),
    },
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    final desktop = platform == TargetPlatform.macOS;
    _readable(
      'batch editor on ${desktop ? 'desktop' : 'a phone'}',
      home: () => const BatchPlaceholderScreen(),
      overrides: () => [batchEditorProvider.overrideWith(_Editor.new)],
      size: desktop ? const Size(1400, 1000) : const Size(420, 1400),
      platform: platform,
      text: {
        for (final label in [
          'CONFIRMED',
          'REVIEW',
          'NOT FOUND',
          'DUPLICATE',
          if (desktop) ...['CONFLICT', 'RESOLVE', 'SAVE', 'KEEP'],
        ])
          label: find.text(label),
      },
      icons: {
        'auto matches': find.byIcon(Icons.check_circle),
        'needs review': find.byIcon(Icons.warning),
        'conflict mark': find.byIcon(Icons.priority_high),
        if (!desktop) ...{
          'resolve': find.byIcon(Icons.edit),
          'save': find.byIcon(Icons.check),
          'keep': find.byIcon(Icons.check_circle_outline),
        },
      },
    );
  }

  _readable(
    'import review',
    home: () => const ImportScreen(),
    overrides: () => [importNotifierProvider.overrideWith(_Import.new)],
    text: {
      for (final label in ['1 accepted', '1 not found', '1 duplicates'])
        label: find.text(label),
      'Found': _inRow('Found title', 'Found'),
      'Not found': _inRow('Title notFound', 'Not found'),
      'Already in collection': find.text('Already in collection'),
      'Pending': find.text('Pending'),
      'Error': find.text('Error'),
      'error message': find.text('Lookup failed'),
    },
  );

  for (final (tracks, status, icon) in [
    (5, 'Ripped (5/5 tracks)', Icons.check_circle),
    (2, 'Partially ripped (2/5 tracks)', Icons.warning_amber),
  ]) {
    _readable(
      'item detail: $status',
      home: () => const ItemDetailScreen(itemId: 'item-1'),
      overrides: () => _itemDetail(rippedTracks: tracks),
      size: const Size(900, 3000),
      icons: {
        'rip status': find.descendant(
          of: find.ancestor(of: find.text(status), matching: find.byType(Card)),
          matching: find.byIcon(icon),
        ),
        for (var track = 0; track < _ripTracks.length; track++)
          'track ${track + 1}': find
              .descendant(
                of: find.byType(ExpansionTile).at(track),
                matching: find.byType(Icon),
              )
              .first,
      },
      text: {'overdue': find.textContaining('OVERDUE')},
    );
  }

  for (final (value, change) in [(15.0, 'gain'), (5.0, 'loss')]) {
    _readable(
      'current value: $change',
      home: () => Scaffold(
        body: CurrentValueSection(
          item: _item.copyWith(
              pricePaid: 10, currentValue: value, currentValueAsOf: 1),
        ),
      ),
      overrides: () => [discogsApiProvider.overrideWithValue(null)],
      text: {change: find.byKey(const Key('value-delta-badge'))},
      icons: {
        'arrow': find.byIcon(
            change == 'gain' ? Icons.trending_up : Icons.trending_down),
      },
    );
  }

  _readable(
    'borrowers',
    home: () => const BorrowersScreen(),
    overrides: _lending,
    text: {
      'active': find.text('1 active'),
      'overdue': find.textContaining('OVERDUE'),
    },
  );

  _readable(
    'one borrower',
    home: () => const BorrowerDetailScreen(borrowerId: 'b1'),
    overrides: _lending,
    text: {
      'overdue badge': find.textContaining('OVERDUE ('),
      'overdue count label': find.text('Overdue'),
    },
  );

  _readable(
    'search result',
    home: () => Scaffold(
      body: CandidateCard(
        candidate: const MetadataCandidate(
          sourceApi: 'discogs',
          sourceId: '1',
          title: 'Title',
          status: 'Official',
        ),
        onTap: () {},
      ),
    ),
    text: {'source': find.text('discogs'), 'status': find.text('Official')},
  );

  const reasons = [RecommendationReason(label: 'Highly rated', weight: 1)];
  _readable(
    'recommendations',
    home: () => const Scaffold(body: RecommendationsSection()),
    overrides: () => [
      topRecommendationsProvider.overrideWithValue(const AsyncValue.data([
        Recommendation(item: _item, score: 0.8, reasons: reasons),
      ])),
    ],
    text: {'reason': find.text('Highly rated')},
  );

  _readable(
    'wishlist suggestions',
    home: () => const WishlistSuggestionsScreen(),
    overrides: () => [
      wishlistSuggestionsProvider.overrideWith((ref) async => const [
            WishlistSuggestion(
              externalId: '1',
              mediaType: MediaType.film,
              title: 'Title',
              source: 'tmdb',
              score: 0.8,
              reasons: reasons,
            ),
          ]),
    ],
    text: {'reason': find.text('Highly rated')},
  );

  _readable(
    'collection cards',
    home: () => Scaffold(
      body: GridView.count(
        crossAxisCount: 4,
        childAspectRatio: 0.6,
        children: [
          for (final type in MediaType.values)
            MediaItemCard(
              item: _item.copyWith(mediaType: type),
              onTap: () {},
              isLent: type == MediaType.film,
              isRipped: type == MediaType.music,
            ),
        ],
      ),
    ),
    text: {
      for (final type in MediaType.values) type.label: find.text(type.label),
      'Lent': find.text('Lent'),
    },
    icons: {'rip mark': find.byIcon(Icons.album)},
  );

  testWidgets('media type chart', (tester) async {
    final faint = <String>[];
    for (final MapEntry(key: name, value: theme) in appThemes.entries) {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: MediaTypePieChart(
            byMediaType: {for (final type in MediaType.values) type: 1},
            totalItems: MediaType.values.length,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // The chart draws its own text, so there is no Text widget to measure.
      final chart = tester.widget<PieChart>(find.byType(PieChart));
      for (final (i, section) in chart.data.sections.indexed) {
        final measured = contrast(section.titleStyle!.color!, section.color);
        if (measured < 4.5) {
          faint.add('$name: slice $i ${measured.toStringAsFixed(2)}');
        }
      }
    }
    expect(faint, isEmpty);
  });

  _readable(
    'track quality marks',
    home: () => Scaffold(
      body: Column(
        children: [for (final track in _ripTracks) QualityIcon(track: track)],
      ),
    ),
    icons: {
      for (var track = 0; track < _ripTracks.length; track++)
        'track ${track + 1}': find.byType(Icon).at(track),
    },
  );

  _readable(
    'batch analysis',
    home: () => const Scaffold(body: BatchAnalysisPanel()),
    overrides: () => [
      batchAnalysisProvider.overrideWith(_Analysis.new),
      allRipAlbumsProvider.overrideWith((ref) => Stream.value([])),
    ],
    icons: {
      'done': find.byIcon(Icons.check_circle),
      'error': find.byIcon(Icons.error_outline),
    },
  );

  _readable(
    'playback speed',
    home: () => const Scaffold(body: Center(child: SpeedControlPopup())),
    text: {'selected speed': find.text('1.0×')},
  );
}
