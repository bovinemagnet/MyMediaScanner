// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tmdb_collection_detail_dto.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TmdbCollectionDetailDto _$TmdbCollectionDetailDtoFromJson(
  Map<String, dynamic> json,
) => TmdbCollectionDetailDto(
  parts: (json['parts'] as List<dynamic>?)
      ?.map((e) => TmdbCollectionPartDto.fromJson(e as Map<String, dynamic>))
      .toList(),
);

Map<String, dynamic> _$TmdbCollectionDetailDtoToJson(
  TmdbCollectionDetailDto instance,
) => <String, dynamic>{'parts': instance.parts};

TmdbCollectionPartDto _$TmdbCollectionPartDtoFromJson(
  Map<String, dynamic> json,
) => TmdbCollectionPartDto(
  id: (json['id'] as num?)?.toInt(),
  releaseDate: json['release_date'] as String?,
);

Map<String, dynamic> _$TmdbCollectionPartDtoToJson(
  TmdbCollectionPartDto instance,
) => <String, dynamic>{'id': instance.id, 'release_date': instance.releaseDate};
