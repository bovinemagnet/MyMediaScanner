// Author: Paul Snow
// Since: 0.0.0

import 'dart:async';
import 'dart:io';

/// How long to wait for a drive or network share to answer. A disk that
/// was asleep takes some seconds; a share that has gone may never answer.
const fileAccessTimeout = Duration(seconds: 15);

/// Whether the file at [path] can be read.
///
/// Opens it, as `File.exists()` is also true for a file the macOS sandbox
/// does not let the app read.
Future<bool> canReadFile(String path) async {
  try {
    final file = await File(path).open().timeout(fileAccessTimeout);
    await file.close();
    return true;
  } on FileSystemException {
    return false;
  } on TimeoutException {
    return false;
  }
}
