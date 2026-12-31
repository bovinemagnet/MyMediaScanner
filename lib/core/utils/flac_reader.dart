/// FLAC metadata reader backed by the pure-Dart `dart_metaflac` package.
///
/// Extracts the fields the app cares about (common Vorbis comments plus a
/// duration derived from STREAMINFO) from a file path or an in-memory byte
/// buffer.
///
/// Author: Paul Snow
/// Since: 0.0.0
library;

import 'dart:typed_data';

import 'package:dart_metaflac/dart_metaflac.dart';
import 'package:mymediascanner/core/utils/file_head.dart';

/// Metadata extracted from a FLAC file's Vorbis comment and STREAMINFO blocks.
class FlacMetadata {
  const FlacMetadata({
    this.artist,
    this.albumArtist,
    this.album,
    this.title,
    this.trackNumber,
    this.discNumber,
    this.barcode,
    this.totalTracks,
    this.durationMs,
    this.totalSamples,
    this.sampleRate,
    this.bitsPerSample,
    this.channels,
    this.rawTags = const {},
    this.coverArt,
    this.coverArtMimeType,
  });

  final String? artist;
  final String? albumArtist;
  final String? album;
  final String? title;
  final int? trackNumber;
  final int? discNumber;
  final String? barcode;
  final int? totalTracks;
  final int? durationMs;

  /// Exact total sample count from the FLAC STREAMINFO block.
  ///
  /// Preferred over [durationMs] when computing AccurateRip disc IDs or
  /// anything else that needs sample-accurate counts.
  final int? totalSamples;

  /// Samples per second.
  final int? sampleRate;

  /// Bits per sample in the file; [FlacDecoder] converts them to 16.
  final int? bitsPerSample;

  /// Number of audio channels.
  final int? channels;

  /// All Vorbis Comment tags as uppercase key → value pairs.
  ///
  /// When a key appears more than once the first occurrence wins, matching
  /// the previous implementation.
  final Map<String, String> rawTags;

  /// Raw bytes of the first embedded PICTURE block, or null when the
  /// file carries no artwork.
  final Uint8List? coverArt;

  /// MIME type of [coverArt] (e.g. `image/jpeg`), or null.
  final String? coverArtMimeType;

  /// Whether the audio is in the format of an audio CD, 44.1 kHz 16-bit
  /// stereo. Values that are unknown are taken to match.
  bool get isCdAudio =>
      (sampleRate ?? 44100) == 44100 &&
      (bitsPerSample ?? 16) == 16 &&
      (channels ?? 2) == 2;

  /// The effective artist — ALBUMARTIST takes precedence over ARTIST.
  String? get effectiveArtist => albumArtist ?? artist;
}

/// Reads FLAC metadata blocks via `dart_metaflac`.
class FlacReader {
  const FlacReader._();

  /// Read metadata from the FLAC file at [filePath].
  ///
  /// Returns `null` if the file is not a valid FLAC file or cannot be read.
  static Future<FlacMetadata?> readMetadata(String filePath) async {
    try {
      return _fromDocument(await readDocument(filePath));
    } catch (_) {
      return null;
    }
  }

  /// Read the metadata blocks of the FLAC file at [filePath], without the
  /// audio after them. The result can't be written back.
  ///
  /// Throws if the file is not a valid FLAC file or cannot be read.
  static Future<FlacMetadataDocument> readDocument(String filePath) async =>
      FlacMetadataDocument.readFromBytes(
          await readFileHead(filePath, _metadataEnd));

  /// How many bytes from the start of the file the metadata takes up, as far
  /// as [bytes] tells: up to the next block header while that is still to be
  /// read.
  static int _metadataEnd(Uint8List bytes) {
    // Some taggers put an ID3v2 tag before the FLAC marker.
    var offset = _id3TagLength(bytes) + 4;
    if (offset > bytes.length) return offset;
    if (String.fromCharCodes(bytes, offset - 4, offset) != 'fLaC') return 0;
    while (offset + 4 <= bytes.length) {
      final isLast = bytes[offset] & 0x80 != 0;
      offset += 4 +
          (bytes[offset + 1] << 16 |
              bytes[offset + 2] << 8 |
              bytes[offset + 3]);
      if (isLast) return offset;
    }
    return offset + 4;
  }

  /// The length of the ID3v2 tag at the start of [bytes], with its header and
  /// footer, or 0 when there is none.
  static int _id3TagLength(Uint8List bytes) {
    const headerLength = 10;
    if (bytes.length < headerLength ||
        String.fromCharCodes(bytes, 0, 3) != 'ID3' ||
        bytes.sublist(6, headerLength).any((b) => b >= 0x80)) {
      return 0;
    }
    final size =
        bytes[6] << 21 | bytes[7] << 14 | bytes[8] << 7 | bytes[9];
    final hasFooter = bytes[5] & 0x10 != 0;
    return headerLength + size + (hasFooter ? headerLength : 0);
  }

  /// Read metadata from raw bytes (useful for testing).
  static FlacMetadata? readMetadataFromBytes(Uint8List bytes) {
    try {
      final doc = FlacMetadataDocument.readFromBytes(bytes);
      return _fromDocument(doc);
    } catch (_) {
      return null;
    }
  }

  static FlacMetadata _fromDocument(FlacMetadataDocument doc) {
    final tags = _rawTagsFrom(doc.vorbisComment?.comments);

    final streamInfo = doc.streamInfo;
    int? durationMs;
    int? totalSamples;
    if (streamInfo.sampleRate > 0 && streamInfo.totalSamples > 0) {
      durationMs = (streamInfo.totalSamples * 1000) ~/ streamInfo.sampleRate;
      totalSamples = streamInfo.totalSamples;
    }

    final barcode = tags['BARCODE'] ?? tags['UPC'] ?? tags['EAN'];
    final picture = doc.pictures.isEmpty ? null : doc.pictures.first;

    return FlacMetadata(
      artist: tags['ARTIST'],
      albumArtist: tags['ALBUMARTIST'],
      album: tags['ALBUM'],
      title: tags['TITLE'],
      trackNumber: _parseInt(tags['TRACKNUMBER']),
      discNumber: _parseInt(tags['DISCNUMBER']),
      barcode: barcode,
      totalTracks:
          _parseInt(tags['TOTALTRACKS']) ?? _parseInt(tags['TRACKTOTAL']),
      durationMs: durationMs,
      totalSamples: totalSamples,
      sampleRate: streamInfo.sampleRate > 0 ? streamInfo.sampleRate : null,
      bitsPerSample: streamInfo.bitsPerSample,
      channels: streamInfo.channelCount,
      rawTags: tags,
      coverArt: picture?.data,
      coverArtMimeType: picture?.mimeType,
    );
  }

  static Map<String, String> _rawTagsFrom(VorbisComments? comments) {
    if (comments == null) return const {};
    final out = <String, String>{};
    for (final entry in comments.entries) {
      out.putIfAbsent(entry.canonicalKey, () => entry.value);
    }
    return out;
  }

  static int? _parseInt(String? value) {
    if (value == null) return null;
    return int.tryParse(value);
  }
}
