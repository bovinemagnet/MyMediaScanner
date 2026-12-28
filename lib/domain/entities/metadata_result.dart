import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:mymediascanner/domain/entities/media_type.dart';

part 'metadata_result.freezed.dart';

@freezed
sealed class MetadataResult with _$MetadataResult {
  const factory MetadataResult({
    required String barcode,
    required String barcodeType,
    MediaType? mediaType,
    String? title,
    String? subtitle,
    String? description,
    String? coverUrl,
    int? year,
    String? publisher,
    String? format,
    @Default([]) List<String> genres,
    @Default({}) Map<String, dynamic> extraMetadata,
    @Default([]) List<String> sourceApis,
    double? criticScore,
    String? criticSource,

    /// Qualified provider id for the series this item belongs to, e.g.
    /// `tmdb:131635` (TMDB collection), `mb:abc-123` (MusicBrainz release
    /// group), `gbooks:harry-potter` (Google Books series).
    String? seriesExternalId,
    String? seriesName,
    int? seriesPosition,

    /// Number of entries in the series, or `null` when the provider gives
    /// no total.
    int? seriesTotalCount,
  }) = _MetadataResult;
}
