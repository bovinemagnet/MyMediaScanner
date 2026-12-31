import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mymediascanner/data/local/database/app_database.dart';
import 'package:mymediascanner/presentation/providers/database_provider.dart';
import 'package:mymediascanner/presentation/screens/settings/backup_screen.dart';

import '../../../../_fakes/fake_file_picker.dart';

/// Phones only let an app write where the system's save dialog put the
/// file; a folder path is refused for most folders on Android, and for all
/// of them on iOS.
void main() {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const phones = TargetPlatformVariant(
      {TargetPlatform.android, TargetPlatform.iOS});

  late Directory home;
  late AppDatabase db;

  Future<void> pumpAndTapCreate(WidgetTester tester) async {
    home = Directory.systemTemp.createTempSync('mms_backup_screen_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider, (_) async => home.path);
    addTearDown(() async {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      await db.close();
      home.deleteSync(recursive: true);
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: BackupScreen()),
    ));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('backup-create-button')));
      await tester.pump();
      for (var i = 0;
          i < 200 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    expect(find.byType(LinearProgressIndicator), findsNothing);
  }

  testWidgets('a phone saves the backup with the system save dialog',
      (tester) async {
    final picker = installFakeFilePicker(tester)..savePath = '/document/42';
    await pumpAndTapCreate(tester);

    expect(picker.lastSave?.name, endsWith('.db'));
    expect(String.fromCharCodes(picker.lastSave!.bytes!.take(15)),
        'SQLite format 3');
    expect(find.text('Backup saved.'), findsOneWidget);
  }, variant: phones);

  testWidgets('says nothing when the save dialog is cancelled on a phone',
      (tester) async {
    final picker = installFakeFilePicker(tester);
    await pumpAndTapCreate(tester);

    expect(picker.lastSave, isNotNull);
    expect(find.textContaining('Backup saved'), findsNothing);
  }, variant: phones);

  testWidgets('a desktop saves the backup into the chosen folder',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('mms_backup_folder_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final picker = installFakeFilePicker(tester)..directoryPath = folder.path;
    await pumpAndTapCreate(tester);

    expect(picker.lastSave, isNull);
    expect(folder.listSync(), hasLength(1));
    expect(find.textContaining('Backup saved at ${folder.path}'),
        findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());
}
