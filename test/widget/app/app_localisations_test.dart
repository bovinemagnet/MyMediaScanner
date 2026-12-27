import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/app/app.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/l10n/app_localizations.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the app loads its own strings and the translated Material ones',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        apiKeysProvider.overrideWith(_NoApiKeys.new),
        postgresConfigProvider.overrideWith(_NoPostgresConfig.new),
      ],
      child: const App(),
    ));
    await tester.pump();

    final context = rootScaffoldMessengerKey.currentContext!;
    expect(AppLocalizations.of(context).appTitle, 'MyMediaScanner');
    // Without material_ui's own delegate this is the built-in English-only
    // DefaultMaterialLocalizations.
    expect(MaterialLocalizations.of(context), isA<GlobalMaterialLocalizations>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  });
}

class _NoApiKeys extends ApiKeysNotifier {
  @override
  Future<Map<String, String?>> build() async => {};
}

class _NoPostgresConfig extends PostgresConfigNotifier {
  @override
  Future<PostgresConfig?> build() async => null;
}
