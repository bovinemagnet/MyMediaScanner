// Backup + restore UI for the local database.
//
// Author: Paul Snow
// Since: 0.0.0

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/core/utils/platform_utils.dart';
import 'package:mymediascanner/core/utils/system_save_dialog.dart';
import 'package:mymediascanner/data/services/backup_service.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';

final _backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(db: ref.watch(databaseProvider)),
);

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Backups capture the full local database as a single '
              'file. Restoring replaces the current database the next '
              'time the app starts; the replaced database is kept as a '
              'rollback copy.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('backup-create-button'),
              onPressed: _busy ? null : _createBackup,
              icon: const Icon(Icons.save_alt),
              label: const Text('Create backup'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('backup-restore-button'),
              onPressed: _busy ? null : _restoreBackup,
              icon: const Icon(Icons.restore),
              label: const Text('Restore from backup file'),
            ),
            const SizedBox(height: 24),
            if (_busy) const LinearProgressIndicator(),
            if (_statusMessage != null && !_busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _statusMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: accentTextColour(context),
                  ),
                ),
              ),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _createBackup() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
      _errorMessage = null;
    });
    try {
      if (PlatformCapability.isMobile) {
        final backup = await ref.read(_backupServiceProvider).readBackup();
        final saved = await saveWithSystemDialog(backup.name, backup.bytes);
        if (saved && mounted) {
          setState(() => _statusMessage = 'Backup saved.');
        }
        return;
      }
      final destination = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Choose backup destination folder',
      );
      if (destination == null) return;
      final path = await ref
          .read(_backupServiceProvider)
          .createBackup(destination);
      if (mounted) setState(() => _statusMessage = 'Backup saved at $path');
    } catch (e) {
      if (mounted) setState(() => _errorMessage = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace database?'),
        content: const Text(
          'Restoring replaces your current local data the next time '
          'the app starts (the replaced database is kept as a rollback '
          'copy). If you may want it back, make a backup of it '
          'first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
      _errorMessage = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose backup `.db` file',
      );
      final path = result?.files.single.path;
      if (path == null) return;
      await ref.read(_backupServiceProvider).stageRestore(path);
      if (mounted) {
        setState(() => _statusMessage =
            'Backup checked and ready. Restart the app to finish '
            'restoring — your current data is replaced at the next start.');
      }
    } catch (e) {
      if (mounted) setState(() => _errorMessage = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
