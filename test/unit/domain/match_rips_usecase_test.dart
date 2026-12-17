import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/domain/entities/rip_album.dart';
import 'package:mymediascanner/domain/repositories/i_media_item_repository.dart';
import 'package:mymediascanner/domain/repositories/i_rip_library_repository.dart';
import 'package:mymediascanner/domain/usecases/match_rips_usecase.dart';

class MockRipLibraryRepository extends Mock
    implements IRipLibraryRepository {}

class MockMediaItemRepository extends Mock implements IMediaItemRepository {}

MediaItem _musicItem({
  required String id,
  required String barcode,
  required String title,
  String? publisher,
  Map<String, dynamic> extraMetadata = const {},
}) =>
    MediaItem(
      id: id,
      barcode: barcode,
      barcodeType: 'EAN-13',
      mediaType: MediaType.music,
      title: title,
      publisher: publisher,
      extraMetadata: extraMetadata,
      dateAdded: 0,
      dateScanned: 0,
      updatedAt: 0,
    );

RipAlbum _ripAlbum({
  required String id,
  String? artist,
  String? albumTitle,
  String? barcode,
}) =>
    RipAlbum(
      id: id,
      libraryPath: 'music/$id',
      artist: artist,
      albumTitle: albumTitle,
      barcode: barcode,
      trackCount: 10,
      totalSizeBytes: 500000000,
      lastScannedAt: 0,
      updatedAt: 0,
    );

