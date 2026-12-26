// Author: Paul Snow
// Since: 0.0.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/core/utils/file_access.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mms_access_');
    addTearDown(() => dir.delete(recursive: true));
    file = await File('${dir.path}/a.flac').writeAsString('x');
  });

  test('a file that is there can be read', () async {
    expect(await canReadFile(file.path), isTrue);
  });

  test('a missing file cannot', () async {
    expect(await canReadFile('${dir.path}/b.flac'), isFalse);
  });

  test('nor can one that is there but off limits', () async {
    // The macOS sandbox does this too: exists() says yes, opening fails.
    await Process.run('chmod', ['000', file.path]);

    expect(file.existsSync(), isTrue);
    expect(await canReadFile(file.path), isFalse);
  }, testOn: '!windows');
}
