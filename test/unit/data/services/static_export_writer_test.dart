import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/data/services/static_export_writer.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/services/static_export_service.dart';
import 'package:path/path.dart' as p;

class MockDio extends Mock implements Dio {}

MediaItem _item({
  required String id,
  String title = 'Title',
  String? coverUrl,
  MediaType mediaType = MediaType.film,
  bool deleted = false,
}) =>
    MediaItem(
      id: id,
      barcode: id,
      barcodeType: 'EAN13',
      mediaType: mediaType,
      title: title,
      coverUrl: coverUrl,
      deleted: deleted,
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );

Response<List<int>> _bytesResponse(List<int> bytes, String url) => Response(
      requestOptions: RequestOptions(path: url),
      data: bytes,
    );

void main() {
  setUpAll(() {
    registerFallbackValue(RequestOptions(path: ''));
  });

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mms_export_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('writes index.html and per-item pages to disk', () async {
    final writer = StaticExportWriter(dio: MockDio());
    final indexPath = await writer.write(
      targetDir: tempDir,
      items: [_item(id: 'a'), _item(id: 'b')],
    );

    expect(indexPath, p.join(tempDir.path, 'index.html'));
    expect(await File(indexPath).exists(), isTrue);
    expect(await File(p.join(tempDir.path, 'items', 'a.html')).exists(),
        isTrue);
    expect(await File(p.join(tempDir.path, 'items', 'b.html')).exists(),
        isTrue);
  });

  test('creates the target directory if it does not exist', () async {
    final nested = Directory(p.join(tempDir.path, 'new', 'export'));
    final writer = StaticExportWriter(dio: MockDio());

    await writer.write(targetDir: nested, items: [_item(id: 'x')]);

    expect(await nested.exists(), isTrue);
    expect(await File(p.join(nested.path, 'index.html')).exists(), isTrue);
  });

  test('does not invoke Dio when bundleCovers is false', () async {
    final dio = MockDio();
    final writer = StaticExportWriter(dio: dio);

    await writer.write(
      targetDir: tempDir,
      items: [_item(id: 'a', coverUrl: 'https://example.com/a.jpg')],
    );

    verifyNever(() => dio.get<List<int>>(any(),
        options: any(named: 'options')));
  });

  test('fetches covers and writes them under covers/ when bundling',
      () async {
    final dio = MockDio();
    final bytes = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
    when(() => dio.get<List<int>>(
          'https://example.com/a.png',
          options: any(named: 'options'),
        )).thenAnswer((_) async =>
        _bytesResponse(bytes, 'https://example.com/a.png'));

    final writer = StaticExportWriter(dio: dio);
    await writer.write(
      targetDir: tempDir,
      items: [_item(id: 'a', coverUrl: 'https://example.com/a.png')],
      options: const StaticExportOptions(bundleCovers: true),
    );

    final coverFile = File(p.join(tempDir.path, 'covers', 'a.png'));
    expect(await coverFile.exists(), isTrue);
    expect(await coverFile.readAsBytes(), Uint8List.fromList(bytes));
  });

  test(
      'skips covers when the download fails and HTML has no broken '
      'reference (#104)', () async {
    final dio = MockDio();
    when(() => dio.get<List<int>>(
          any(),
          options: any(named: 'options'),
        )).thenThrow(DioException(
      requestOptions: RequestOptions(path: ''),
      type: DioExceptionType.connectionError,
    ));

    final writer = StaticExportWriter(dio: dio);
    await writer.write(
      targetDir: tempDir,
      items: [_item(id: 'a', coverUrl: 'https://example.com/a.jpg')],
      options: const StaticExportOptions(bundleCovers: true),
    );

    final coverDir = Directory(p.join(tempDir.path, 'covers'));
    if (await coverDir.exists()) {
      expect(await coverDir.list().toList(), isEmpty);
    }
    // Export itself still succeeds.
    expect(await File(p.join(tempDir.path, 'index.html')).exists(), isTrue);

    final indexHtml =
        await File(p.join(tempDir.path, 'index.html')).readAsString();
    expect(indexHtml, isNot(contains('covers/a.jpg')));

    final itemHtml =
        await File(p.join(tempDir.path, 'items', 'a.html')).readAsString();
    expect(itemHtml, isNot(contains('covers/a.jpg')));
  });

  // Regression tests for #101: the writer must not fetch or persist
  // covers for items that the service would exclude from the HTML.
  test('does not fetch or write covers for private-tagged items', () async {
    final dio = MockDio();
    when(() => dio.get<List<int>>(
          any(),
          options: any(named: 'options'),
        )).thenAnswer(
            (_) async => _bytesResponse([1, 2, 3], 'https://example.com'));

    final writer = StaticExportWriter(dio: dio);
    await writer.write(
      targetDir: tempDir,
      items: [
        _item(id: 'visible', coverUrl: 'https://example.com/visible.jpg'),
        _item(id: 'secret', coverUrl: 'https://example.com/secret.jpg'),
      ],
      tagsByItemId: {
        'secret': ['private'],
      },
      options: const StaticExportOptions(bundleCovers: true),
    );

    verifyNever(() => dio.get<List<int>>(
          'https://example.com/secret.jpg',
          options: any(named: 'options'),
        ));
    expect(
        await File(p.join(tempDir.path, 'covers', 'secret.jpg')).exists(),
        isFalse);
    expect(
        await File(p.join(tempDir.path, 'covers', 'visible.jpg')).exists(),
        isTrue);
  });

  test('does not fetch or write covers for soft-deleted items', () async {
    final dio = MockDio();
    when(() => dio.get<List<int>>(
          any(),
          options: any(named: 'options'),
        )).thenAnswer(
            (_) async => _bytesResponse([1, 2, 3], 'https://example.com'));

    final writer = StaticExportWriter(dio: dio);
    await writer.write(
      targetDir: tempDir,
      items: [
        _item(id: 'live', coverUrl: 'https://example.com/live.jpg'),
        _item(
          id: 'gone',
          coverUrl: 'https://example.com/gone.jpg',
          deleted: true,
        ),
      ],
      options: const StaticExportOptions(bundleCovers: true),
    );

    verifyNever(() => dio.get<List<int>>(
          'https://example.com/gone.jpg',
          options: any(named: 'options'),
        ));
    expect(await File(p.join(tempDir.path, 'covers', 'gone.jpg')).exists(),
        isFalse);
    expect(await File(p.join(tempDir.path, 'covers', 'live.jpg')).exists(),
        isTrue);
  });

  test('reports progress for write phase', () async {
    final writer = StaticExportWriter(dio: MockDio());
    final progress = <(int, int)>[];

    await writer.write(
      targetDir: tempDir,
      items: [_item(id: 'a'), _item(id: 'b')],
      onProgress: (done, total) => progress.add((done, total)),
    );

    expect(progress, isNotEmpty);
    final last = progress.last;
    expect(last.$1, last.$2, reason: 'final done == total');
    expect(last.$1, greaterThanOrEqualTo(3),
        reason: 'index + 2 item pages at minimum');
  });

  test('skips items without coverUrl when fetching covers', () async {
    final dio = MockDio();
    when(() => dio.get<List<int>>(
          'https://example.com/b.jpg',
          options: any(named: 'options'),
        )).thenAnswer((_) async =>
        _bytesResponse([1, 2, 3], 'https://example.com/b.jpg'));

    final writer = StaticExportWriter(dio: dio);
    await writer.write(
      targetDir: tempDir,
      items: [
        _item(id: 'a'),
        _item(id: 'b', coverUrl: 'https://example.com/b.jpg'),
      ],
      options: const StaticExportOptions(bundleCovers: true),
    );

    verify(() => dio.get<List<int>>(
          'https://example.com/b.jpg',
          options: any(named: 'options'),
        )).called(1);
    verifyNoMoreInteractions(dio);
  });

  // #131: re-exporting into the same folder must not leave pages or
  // covers behind for items that are now private or deleted.
  test('buildZip holds the same files as an export to a folder', () async {
    const url = 'https://example.com/a.png';
    final dio = MockDio();
    when(() => dio.get<List<int>>(url, options: any(named: 'options')))
        .thenAnswer((_) async => _bytesResponse([1, 2, 3], url));
    final writer = StaticExportWriter(dio: dio);
    final items = [
      _item(id: 'a', title: 'Amélie', coverUrl: url),
      _item(id: 'b'),
      _item(id: 'secret'),
    ];
    const tags = {
      'secret': ['private'],
    };
    const options = StaticExportOptions(bundleCovers: true);
    await writer.write(
        targetDir: tempDir, items: items, tagsByItemId: tags, options: options);
    final onDisk = {
      for (final f in tempDir.listSync(recursive: true).whereType<File>())
        if (p.basename(f.path) != StaticExportWriter.manifestFileName)
          p.relative(f.path, from: tempDir.path): f.readAsBytesSync(),
    };

    final zip = ZipDecoder().decodeBytes(await writer.buildZip(
        items: items, tagsByItemId: tags, options: options));

    expect({for (final f in zip.files) f.name: f.content}, onDisk);
    expect(onDisk.keys, unorderedEquals(
        ['index.html', 'items/a.html', 'items/b.html', 'covers/a.png']));
  });

  test('buildZip refuses an id that points outside the folder', () async {
    final writer = StaticExportWriter(dio: MockDio());
    // The zip may be opened on Windows, where a backslash separates folders.
    for (final id in ['../../a', r'..\..\a']) {
      await expectLater(
          writer.buildZip(items: [_item(id: id)]), throwsStateError,
          reason: id);
    }
  });

  group('re-export into an existing folder (#131)', () {
    MockDio coverDio() {
      final dio = MockDio();
      when(() => dio.get<List<int>>(
            any(),
            options: any(named: 'options'),
          )).thenAnswer(
              (_) async => _bytesResponse([1, 2, 3], 'https://example.com'));
      return dio;
    }

    test('removes output for items that became private', () async {
      final writer = StaticExportWriter(dio: coverDio());
      final items = [
        _item(id: 'a', coverUrl: 'https://example.com/a.jpg'),
        _item(id: 'b', coverUrl: 'https://example.com/b.jpg'),
      ];
      const options = StaticExportOptions(bundleCovers: true);

      await writer.write(targetDir: tempDir, items: items, options: options);
      expect(await File(p.join(tempDir.path, 'items', 'b.html')).exists(),
          isTrue,
          reason: 'precondition: the first export wrote b');

      await writer.write(
        targetDir: tempDir,
        items: items,
        tagsByItemId: {
          'b': ['private'],
        },
        options: options,
      );

      expect(await File(p.join(tempDir.path, 'items', 'b.html')).exists(),
          isFalse);
      expect(await File(p.join(tempDir.path, 'covers', 'b.jpg')).exists(),
          isFalse);
      expect(await File(p.join(tempDir.path, 'items', 'a.html')).exists(),
          isTrue);
      expect(await File(p.join(tempDir.path, 'covers', 'a.jpg')).exists(),
          isTrue);
    });

    test('leaves files it did not generate alone', () async {
      final writer = StaticExportWriter(dio: MockDio());
      final notes = File(p.join(tempDir.path, 'notes.txt'));
      await notes.writeAsString('mine');
      final ownPage = File(p.join(tempDir.path, 'items', 'mine.html'));
      await ownPage.parent.create(recursive: true);
      await ownPage.writeAsString('mine');

      await writer.write(targetDir: tempDir, items: [_item(id: 'a')]);
      await writer.write(targetDir: tempDir, items: [_item(id: 'b')]);

      expect(await notes.exists(), isTrue);
      expect(await ownPage.exists(), isTrue);
      expect(await File(p.join(tempDir.path, 'items', 'a.html')).exists(),
          isFalse);
    });

    test('ignores manifest entries that point outside the folder',
        () async {
      final outside =
          File(p.join(tempDir.parent.path, '${p.basename(tempDir.path)}.txt'));
      await outside.writeAsString('keep');
      addTearDown(() async {
        if (await outside.exists()) await outside.delete();
      });
      await File(p.join(tempDir.path, StaticExportWriter.manifestFileName))
          .writeAsString(
              '{"files":["../${p.basename(outside.path)}","/etc/hosts"]}');

      final writer = StaticExportWriter(dio: MockDio());
      await writer.write(targetDir: tempDir, items: [_item(id: 'a')]);

      expect(await outside.exists(), isTrue);
    });
  });
}
