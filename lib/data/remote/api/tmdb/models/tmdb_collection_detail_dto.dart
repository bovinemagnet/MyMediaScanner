import 'package:json_annotation/json_annotation.dart';

part 'tmdb_collection_detail_dto.g.dart';

/// Response from `/collection/{id}` — the subset of fields needed to count
/// and order the films in a collection.
@JsonSerializable()
class TmdbCollectionDetailDto {
  const TmdbCollectionDetailDto({this.parts});

  factory TmdbCollectionDetailDto.fromJson(Map<String, dynamic> json) =>
      _$TmdbCollectionDetailDtoFromJson(json);

  /// The films in the collection, in no particular order.
  final List<TmdbCollectionPartDto>? parts;

  Map<String, dynamic> toJson() => _$TmdbCollectionDetailDtoToJson(this);
}

@JsonSerializable()
class TmdbCollectionPartDto {
  const TmdbCollectionPartDto({this.id, this.releaseDate});

  factory TmdbCollectionPartDto.fromJson(Map<String, dynamic> json) =>
      _$TmdbCollectionPartDtoFromJson(json);

  final int? id;

  /// ISO date (`yyyy-MM-dd`); empty or missing for a film with no date yet.
  @JsonKey(name: 'release_date')
  final String? releaseDate;

  Map<String, dynamic> toJson() => _$TmdbCollectionPartDtoToJson(this);
}
