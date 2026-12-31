import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/system_save_dialog.dart';

/// Saves like the iOS plugin: it leaves a copy in the documents folder.
class _LeavesCopy extends FilePicker {
  _LeavesCopy(this.documents, this.result);

  final Directory documents;
  final Future<String?> Function() result;
  String? name;
  Uint8List? bytes;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    name = fileName;
    this.bytes = bytes;
    File('${documents.path}/$fileName').writeAsBytesSync(bytes!);
    return result();
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final bytes = Uint8List.fromList([1, 2, 3]);
  late Directory documents;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('mms_save_dialog_');
    messenger.setMockMethodCallHandler(
        pathProvider, (_) async => documents.path);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(pathProvider, null);
    documents.deleteSync(recursive: true);
  });

  _LeavesCopy install(Future<String?> Function() result) =>
      FilePicker.platform = _LeavesCopy(documents, result);

  test('saves the bytes under the name, and leaves no copy behind', () async {
    final other = File('${documents.path}/other.db')..writeAsStringSync('x');
    final picker = install(() async => '/document/42');

    expect(await saveWithSystemDialog('a.zip', bytes), isTrue);
    expect(picker.name, 'a.zip');
    expect(picker.bytes, bytes);
    expect(documents.listSync().map((f) => f.path), [other.path]);
  });

  test('returns false when cancelled, and leaves no copy behind', () async {
    final picker = install(() async => null);

    expect(await saveWithSystemDialog('a.zip', bytes), isFalse);
    expect(picker.name, 'a.zip');
    expect(documents.listSync(), isEmpty);
  });

  test('passes on a failed save, and leaves no copy behind', () async {
    install(() async => throw PlatformException(code: 'disk full'));

    await expectLater(saveWithSystemDialog('a.zip', bytes),
        throwsA(isA<PlatformException>()));
    expect(documents.listSync(), isEmpty);
  });
}
