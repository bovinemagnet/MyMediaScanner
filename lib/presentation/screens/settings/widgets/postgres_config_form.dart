import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mymediascanner/app/theme/app_media_colors.dart';
import 'package:mymediascanner/app/theme/readable_colours.dart';
import 'package:mymediascanner/core/constants/app_constants.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';
import 'package:mymediascanner/presentation/widgets/loading_indicator.dart';

class PostgresConfigForm extends ConsumerStatefulWidget {
  const PostgresConfigForm({super.key});

  @override
  ConsumerState<PostgresConfigForm> createState() => _PostgresConfigFormState();
}

class _PostgresConfigFormState extends ConsumerState<PostgresConfigForm> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _dbController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _requireTls = true;
  bool _verifyCertificate = true;
  bool _testing = false;
  String? _testResult;

  /// True once the async secure-storage read has resolved and we have
  /// populated the controllers. Saves and tests stay disabled until
  /// then so a user clicking through a still-loading form can't blank
  /// out a real stored password.
  bool _seeded = false;

  void _seedFrom(PostgresConfig? config) {
    if (config != null) {
      _hostController.text = config.host;
      _portController.text = config.port.toString();
      _dbController.text = config.database;
      _userController.text = config.username;
      _passController.text = config.password;
      _requireTls = config.requireTls;
      _verifyCertificate = config.verifyCertificate;
    }
    _seeded = true;
  }

  Future<void> _save() async {
    final config = PostgresConfig(
      host: _hostController.text.trim(),
      port: int.tryParse(_portController.text) ??
          AppConstants.defaultPostgresPort,
      database: _dbController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text,
      requireTls: _requireTls,
      verifyCertificate: _verifyCertificate,
    );
    await ref.read(postgresConfigProvider.notifier).save(config);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Configuration saved')),
      );
    }
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });

    final syncRepo = ref.read(syncRepositoryProvider);
    if (syncRepo == null) {
      setState(() {
        _testing = false;
        _testResult = 'Save configuration first';
      });
      return;
    }

    final success = await syncRepo.testConnection();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = success ? 'Connection successful!' : 'Connection failed';
    });
  }

  Future<void> _remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove sync configuration?'),
        content: const Text(
          'The server details and password will be deleted from this device, '
          'and it will stop syncing. Your collection here and the data on '
          'the server are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(postgresConfigProvider.notifier).clear();
    } on Exception catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text("Couldn't remove the configuration: $e")),
      );
      return;
    }
    messenger.showSnackBar(
      const SnackBar(content: Text('Configuration removed')),
    );
    if (!mounted) return;
    // Save would store whatever is left in the form again.
    setState(() {
      for (final controller in [
        _hostController,
        _portController,
        _dbController,
        _userController,
        _passController,
      ]) {
        controller.clear();
      }
      _requireTls = true;
      _verifyCertificate = true;
      _testResult = null;
    });
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _dbController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final configAsync = ref.watch(postgresConfigProvider);
    final syncing = ref.watch(syncStatusProvider).value?.isSyncing ?? false;

    if (!_seeded) {
      configAsync.whenData(_seedFrom);
    }

    if (configAsync.isLoading && !_seeded) {
      return Scaffold(
        appBar: AppBar(title: const Text('PostgreSQL Configuration')),
        body: const LoadingIndicator(),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('PostgreSQL Configuration')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _hostController,
              decoration: const InputDecoration(labelText: 'Host'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _portController,
              decoration: const InputDecoration(labelText: 'Port'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _dbController,
              decoration: const InputDecoration(labelText: 'Database'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _userController,
              decoration: const InputDecoration(labelText: 'Username'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passController,
              decoration: const InputDecoration(labelText: 'Password'),
              obscureText: true,
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Require TLS'),
              subtitle: const Text(
                'Recommended — without TLS the password and your data '
                'cross the network unencrypted',
              ),
              value: _requireTls,
              onChanged: (v) => setState(() => _requireTls = v),
            ),
            SwitchListTile(
              title: const Text('Verify server certificate'),
              subtitle: const Text(
                'Switch off only for self-signed certificates',
              ),
              value: _verifyCertificate,
              onChanged: _requireTls
                  ? (v) => setState(() => _verifyCertificate = v)
                  : null,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _save,
                    child: const Text('Save'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _testing ? null : _testConnection,
                    child: _testing
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Test Connection'),
                  ),
                ),
              ],
            ),
            if (_testResult != null) ...[
              const SizedBox(height: 12),
              Text(
                _testResult!,
                style: TextStyle(
                  color: statusTextColour(
                    context,
                    _testResult!.contains('successful')
                        ? context.mediaColors.book
                        : Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ],
            if (configAsync.value != null) ...[
              const SizedBox(height: 24),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: _testing || syncing ? null : _remove,
                child: const Text('Remove configuration'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
