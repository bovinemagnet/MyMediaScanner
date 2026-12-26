/// Unit tests for [RipLibraryPathNotifier] persistence and
/// [RipLibraryAccessNotifier] security-scoped bookmark handling.
///
/// The library path and its bookmark live in SharedPreferences: they are
/// not secrets, and flutter_secure_storage does not survive app
/// relaunches on macOS debug builds (the ad-hoc code signature changes
/// on each rebuild, breaking the Keychain ACL match). On sandboxed
/// macOS the path notifier must also persist a security-scoped bookmark
/// alongside the path, and the access notifier restores access from it. These tests drive
/// that orchestration against mocked SharedPreferences and a mocked
/// [SecureBookmarkService].
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/core/services/secure_bookmark_service.dart';
import 'package:mymediascanner/presentation/providers/rip_provider.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

class MockSecureBookmarkService extends Mock
    implements SecureBookmarkService {}

const _pathKey = 'rip_library_path';
const _bookmarkKey = 'rip_library_bookmark';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockFlutterSecureStorage legacyStorage;
  late MockSecureBookmarkService bookmarks;
  late StreamController<void> volumes;

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(legacyStorage),
        secureBookmarkServiceProvider.overrideWithValue(bookmarks),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    legacyStorage = MockFlutterSecureStorage();
    bookmarks = MockSecureBookmarkService();
    when(() => legacyStorage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() => legacyStorage.delete(key: any(named: 'key')))
        .thenAnswer((_) async {});
    // Default: access can't be restored; tests that exercise it
    // override this stub with a specific answer.
    when(() => bookmarks.startAccess(any(),
            allowMounting: any(named: 'allowMounting')))
        .thenAnswer((_) async => null);
    volumes = StreamController<void>.broadcast();
    addTearDown(volumes.close);
    when(() => bookmarks.volumesChanged).thenAnswer((_) => volumes.stream);
  });

  Future<String?> readPath(ProviderContainer container) async {
    // Keep the provider alive while awaiting (Riverpod 3 pauses
    // unlistened futures).
    container.listen(ripLibraryPathProvider, (_, _) {});
    return container.read(ripLibraryPathProvider.future);
  }

  Future<RipLibraryAccess> readAccess(ProviderContainer container) async {
    container.listen(ripLibraryAccessProvider, (_, _) {});
    return container.read(ripLibraryAccessProvider.future);
  }

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  group('setPickedPath', () {
    test('stores path and a freshly created bookmark', () async {
      when(() => bookmarks.isAvailable).thenReturn(true);
      when(() => bookmarks.createBookmark('/vol/music'))
          .thenAnswer((_) async => 'blob-1');
      final container = makeContainer();
      await readPath(container);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPickedPath('/vol/music');

      expect((await prefs()).getString(_pathKey), '/vol/music');
      expect((await prefs()).getString(_bookmarkKey), 'blob-1');
    });

    test('clears stale bookmark when creation fails', () async {
      SharedPreferences.setMockInitialValues({_bookmarkKey: 'blob-old'});
      when(() => bookmarks.isAvailable).thenReturn(true);
      when(() => bookmarks.createBookmark(any()))
          .thenAnswer((_) async => null);
      final container = makeContainer();
      await readPath(container);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPickedPath('/vol/music');

      expect((await prefs()).getString(_pathKey), '/vol/music');
      expect((await prefs()).getString(_bookmarkKey), isNull);
    });

    test('skips bookmarking on platforms without sandbox bookmarks',
        () async {
      when(() => bookmarks.isAvailable).thenReturn(false);
      final container = makeContainer();
      await readPath(container);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPickedPath('/vol/music');

      expect((await prefs()).getString(_pathKey), '/vol/music');
      verifyNever(() => bookmarks.createBookmark(any()));
    });
  });

  group('setPath (typed)', () {
    test('clears the bookmark when the path actually changes', () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: '/old/path', _bookmarkKey: 'blob-old'});
      when(() => bookmarks.isAvailable).thenReturn(true);
      final container = makeContainer();
      await readPath(container);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPath('/new/path');

      expect((await prefs()).getString(_pathKey), '/new/path');
      expect((await prefs()).getString(_bookmarkKey), isNull);
    });

    test('keeps the bookmark when re-submitting the unchanged path',
        () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: '/vol/music', _bookmarkKey: 'blob-1'});
      when(() => bookmarks.isAvailable).thenReturn(true);
      final container = makeContainer();
      await readPath(container);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPath('/vol/music');

      expect((await prefs()).getString(_bookmarkKey), 'blob-1');
    });
  });

  group('build', () {
    test('reads the stored path from SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({_pathKey: '/vol/music'});
      when(() => bookmarks.isAvailable).thenReturn(true);
      final container = makeContainer();

      expect(await readPath(container), '/vol/music');
    });

    test('migrates a legacy secure-storage path into SharedPreferences',
        () async {
      when(() => bookmarks.isAvailable).thenReturn(false);
      when(() => legacyStorage.read(key: _pathKey))
          .thenAnswer((_) async => '/legacy/path');
      final container = makeContainer();

      final path = await readPath(container);

      expect(path, '/legacy/path');
      expect((await prefs()).getString(_pathKey), '/legacy/path');
      await pumpEventQueue();
      verify(() => legacyStorage.delete(key: _pathKey)).called(1);
    });

    test('deletes the secure-storage copy left by an earlier migration',
        () async {
      SharedPreferences.setMockInitialValues({_pathKey: '/vol/music'});
      when(() => bookmarks.isAvailable).thenReturn(false);

      expect(await readPath(makeContainer()), '/vol/music');

      await pumpEventQueue();
      verify(() => legacyStorage.delete(key: _pathKey)).called(1);
    });

    test('still gives the path when the secure-storage copy cannot be deleted',
        () async {
      SharedPreferences.setMockInitialValues({_pathKey: '/vol/music'});
      when(() => bookmarks.isAvailable).thenReturn(false);
      when(() => legacyStorage.delete(key: any(named: 'key')))
          .thenAnswer((_) async => throw PlatformException(code: 'locked'));

      expect(await readPath(makeContainer()), '/vol/music');
      await pumpEventQueue();
    });
  });

  group('access', () {
    late Directory library;

    setUp(() async {
      library = await Directory.systemTemp.createTemp('mms_rips_');
      addTearDown(() async {
        if (library.existsSync()) await library.delete(recursive: true);
      });
      when(() => bookmarks.isAvailable).thenReturn(true);
    });

    /// Makes [bookmark] give access, standing in for a sandbox grant by
    /// putting the folder back.
    void stubRestore(String bookmark, {String? renewed}) {
      when(() => bookmarks.startAccess(bookmark,
          allowMounting: any(named: 'allowMounting'))).thenAnswer((_) async {
        await library.create();
        return renewed ?? bookmark;
      });
    }

    test('is fine when no library folder has been chosen', () async {
      expect(await readAccess(makeContainer()), RipLibraryAccess.available);
    });

    test('leaves the bookmark alone when the folder can be read', () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});

      expect(await readAccess(makeContainer()), RipLibraryAccess.available);
      verifyNever(() => bookmarks.startAccess(any(),
          allowMounting: any(named: 'allowMounting')));
    });

    test('is restored from the stored bookmark', () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();
      stubRestore('blob-1');

      expect(await readAccess(makeContainer()), RipLibraryAccess.available);
      expect((await prefs()).getString(_bookmarkKey), 'blob-1');
    });

    test('persists the renewed bookmark when the stored one was stale',
        () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-stale'});
      await library.delete();
      stubRestore('blob-stale', renewed: 'blob-renewed');

      await readAccess(makeContainer());

      expect((await prefs()).getString(_bookmarkKey), 'blob-renewed');
    });

    test('is lost, keeping path and bookmark, when the restore fails',
        () async {
      // The drive may only be unplugged, and the bookmark works again
      // once it is back.
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();

      expect(await readAccess(makeContainer()), RipLibraryAccess.missing);
      expect((await prefs()).getString(_pathKey), library.path);
      expect((await prefs()).getString(_bookmarkKey), 'blob-1');
    });

    test('is lost when the bookmark now leads to a renamed folder', () async {
      // macOS follows the rename, but the stored path does not.
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();
      when(() => bookmarks.startAccess('blob-1',
              allowMounting: any(named: 'allowMounting')))
          .thenAnswer((_) async => 'blob-1');

      expect(await readAccess(makeContainer()), RipLibraryAccess.missing);
    });

    test('is lost for an unreadable path with no bookmark', () async {
      SharedPreferences.setMockInitialValues({_pathKey: library.path});
      await library.delete();

      expect(await readAccess(makeContainer()), RipLibraryAccess.missing);
      verifyNever(() => bookmarks.startAccess(any(),
          allowMounting: any(named: 'allowMounting')));
    });

    test('tells a folder it may not read from one that is not there', () async {
      SharedPreferences.setMockInitialValues({_pathKey: library.path});
      await Process.run('chmod', ['000', library.path]);
      addTearDown(() => Process.run('chmod', ['700', library.path]));

      expect(await readAccess(makeContainer()), RipLibraryAccess.denied);
    }, testOn: '!windows');

    test('a slow restore leaves the bookmark of a newer folder alone',
        () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: '/no/such/folder', _bookmarkKey: 'blob-old'});
      final restore = Completer<String?>();
      when(() => bookmarks.startAccess('blob-old',
              allowMounting: any(named: 'allowMounting')))
          .thenAnswer((_) => restore.future);
      when(() => bookmarks.createBookmark(library.path))
          .thenAnswer((_) async => 'blob-new');
      final container = makeContainer();
      container.listen(ripLibraryAccessProvider, (_, _) {});
      await untilCalled(() => bookmarks.startAccess('blob-old',
          allowMounting: any(named: 'allowMounting')));

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPickedPath(library.path);
      restore.complete('blob-old-renewed');
      await pumpEventQueue();

      expect((await prefs()).getString(_bookmarkKey), 'blob-new');
    });

    test('another drive coming or going does not stop a retry from mounting',
        () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();
      final container = makeContainer();
      expect(await readAccess(container), RipLibraryAccess.missing);

      final first = Completer<String?>();
      final allowed = <bool>[];
      when(() => bookmarks.startAccess('blob-1',
              allowMounting: any(named: 'allowMounting')))
          .thenAnswer((call) {
        allowed.add(call.namedArguments[#allowMounting] as bool);
        if (allowed.length == 1) return first.future;
        library.createSync();
        return Future.value('blob-1');
      });
      final retry = container.read(ripLibraryAccessProvider.notifier).retry();
      await untilCalled(() => bookmarks.startAccess('blob-1',
          allowMounting: any(named: 'allowMounting')));
      volumes.add(null);
      await pumpEventQueue();
      first.complete(null);

      expect(await retry, isTrue);
      expect(allowed, [true, true]);
    });

    test('is checked without bookmarks on other platforms', () async {
      when(() => bookmarks.isAvailable).thenReturn(false);
      SharedPreferences.setMockInitialValues({_pathKey: library.path});
      await library.delete();

      expect(await readAccess(makeContainer()), RipLibraryAccess.missing);
      verifyNever(() => bookmarks.startAccess(any(),
          allowMounting: any(named: 'allowMounting')));
    });

    test('can be retried in the same session', () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();
      final container = makeContainer();
      expect(await readAccess(container), RipLibraryAccess.missing);

      stubRestore('blob-1');
      final restored =
          await container.read(ripLibraryAccessProvider.notifier).retry();

      expect(restored, isTrue);
      expect(container.read(ripLibraryAccessProvider).value, RipLibraryAccess.available);
    });

    test('is checked again when the chosen folder changes', () async {
      SharedPreferences.setMockInitialValues({_pathKey: '/no/such/folder'});
      when(() => bookmarks.createBookmark(library.path))
          .thenAnswer((_) async => 'blob-1');
      final container = makeContainer();
      expect(await readAccess(container), RipLibraryAccess.missing);

      await container
          .read(ripLibraryPathProvider.notifier)
          .setPickedPath(library.path);

      expect(await container.read(ripLibraryAccessProvider.future), RipLibraryAccess.available);
    });

    test('comes back by itself when the drive is connected', () async {
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      await library.delete();
      final container = makeContainer();
      expect(await readAccess(container), RipLibraryAccess.missing);

      stubRestore('blob-1');
      volumes.add(null);
      await pumpEventQueue();

      expect(await container.read(ripLibraryAccessProvider.future), RipLibraryAccess.available);
    });

    test('is lost at once, without remounting, when the drive is ejected',
        () async {
      // Resolving a bookmark can mount its volume again, which would
      // undo the eject. Only a check the user asked for may do that.
      SharedPreferences.setMockInitialValues(
          {_pathKey: library.path, _bookmarkKey: 'blob-1'});
      final container = makeContainer();
      expect(await readAccess(container), RipLibraryAccess.available);

      await library.delete();
      volumes.add(null);
      await pumpEventQueue();
      expect(await container.read(ripLibraryAccessProvider.future), RipLibraryAccess.missing);
      verify(() => bookmarks.startAccess('blob-1', allowMounting: false))
          .called(1);

      await container.read(ripLibraryAccessProvider.notifier).retry();
      verify(() => bookmarks.startAccess('blob-1', allowMounting: true))
          .called(1);
    });
  });
}