void main() {
  late MatchRipsUseCase useCase;
  late MockRipLibraryRepository mockRipRepo;
  late MockMediaItemRepository mockMediaRepo;

  setUp(() {
    mockRipRepo = MockRipLibraryRepository();
    mockMediaRepo = MockMediaItemRepository();
    useCase = MatchRipsUseCase(
      ripRepository: mockRipRepo,
      mediaItemRepository: mockMediaRepo,
    );
    when(() => mockRipRepo.runInTransaction(any())).thenAnswer(
        (inv) => (inv.positionalArguments.first as Future<void> Function())());
    when(() => mockRipRepo.linkToMediaItem(any(), any()))
        .thenAnswer((_) async {});
  });

  /// Runs matching for [rips] against [items] and returns the links made,
  /// as `rip id -> item id`.
  Future<Map<String, String>> links(
      List<RipAlbum> rips, List<MediaItem> items) async {
    when(() => mockRipRepo.getAllNonDeleted()).thenAnswer((_) async => rips);
    when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
        .thenAnswer((_) => Stream.value(items));
    await useCase.execute();
    final calls = verify(() => mockRipRepo.linkToMediaItem(
        captureAny(), captureAny())).captured;
    return {
      for (var i = 0; i < calls.length; i += 2)
        calls[i] as String: calls[i + 1] as String,
    };
  }

  group('choosing between candidates', () {
    test('a barcode match wins over an earlier title match', () async {
      final result = await links(
        [_ripAlbum(id: 'r', albumTitle: 'Blue', barcode: '123')],
        [
          _musicItem(id: 'title', barcode: '999', title: 'Blue'),
          _musicItem(id: 'code', barcode: '123', title: 'Other'),
        ],
      );
      expect(result, {'r': 'code'});
    });

    test('the first item with the barcode wins', () async {
      final result = await links(
        [_ripAlbum(id: 'r', barcode: '123')],
        [
          _musicItem(id: 'a', barcode: '123', title: 'A'),
          _musicItem(id: 'b', barcode: '123', title: 'B'),
        ],
      );
      expect(result, {'r': 'a'});
    });

    test('skips a same-title item by another artist for a later one',
        () async {
      final result = await links(
        [_ripAlbum(id: 'r', artist: 'Joni Mitchell', albumTitle: 'Blue')],
        [
          _musicItem(id: 'other', barcode: '1', title: 'Blue',
              publisher: 'Someone Else'),
          _musicItem(id: 'joni', barcode: '2', title: 'The Blue!',
              publisher: 'Joni Mitchell'),
        ],
      );
      expect(result, {'r': 'joni'});
    });

    test('takes the first same-title item when it has no artist', () async {
      final result = await links(
        [_ripAlbum(id: 'r', artist: 'Joni Mitchell', albumTitle: 'Blue')],
        [
          _musicItem(id: 'anon', barcode: '1', title: 'Blue'),
          _musicItem(id: 'joni', barcode: '2', title: 'Blue',
              publisher: 'Joni Mitchell'),
        ],
      );
      expect(result, {'r': 'anon'});
    });

    test('matches artists from extraMetadata', () async {
      final result = await links(
        [_ripAlbum(id: 'r', artist: 'Simon, Garfunkel', albumTitle: 'Bookends')],
        [
          _musicItem(id: 'x', barcode: '1', title: 'Bookends', extraMetadata: {
            'artists': ['Simon', 'Garfunkel'],
          }),
        ],
      );
      expect(result, {'r': 'x'});
    });

    test('several rips can link to the same item', () async {
      final result = await links(
        [
          _ripAlbum(id: 'r1', albumTitle: 'Blue'),
          _ripAlbum(id: 'r2', albumTitle: 'blue.'),
        ],
        [_musicItem(id: 'x', barcode: '1', title: 'Blue')],
      );
      expect(result, {'r1': 'x', 'r2': 'x'});
    });
  });

  test('links every match in one transaction', () async {
    await links(
      [
        for (var n = 0; n < 5; n++)
          _ripAlbum(id: 'r$n', albumTitle: 'Album $n'),
      ],
      [
        for (var n = 0; n < 5; n++)
          _musicItem(id: 'i$n', barcode: '$n', title: 'Album $n'),
      ],
    );
    verify(() => mockRipRepo.runInTransaction(any())).called(1);
  });

  group('barcode matching', () {
    test('matches rip album to media item by barcode', () async {
      final rip = _ripAlbum(
        id: 'rip-1',
        artist: 'Pink Floyd',
        albumTitle: 'The Dark Side of the Moon',
        barcode: '0602445123456',
      );
      final item = _musicItem(
        id: 'item-1',
        barcode: '0602445123456',
        title: 'The Dark Side of the Moon',
      );

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([item]));
      when(() => mockRipRepo.linkToMediaItem('rip-1', 'item-1'))
          .thenAnswer((_) async {});

      final matchCount = await useCase.execute();

      expect(matchCount, equals(1));
      verify(() => mockRipRepo.linkToMediaItem('rip-1', 'item-1')).called(1);
    });
  });

  group('normalised title matching', () {
    test('matches with "The" prefix stripped', () async {
      final rip = _ripAlbum(
        id: 'rip-2',
        artist: 'Beatles',
        albumTitle: 'The White Album',
      );
      final item = _musicItem(
        id: 'item-2',
        barcode: '000',
        title: 'White Album',
        extraMetadata: {
          'artists': ['Beatles'],
        },
      );

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([item]));
      when(() => mockRipRepo.linkToMediaItem('rip-2', 'item-2'))
          .thenAnswer((_) async {});

      final matchCount = await useCase.execute();

      expect(matchCount, equals(1));
      verify(() => mockRipRepo.linkToMediaItem('rip-2', 'item-2')).called(1);
    });

    test('matches with punctuation removed', () async {
      final rip = _ripAlbum(
        id: 'rip-3',
        artist: 'Guns N Roses',
        albumTitle: 'Appetite for Destruction!',
      );
      final item = _musicItem(
        id: 'item-3',
        barcode: '000',
        title: 'Appetite for Destruction',
        extraMetadata: {
          'artists': ["Guns N' Roses"],
        },
      );

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([item]));
      when(() => mockRipRepo.linkToMediaItem('rip-3', 'item-3'))
          .thenAnswer((_) async {});

      final matchCount = await useCase.execute();

      expect(matchCount, equals(1));
    });

    test('uses publisher as fallback artist', () async {
      final rip = _ripAlbum(
        id: 'rip-4',
        artist: 'Radiohead',
        albumTitle: 'OK Computer',
      );
      final item = _musicItem(
        id: 'item-4',
        barcode: '000',
        title: 'OK Computer',
        publisher: 'Radiohead',
      );

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([item]));
      when(() => mockRipRepo.linkToMediaItem('rip-4', 'item-4'))
          .thenAnswer((_) async {});

      final matchCount = await useCase.execute();

      expect(matchCount, equals(1));
    });
  });

  group('no match', () {
    test('returns zero when no rips match', () async {
      final rip = _ripAlbum(
        id: 'rip-5',
        artist: 'Unknown Band',
        albumTitle: 'Obscure Album',
      );
      final item = _musicItem(
        id: 'item-5',
        barcode: '000',
        title: 'Different Album',
        publisher: 'Different Artist',
      );

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([item]));

      final matchCount = await useCase.execute();

      expect(matchCount, equals(0));
      verifyNever(() => mockRipRepo.linkToMediaItem(any(), any()));
    });

    test('skips already-linked rip albums', () async {
      final rip = _ripAlbum(
        id: 'rip-6',
        artist: 'Linked Artist',
        albumTitle: 'Linked Album',
      ).copyWith(mediaItemId: 'already-linked');

      when(() => mockRipRepo.getAllNonDeleted())
          .thenAnswer((_) async => [rip]);
      when(() => mockMediaRepo.watchAll(mediaType: MediaType.music))
          .thenAnswer((_) => Stream.value([]));

      final matchCount = await useCase.execute();

      expect(matchCount, equals(0));
      verifyNever(() => mockRipRepo.linkToMediaItem(any(), any()));
    });
  });

  group('normalise', () {
    test('lowercases and trims', () {
      expect(MatchRipsUseCase.normalise('  Hello World  '),
          equals('hello world'));
    });

    test('strips leading "the "', () {
      expect(MatchRipsUseCase.normalise('The Beatles'), equals('beatles'));
    });

    test('removes punctuation', () {
      expect(MatchRipsUseCase.normalise("Rock 'n' Roll!"),
          equals('rock n roll'));
    });

    test('handles null', () {
      expect(MatchRipsUseCase.normalise(null), equals(''));
    });
  });
}
