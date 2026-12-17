import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/domain/entities/media_item.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';
import 'package:mymediascanner/presentation/screens/collection/widgets/media_item_card.dart';
import 'package:mymediascanner/presentation/widgets/cover_decode_width.dart';

MediaItem _createItem({
  MediaType mediaType = MediaType.film,
  String title = 'Test Title',
  String? coverUrl,
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return MediaItem(
    id: '1',
    barcode: '1234567890123',
    barcodeType: 'ean13',
    mediaType: mediaType,
    title: title,
    coverUrl: coverUrl,
    dateAdded: now,
    dateScanned: now,
    updatedAt: now,
  );
}

void main() {
  group('MediaItemCard', () {
    testWidgets('renders title and media type badge', (tester) async {
      final item = _createItem(
        title: 'Fight Club',
        mediaType: MediaType.film,
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () {}),
          ),
        ),
      ));

      expect(find.text('Fight Club'), findsOneWidget);
      expect(find.text('Film'), findsOneWidget);
    });

    testWidgets('renders Lent badge when isLent is true', (tester) async {
      final item = _createItem();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () {}, isLent: true),
          ),
        ),
      ));

      expect(find.text('Lent'), findsOneWidget);
    });

    testWidgets('does not render Lent badge when isLent is false',
        (tester) async {
      final item = _createItem();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () {}, isLent: false),
          ),
        ),
      ));

      expect(find.text('Lent'), findsNothing);
    });

    testWidgets('renders Ripped icon when isRipped is true', (tester) async {
      final item = _createItem();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () {}, isRipped: true),
          ),
        ),
      ));

      expect(find.byIcon(Icons.album), findsOneWidget);
    });

    testWidgets('does not render Ripped icon when isRipped is false',
        (tester) async {
      final item = _createItem();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () {}, isRipped: false),
          ),
        ),
      ));

      // The album icon should not be present as a ripped indicator
      // (it may appear elsewhere, so we check specifically in the Positioned area)
      final rippedIcons = find.byIcon(Icons.album);
      expect(rippedIcons, findsNothing);
    });

    testWidgets('exposes a single labelled button to screen readers',
        (tester) async {
      final handle = tester.ensureSemantics();
      final now = DateTime.now().millisecondsSinceEpoch;
      final item = MediaItem(
        id: '1',
        barcode: '1234567890123',
        barcodeType: 'ean13',
        mediaType: MediaType.book,
        title: 'The Fellowship of the Ring',
        year: 1954,
        userRating: 4.5,
        dateAdded: now,
        dateScanned: now,
        updatedAt: now,
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(
              item: item,
              onTap: () {},
              isLent: true,
              isRipped: true,
            ),
          ),
        ),
      ));

      final node = tester.getSemantics(find.byType(MediaItemCard));
      expect(node.label, contains('The Fellowship of the Ring'));
      expect(node.label, contains('Book'));
      expect(node.label, contains('1954'));
      expect(node.label, contains('Lent'));
      expect(node.label, contains('Ripped'));
      expect(node.flagsCollection.isButton, isTrue);

      handle.dispose();
    });

    testWidgets('onTap callback fires', (tester) async {
      var tapped = false;
      final item = _createItem();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 300,
            width: 200,
            child: MediaItemCard(item: item, onTap: () => tapped = true),
          ),
        ),
      ));

      await tester.tap(find.byType(MediaItemCard));
      expect(tapped, isTrue);
    });

    testWidgets('decodes the cover at card size, not full size',
        (tester) async {
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 300,
              width: 200,
              child: MediaItemCard(
                item: _createItem(coverUrl: 'https://example.com/c.jpg'),
                onTap: () {},
              ),
            ),
          ),
        ),
      ));

      final cover = tester.widget<CachedNetworkImage>(
          find.byType(CachedNetworkImage));
      final box = tester.getSize(find.byType(CachedNetworkImage));
      expect(cover.memCacheWidth, isNotNull);
      expect(
        cover.memCacheWidth,
        coverDecodeWidthFor(
            width: box.width, height: box.height, devicePixelRatio: 2),
      );
    });
  });
}
