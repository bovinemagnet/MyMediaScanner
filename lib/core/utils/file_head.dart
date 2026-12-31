/// Reads only as much of the start of a file as a parser asks for.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const _firstRead = 64 * 1024;

/// Reads the start of the file at [path] until [bytesNeeded] is satisfied,
/// or to the end of the file.
///
/// [bytesNeeded] is given the bytes read so far and returns how many it
/// needs in all; it is asked again after each read, so it can ask for more
/// as it finds out.
Future<Uint8List> readFileHead(
  String path,
  int Function(Uint8List bytes) bytesNeeded,
) async {
  final file = await File(path).open();
  try {
    final length = await file.length();
    var bytes = Uint8List(0);
    var wanted = _firstRead;
    while (true) {
      // A damaged file can ask for far more than it holds.
      final chunk = await file.read(min(wanted, length) - bytes.length);
      if (chunk.isEmpty) return bytes;
      bytes = (BytesBuilder(copy: false)
            ..add(bytes)
            ..add(chunk))
          .takeBytes();
      final needed = bytesNeeded(bytes);
      if (needed <= bytes.length) return bytes;
      wanted = max(needed, bytes.length * 2);
    }
  } finally {
    await file.close();
  }
}
