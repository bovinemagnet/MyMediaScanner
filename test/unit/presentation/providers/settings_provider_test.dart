import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/presentation/providers/repository_providers.dart';
import 'package:mymediascanner/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

ProviderContainer _makeContainer(FlutterSecureStorage storage) {
  final container = ProviderContainer(
    overrides: [secureStorageProvider.overrideWithValue(storage)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  MockFlutterSecureStorage stubbedStorage() {
    final storage = MockFlutterSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() => storage.write(
            key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((_) async {});
    when(() => storage.delete(key: any(named: 'key')))
        .thenAnswer((_) async {});
    return storage;
  }

  group('ApiKeysNotifier.setTmdbKey clears dependent account sync', () {
    test('clearing the TMDB key disables account sync', () async {
      final storage = stubbedStorage();
      final container = _makeContainer(storage);

      // Enable account sync (as if the user had connected with a key).
      await container
          .read(tmdbAccountSyncSettingsProvider.notifier)
          .setEnabled(true);
      expect(
          container.read(tmdbAccountSyncSettingsProvider).enabled, isTrue);

      // Clearing the key must disable account sync so dependent scan/save
      // paths and the sidebar never reach the now-unavailable repository.
      await container.read(apiKeysProvider.notifier).setTmdbKey('');

      expect(
          container.read(tmdbAccountSyncSettingsProvider).enabled, isFalse);
      verify(() => storage.delete(key: 'api_key_tmdb')).called(1);
    });

    test('whitespace-only key is treated as cleared and disables sync',
        () async {
      final storage = stubbedStorage();
      final container = _makeContainer(storage);

      await container
          .read(tmdbAccountSyncSettingsProvider.notifier)
          .setEnabled(true);

      await container.read(apiKeysProvider.notifier).setTmdbKey('   ');

      expect(
          container.read(tmdbAccountSyncSettingsProvider).enabled, isFalse);
    });

    test('setting a non-empty key leaves account sync untouched', () async {
      final storage = stubbedStorage();
      final container = _makeContainer(storage);

      await container
          .read(tmdbAccountSyncSettingsProvider.notifier)
          .setEnabled(true);

      await container
          .read(apiKeysProvider.notifier)
          .setTmdbKey('abc123token');

      expect(
          container.read(tmdbAccountSyncSettingsProvider).enabled, isTrue);
      verify(() => storage.write(key: 'api_key_tmdb', value: 'abc123token'))
          .called(1);
    });
  });

  test('a PriceCharting token reaches the game price lookup', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final container = _makeContainer(const FlutterSecureStorage());
    container.listen(apiKeysProvider, (_, _) {});
    await container.read(apiKeysProvider.future);
    expect(container.read(priceChartingApiProvider), isNull);

    await container
        .read(apiKeysProvider.notifier)
        .setPriceChartingToken(' token-1 ');
    await container.read(apiKeysProvider.future);

    expect(container.read(priceChartingApiProvider), isNotNull);
    expect(container.read(priceChartingTokenProvider), 'token-1');
  });

  group('PostgresConfigNotifier.clear', () {
    const stored = {
      'pg_host': 'nas.local',
      'pg_port': '5433',
      'pg_database': 'media',
      'pg_username': 'sync',
      'pg_password': 'secret',
      'pg_require_tls': 'true',
      'pg_verify_certificate': 'false',
    };

    test('deletes the whole configuration, and nothing else', () async {
      FlutterSecureStorage.setMockInitialValues(
          {...stored, 'api_key_tmdb': 'abc123token'});
      const storage = FlutterSecureStorage();
      final container = _makeContainer(storage);
      container.listen(postgresConfigProvider, (_, _) {});
      expect((await container.read(postgresConfigProvider.future))?.password,
          'secret');

      await container.read(postgresConfigProvider.notifier).clear();

      expect(await storage.readAll(), {'api_key_tmdb': 'abc123token'});
      expect(await container.read(postgresConfigProvider.future), isNull);
    });

    test('forgets how far the removed server had been downloaded', () async {
      // Transaction ids mean nothing on another server: keeping this one
      // would skip rows there.
      SharedPreferences.setMockInitialValues({
        'sync_pull_cursor_txid': 4200,
        'sync_last_synced_at': 1700000000000,
      });
      FlutterSecureStorage.setMockInitialValues({...stored});
      final container = _makeContainer(const FlutterSecureStorage());

      await container.read(postgresConfigProvider.notifier).clear();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('sync_pull_cursor_txid'), isNull);
      expect(prefs.getInt('sync_last_synced_at'), isNull);
    });

    test('leaves the configuration visible when it is only partly deleted',
        () async {
      // The user can only try again while it is still shown, and by then
      // the password should already be gone.
      final left = {...stored};
      final storage = stubbedStorage();
      when(() => storage.read(key: any(named: 'key'))).thenAnswer(
          (i) async => left[i.namedArguments[#key]]);
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((i) async {
        if (left.length < stored.length) throw Exception('locked');
        left.remove(i.namedArguments[#key]);
      });
      final container = _makeContainer(storage);
      container.listen(postgresConfigProvider, (_, _) {});
      await container.read(postgresConfigProvider.future);

      await expectLater(
        container.read(postgresConfigProvider.notifier).clear(),
        throwsException,
      );

      final config = await container.read(postgresConfigProvider.future);
      expect(config?.host, 'nas.local');
      expect(config?.password, isEmpty);
    });
  });
}
