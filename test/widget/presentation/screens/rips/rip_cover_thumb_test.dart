/// Widget tests for [RipCoverThumb].
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mymediascanner/presentation/screens/rips/widgets/rip_cover_thumb.dart';
import 'package:mymediascanner/presentation/widgets/cover_decode_width.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  }

  testWidgets('shows the disc placeholder when coverPath is null',
      (tester) async {
    await pump(tester, const RipCoverThumb(coverPath: null));

    expect(find.byIcon(Icons.album), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('shows the disc placeholder when the file does not exist',
      (tester) async {
    await pump(
      tester,
      const RipCoverThumb(coverPath: '/nonexistent/cover.jpg'),
    );
    // Image.file errors asynchronously via real file IO, which the fake
    // async test clock does not advance on its own; runAsync lets the
    // real Future settle before the errorBuilder swaps in the icon.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    expect(find.byIcon(Icons.album), findsOneWidget);
  });

  testWidgets('respects the requested size', (tester) async {
    await pump(tester, const RipCoverThumb(coverPath: null, size: 120));

    final box = tester.getSize(find.byType(RipCoverThumb));
    expect(box.width, 120);
    expect(box.height, 120);
  });

  testWidgets('decodes the cover at thumbnail size, not full size',
      (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    await pump(
      tester,
      const RipCoverThumb(coverPath: '/covers/large.jpg', size: 56),
    );

    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(image, isA<ResizeImage>());
    expect(
      (image as ResizeImage).width,
      coverDecodeWidthFor(width: 56, height: 56, devicePixelRatio: 2),
    );
  });
}
