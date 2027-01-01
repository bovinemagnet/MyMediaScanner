/// The messages shown when a sync or an export fails can be read in every
/// theme.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/app/theme/app_theme.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:mymediascanner/domain/usecases/export_collection_usecase.dart';
import 'package:mymediascanner/presentation/providers/connection_health_provider.dart';
import 'package:mymediascanner/presentation/providers/insights_export_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/export_action_bar.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/sync_status_tile.dart';

import '../helpers/contrast.dart';

class _MockSyncRepository extends Mock implements ISyncRepository {}

class _Connected extends ConnectionHealthNotifier {
  @override
  ConnectionHealth build() => ConnectionHealth.connected;
}

class _FailingSync extends SyncTriggerNotifier {
  @override
  Future<SyncSummary> triggerSync() async =>
      const SyncSummary(error: 'no route');
}

class _FailingExport extends ExportNotifier {
  @override
  Future<ExportState> export(ExportFormat format) async =>
      const ExportState(status: ExportStatus.error, error: 'disk full');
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

void main() {
  for (final MapEntry(key: name, value: theme) in _themes.entries) {
    testWidgets('$name: a failed sync', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          syncRepositoryProvider.overrideWithValue(_MockSyncRepository()),
          syncStatusProvider.overrideWith((ref) => Stream.value(
              const SyncStatus(pendingCount: 0, isSyncing: false))),
          syncProgressProvider.overrideWith((ref) => const Stream.empty()),
          connectionHealthProvider.overrideWith(_Connected.new),
          syncTriggerProvider.overrideWith(_FailingSync.new),
        ],
        child: MaterialApp(
          theme: theme,
          home: const Scaffold(body: SyncStatusTile()),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sync now'));
      await tester.pumpAndSettle();

      expect(paintedContrast(tester, find.text('Sync failed: no route')),
          greaterThanOrEqualTo(4.5));
    });

    testWidgets('$name: a failed export', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [insightsExportProvider.overrideWith(_FailingExport.new)],
        child: MaterialApp(
          theme: theme,
          home: const Scaffold(body: ExportActionBar()),
        ),
      ));
      await tester.tap(find.text('Export CSV'));
      await tester.pumpAndSettle();

      expect(paintedContrast(tester, find.text('Export failed: disk full')),
          greaterThanOrEqualTo(4.5));
    });
  }
}
