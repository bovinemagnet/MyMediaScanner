/// Saves a file with a phone's own save dialog.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Asks where to save [bytes], suggesting [name], and saves them there.
/// Returns false if the user cancels.
///
/// For phones: Android refuses writes to the path of most folders the user
/// can choose, and iOS to all of them.
Future<bool> saveWithSystemDialog(String name, Uint8List bytes) async {
  try {
    return await FilePicker.platform.saveFile(fileName: name, bytes: bytes) !=
        null;
  } finally {
    // The iOS dialog leaves its own copy in the documents folder.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final documents = await getApplicationDocumentsDirectory();
      final copy = File(p.join(documents.path, name));
      if (await copy.exists()) await copy.delete();
    }
  }
}
