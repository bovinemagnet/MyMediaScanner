import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/domain/entities/sync_conflict.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:mymediascanner/presentation/providers/connection_health_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';
import 'package:mymediascanner/presentation/widgets/sync_badge.dart';

void main() {
  group('SyncBadge', () {
    testWidgets('renders nothing when sync not configured', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncRepositoryProvider.overrideWithValue(null),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SyncBadge()),
          ),
        ),
      );

      // SizedBox.shrink — should find no Container decorations
      expect(find.byType(SyncBadge), findsOneWidget);
      expect(find.byType(Tooltip), findsNothing);
    });

    // A mark of its own for each state, so that none is told by colour alone.
    for (final (name, status, health, icon) in [
      ('synced', const SyncStatus(pendingCount: 0),
          ConnectionHealth.connected, Icons.check_circle),
      ('pending', const SyncStatus(pendingCount: 3),
          ConnectionHealth.connected, Icons.schedule),
      ('in conflict', const SyncStatus(pendingCount: 3, conflictCount: 1),
          ConnectionHealth.connected, Icons.sync_problem),
      ('failed', const SyncStatus(pendingCount: 0, error: 'Refused'),
          ConnectionHealth.connected, Icons.error),
      ('offline', const SyncStatus(pendingCount: 0),
          ConnectionHealth.disconnected, Icons.cloud_off),
    ]) {
      testWidgets('shows its own icon when $name', (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              syncRepositoryProvider.overrideWithValue(_FakeRepo()),
              syncStatusProvider.overrideWith((ref) => Stream.value(status)),
              connectionHealthProvider
                  .overrideWith(() => _FakeHealthNotifier(health)),
            ],
            child: const MaterialApp(home: Scaffold(body: SyncBadge())),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(icon), findsOneWidget);
        expect(find.byType(Tooltip), findsOneWidget);
      });
    }

    testWidgets('shows sync icon when syncing', (tester) async {
      final statusController = StreamController<SyncStatus>.broadcast();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncRepositoryProvider.overrideWithValue(_FakeRepo()),
            syncStatusProvider.overrideWith(
              (ref) => statusController.stream,
            ),
            connectionHealthProvider.overrideWith(
              () => _FakeHealthNotifier(),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SyncBadge()),
          ),
        ),
      );

      statusController.add(const SyncStatus(
        pendingCount: 0,
        isSyncing: true,
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.sync), findsOneWidget);

      await statusController.close();
    });
  });
}

class _FakeHealthNotifier extends ConnectionHealthNotifier {
  _FakeHealthNotifier([this.health = ConnectionHealth.connected]);

  final ConnectionHealth health;

  @override
  ConnectionHealth build() => health;
}

class _FakeRepo implements ISyncRepository {
  @override
  Stream<SyncStatus> watchSyncStatus() => const Stream.empty();
  @override
  Stream<SyncProgress> watchSyncProgress() => const Stream.empty();
  @override
  Future<void> pushChanges() async {}
  @override
  Future<void> pullChanges() async {}
  @override
  Future<bool> testConnection() async => true;
  @override
  Future<void> resetLocalDatabase() async {}
  @override
  Future<List<SyncConflict>> getConflicts() async => [];
  @override
  Future<void> resolveConflicts(List<SyncConflict> resolutions) async {}
  @override
  Future<List<SyncLogEntry>> getSyncHistory({
    int limit = 50,
    int offset = 0,
  }) async =>
      [];
  @override
  Future<void> purgeSyncHistory(int olderThanEpochMs) async {}
  @override
  Future<void> clearSyncHistory() async {}
}
