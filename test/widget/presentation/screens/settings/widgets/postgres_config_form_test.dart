/// Widget tests for removing the stored configuration from
/// [PostgresConfigForm].
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/data/remote/sync/postgres_sync_client.dart';
import 'package:mymediascanner/domain/repositories/i_sync_repository.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:mymediascanner/presentation/providers/sync_provider.dart';
import 'package:mymediascanner/presentation/screens/settings/widgets/postgres_config_form.dart';

class _FakeConfigNotifier extends PostgresConfigNotifier {
  _FakeConfigNotifier(this.config, {this.clearFails = false});

  PostgresConfig? config;
  final bool clearFails;

  @override
  Future<PostgresConfig?> build() async => config;

  @override
  Future<void> clear() async {
    if (clearFails) throw Exception('locked');
    config = null;
    ref.invalidateSelf();
  }
}

const _config = PostgresConfig(
  host: 'nas.local',
  port: 5433,
  database: 'media',
  username: 'sync',
  password: 'secret',
  requireTls: false,
  verifyCertificate: false,
);

void main() {
  Future<_FakeConfigNotifier> pumpForm(
    WidgetTester tester, {
    PostgresConfig? config = _config,
    bool clearFails = false,
    bool syncing = false,
  }) async {
    final notifier = _FakeConfigNotifier(config, clearFails: clearFails);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        postgresConfigProvider.overrideWith(() => notifier),
        syncStatusProvider.overrideWith((ref) => Stream.value(SyncStatus(
              pendingCount: 0,
              isSyncing: syncing,
            ))),
      ],
      child: const MaterialApp(home: PostgresConfigForm()),
    ));
    await tester.pumpAndSettle();
    return notifier;
  }

  final remove = find.widgetWithText(TextButton, 'Remove configuration');

  Future<void> tapRemove(WidgetTester tester) async {
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
  }

  List<String> fields(WidgetTester tester) => [
        for (final field in tester.widgetList<TextField>(find.byType(TextField)))
          field.controller!.text,
      ];

  testWidgets('offers no removal when nothing is stored', (tester) async {
    await pumpForm(tester, config: null);

    expect(remove, findsNothing);
  });

  testWidgets('removes the configuration once confirmed', (tester) async {
    final notifier = await pumpForm(tester);

    await tapRemove(tester);
    expect(notifier.config, isNotNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(notifier.config, isNull);
    expect(find.text('Configuration removed'), findsOneWidget);
    expect(remove, findsNothing);
    // Left in the form, Save would store the password again.
    expect(fields(tester), everyElement(isEmpty));
    expect(
      tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          .map((s) => s.value),
      everyElement(isTrue),
    );
  });

  testWidgets('keeps the configuration when cancelled', (tester) async {
    final notifier = await pumpForm(tester);

    await tapRemove(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(notifier.config, _config);
    expect(fields(tester).first, 'nas.local');
  });

  testWidgets('says so when the configuration cannot be removed',
      (tester) async {
    await pumpForm(tester, clearFails: true);

    await tapRemove(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(find.textContaining("Couldn't remove"), findsOneWidget);
    expect(fields(tester).first, 'nas.local');
    expect(remove, findsOneWidget);
  });

  testWidgets('cannot be removed during a sync', (tester) async {
    await pumpForm(tester, syncing: true);

    expect(tester.widget<TextButton>(remove).onPressed, isNull);
  });
}
