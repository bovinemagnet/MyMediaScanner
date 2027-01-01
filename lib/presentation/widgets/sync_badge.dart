import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/app/theme/app_media_colors.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/presentation/providers/connection_health_provider.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';

/// A compact badge showing the current sync state:
///
/// - Green tick: connected and idle
/// - Sync arrows: active sync in progress
/// - Amber clock: pending changes waiting to sync
/// - Orange arrows with a "!": conflicts to resolve
/// - Red "!" or crossed-out cloud: error, or disconnected
///
/// Each state has its own icon, as colour alone is easy to miss. Includes a tooltip with a summary. Only renders when sync is configured.
class SyncBadge extends ConsumerWidget {
  const SyncBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncRepo = ref.watch(syncRepositoryProvider);

    // Only show when sync is configured
    if (syncRepo == null) return const SizedBox.shrink();

    final health = ref.watch(connectionHealthProvider);
    final statusAsync = ref.watch(syncStatusProvider);

    final colors = Theme.of(context).colorScheme;

    return statusAsync.when(
      loading: () => _buildIcon(
          context, Icons.more_horiz, colors.onSurfaceVariant, 'Checking...'),
      error: (e, _) =>
          _buildIcon(context, Icons.error, colors.error, 'Error: $e'),
      data: (status) {
        if (status.isSyncing) {
          return _buildIcon(
              context, Icons.sync, accentTextColour(context), 'Syncing...');
        }

        if (status.error != null) {
          return _buildIcon(
              context, Icons.error, colors.error, 'Error: ${status.error}');
        }

        if (status.conflictCount > 0) {
          return _buildIcon(
            context,
            Icons.sync_problem,
            Colors.orange,
            '${status.conflictCount} conflict(s)',
          );
        }

        if (status.pendingCount > 0) {
          return _buildIcon(
            context,
            Icons.schedule,
            Colors.amber,
            '${status.pendingCount} pending',
          );
        }

        if (health == ConnectionHealth.disconnected ||
            health == ConnectionHealth.timeout) {
          return _buildIcon(
              context, Icons.cloud_off, colors.error, 'Disconnected');
        }

        return _buildIcon(context, Icons.check_circle,
            context.mediaColors.book, 'Connected & synced');
      },
    );
  }

  Widget _buildIcon(
    BuildContext context,
    IconData icon,
    Color colour,
    String tooltip,
  ) {
    return Tooltip(
      message: tooltip,
      child: Icon(icon, size: 16, color: statusTextColour(context, colour)),
    );
  }
}
