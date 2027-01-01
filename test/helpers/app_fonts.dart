/// Loads the app's own fonts, so that text is as wide as it really is rather
/// than in the much wider font tests use otherwise.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';

import 'package:flutter/services.dart';

Future<void> loadAppFonts() async {
  const families = ['Inter', 'Manrope', 'SpaceGrotesk', 'JetBrainsMono'];
  final files = Directory('assets/fonts').listSync().whereType<File>();
  for (final family in families) {
    final loader = FontLoader(family);
    for (final file in files) {
      if (file.uri.pathSegments.last.startsWith('$family-')) {
        loader.addFont(Future.value(ByteData.sublistView(
          file.readAsBytesSync(),
        )));
      }
    }
    await loader.load();
  }
}
