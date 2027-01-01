// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'batch_metadata_edit_provider.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$BatchMetadataEditState {

/// Current lifecycle status.
 BatchEditStatus get status;/// How many of the tracks whose files are to be written have been dealt
/// with, while status is [BatchEditStatus.applying]. Null until the
/// tracks have been looked up.
 ({int done, int total,})? get progress;/// Map of trackId → (tagKey → newValue) for changes to be applied.
 Map<String, Map<String, String>> get pendingChanges;/// Map of trackId → (tagKey → oldValue) for undo support.
 Map<String, Map<String, String>> get originalValues;/// Map of albumId → the artist the library had before the changes, for
/// the albums whose artist they changed.
 Map<String, String?> get originalArtists;/// Number of tracks whose files are changed. Tags aren't written to MP3s,
/// so those among [pendingChanges] are not counted.
 int get affectedTrackCount;/// Number of albums those tracks belong to.
 int get affectedAlbumCount;/// Error message if status is [BatchEditStatus.error].
 String? get error;
/// Create a copy of BatchMetadataEditState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BatchMetadataEditStateCopyWith<BatchMetadataEditState> get copyWith => _$BatchMetadataEditStateCopyWithImpl<BatchMetadataEditState>(this as BatchMetadataEditState, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as BatchMetadataEditState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BatchMetadataEditState&&(identical(other.status, _this.status) || other.status == _this.status)&&(identical(other.progress, _this.progress) || other.progress == _this.progress)&&const DeepCollectionEquality().equals(other.pendingChanges, _this.pendingChanges)&&const DeepCollectionEquality().equals(other.originalValues, _this.originalValues)&&const DeepCollectionEquality().equals(other.originalArtists, _this.originalArtists)&&(identical(other.affectedTrackCount, _this.affectedTrackCount) || other.affectedTrackCount == _this.affectedTrackCount)&&(identical(other.affectedAlbumCount, _this.affectedAlbumCount) || other.affectedAlbumCount == _this.affectedAlbumCount)&&(identical(other.error, _this.error) || other.error == _this.error));
}


@override
int get hashCode {
  final _this = this as BatchMetadataEditState;
  return Object.hash(runtimeType,_this.status,_this.progress,const DeepCollectionEquality().hash(_this.pendingChanges),const DeepCollectionEquality().hash(_this.originalValues),const DeepCollectionEquality().hash(_this.originalArtists),_this.affectedTrackCount,_this.affectedAlbumCount,_this.error);
}

@override
String toString() {
  final _this = this as BatchMetadataEditState;
  return 'BatchMetadataEditState(status: ${_this.status}, progress: ${_this.progress}, pendingChanges: ${_this.pendingChanges}, originalValues: ${_this.originalValues}, originalArtists: ${_this.originalArtists}, affectedTrackCount: ${_this.affectedTrackCount}, affectedAlbumCount: ${_this.affectedAlbumCount}, error: ${_this.error})';
}


}

/// @nodoc
abstract mixin class $BatchMetadataEditStateCopyWith<$Res>  {
  factory $BatchMetadataEditStateCopyWith(BatchMetadataEditState value, $Res Function(BatchMetadataEditState) _then) = _$BatchMetadataEditStateCopyWithImpl;
@useResult
$Res call({
 BatchEditStatus status, ({int done, int total,})? progress, Map<String, Map<String, String>> pendingChanges, Map<String, Map<String, String>> originalValues, Map<String, String?> originalArtists, int affectedTrackCount, int affectedAlbumCount, String? error
});




}
/// @nodoc
class _$BatchMetadataEditStateCopyWithImpl<$Res>
    implements $BatchMetadataEditStateCopyWith<$Res> {
  _$BatchMetadataEditStateCopyWithImpl(this._self, this._then);

  final BatchMetadataEditState _self;
  final $Res Function(BatchMetadataEditState) _then;

/// Create a copy of BatchMetadataEditState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? status = null,Object? progress = freezed,Object? pendingChanges = null,Object? originalValues = null,Object? originalArtists = null,Object? affectedTrackCount = null,Object? affectedAlbumCount = null,Object? error = freezed,}) {
  return _then(BatchMetadataEditState(
status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as BatchEditStatus,progress: freezed == progress ? _self.progress : progress // ignore: cast_nullable_to_non_nullable
as ({int done, int total,})?,pendingChanges: null == pendingChanges ? _self.pendingChanges : pendingChanges // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,originalValues: null == originalValues ? _self.originalValues : originalValues // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,originalArtists: null == originalArtists ? _self.originalArtists : originalArtists // ignore: cast_nullable_to_non_nullable
as Map<String, String?>,affectedTrackCount: null == affectedTrackCount ? _self.affectedTrackCount : affectedTrackCount // ignore: cast_nullable_to_non_nullable
as int,affectedAlbumCount: null == affectedAlbumCount ? _self.affectedAlbumCount : affectedAlbumCount // ignore: cast_nullable_to_non_nullable
as int,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

}


/// Adds pattern-matching-related methods to [BatchMetadataEditState].
extension BatchMetadataEditStatePatterns on BatchMetadataEditState {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _BatchMetadataEditState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _BatchMetadataEditState() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _BatchMetadataEditState value)  $default,){
final _that = this;
switch (_that) {
case _BatchMetadataEditState():
return $default(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _BatchMetadataEditState value)?  $default,){
final _that = this;
switch (_that) {
case _BatchMetadataEditState() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( BatchEditStatus status,  ({int done, int total,})? progress,  Map<String, Map<String, String>> pendingChanges,  Map<String, Map<String, String>> originalValues,  Map<String, String?> originalArtists,  int affectedTrackCount,  int affectedAlbumCount,  String? error)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _BatchMetadataEditState() when $default != null:
return $default(_that.status,_that.progress,_that.pendingChanges,_that.originalValues,_that.originalArtists,_that.affectedTrackCount,_that.affectedAlbumCount,_that.error);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( BatchEditStatus status,  ({int done, int total,})? progress,  Map<String, Map<String, String>> pendingChanges,  Map<String, Map<String, String>> originalValues,  Map<String, String?> originalArtists,  int affectedTrackCount,  int affectedAlbumCount,  String? error)  $default,) {final _that = this;
switch (_that) {
case _BatchMetadataEditState():
return $default(_that.status,_that.progress,_that.pendingChanges,_that.originalValues,_that.originalArtists,_that.affectedTrackCount,_that.affectedAlbumCount,_that.error);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( BatchEditStatus status,  ({int done, int total,})? progress,  Map<String, Map<String, String>> pendingChanges,  Map<String, Map<String, String>> originalValues,  Map<String, String?> originalArtists,  int affectedTrackCount,  int affectedAlbumCount,  String? error)?  $default,) {final _that = this;
switch (_that) {
case _BatchMetadataEditState() when $default != null:
return $default(_that.status,_that.progress,_that.pendingChanges,_that.originalValues,_that.originalArtists,_that.affectedTrackCount,_that.affectedAlbumCount,_that.error);case _:
  return null;

}
}

}

/// @nodoc


class _BatchMetadataEditState implements BatchMetadataEditState {
  const _BatchMetadataEditState({this.status = BatchEditStatus.idle, this.progress,  Map<String, Map<String, String>> pendingChanges = const {},  Map<String, Map<String, String>> originalValues = const {},  Map<String, String?> originalArtists = const {}, this.affectedTrackCount = 0, this.affectedAlbumCount = 0, this.error}): _pendingChanges = pendingChanges,_originalValues = originalValues,_originalArtists = originalArtists;
  

/// Current lifecycle status.
@override@JsonKey() final  BatchEditStatus status;
/// How many of the tracks whose files are to be written have been dealt
/// with, while status is [BatchEditStatus.applying]. Null until the
/// tracks have been looked up.
@override final  ({int done, int total,})? progress;
/// Map of trackId → (tagKey → newValue) for changes to be applied.
 final  Map<String, Map<String, String>> _pendingChanges;
/// Map of trackId → (tagKey → newValue) for changes to be applied.
@override@JsonKey() Map<String, Map<String, String>> get pendingChanges {
  if (_pendingChanges is EqualUnmodifiableMapView) return _pendingChanges;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_pendingChanges);
}

/// Map of trackId → (tagKey → oldValue) for undo support.
 final  Map<String, Map<String, String>> _originalValues;
/// Map of trackId → (tagKey → oldValue) for undo support.
@override@JsonKey() Map<String, Map<String, String>> get originalValues {
  if (_originalValues is EqualUnmodifiableMapView) return _originalValues;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_originalValues);
}

/// Map of albumId → the artist the library had before the changes, for
/// the albums whose artist they changed.
 final  Map<String, String?> _originalArtists;
/// Map of albumId → the artist the library had before the changes, for
/// the albums whose artist they changed.
@override@JsonKey() Map<String, String?> get originalArtists {
  if (_originalArtists is EqualUnmodifiableMapView) return _originalArtists;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_originalArtists);
}

/// Number of tracks whose files are changed. Tags aren't written to MP3s,
/// so those among [pendingChanges] are not counted.
@override@JsonKey() final  int affectedTrackCount;
/// Number of albums those tracks belong to.
@override@JsonKey() final  int affectedAlbumCount;
/// Error message if status is [BatchEditStatus.error].
@override final  String? error;

/// Create a copy of BatchMetadataEditState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$BatchMetadataEditStateCopyWith<_BatchMetadataEditState> get copyWith => __$BatchMetadataEditStateCopyWithImpl<_BatchMetadataEditState>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _BatchMetadataEditState&&(identical(other.status, status) || other.status == status)&&(identical(other.progress, progress) || other.progress == progress)&&const DeepCollectionEquality().equals(other.pendingChanges, _pendingChanges)&&const DeepCollectionEquality().equals(other.originalValues, _originalValues)&&const DeepCollectionEquality().equals(other.originalArtists, _originalArtists)&&(identical(other.affectedTrackCount, affectedTrackCount) || other.affectedTrackCount == affectedTrackCount)&&(identical(other.affectedAlbumCount, affectedAlbumCount) || other.affectedAlbumCount == affectedAlbumCount)&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode {
    return Object.hash(runtimeType,status,progress,const DeepCollectionEquality().hash(_pendingChanges),const DeepCollectionEquality().hash(_originalValues),const DeepCollectionEquality().hash(_originalArtists),affectedTrackCount,affectedAlbumCount,error);
}

@override
String toString() {
    return 'BatchMetadataEditState(status: $status, progress: $progress, pendingChanges: $pendingChanges, originalValues: $originalValues, originalArtists: $originalArtists, affectedTrackCount: $affectedTrackCount, affectedAlbumCount: $affectedAlbumCount, error: $error)';
}


}

/// @nodoc
abstract mixin class _$BatchMetadataEditStateCopyWith<$Res> implements $BatchMetadataEditStateCopyWith<$Res> {
  factory _$BatchMetadataEditStateCopyWith(_BatchMetadataEditState value, $Res Function(_BatchMetadataEditState) _then) = __$BatchMetadataEditStateCopyWithImpl;
@override @useResult
$Res call({
 BatchEditStatus status, ({int done, int total,})? progress, Map<String, Map<String, String>> pendingChanges, Map<String, Map<String, String>> originalValues, Map<String, String?> originalArtists, int affectedTrackCount, int affectedAlbumCount, String? error
});




}
/// @nodoc
class __$BatchMetadataEditStateCopyWithImpl<$Res>
    implements _$BatchMetadataEditStateCopyWith<$Res> {
  __$BatchMetadataEditStateCopyWithImpl(this._self, this._then);

  final _BatchMetadataEditState _self;
  final $Res Function(_BatchMetadataEditState) _then;

/// Create a copy of BatchMetadataEditState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? status = null,Object? progress = freezed,Object? pendingChanges = null,Object? originalValues = null,Object? originalArtists = null,Object? affectedTrackCount = null,Object? affectedAlbumCount = null,Object? error = freezed,}) {
  return _then(_BatchMetadataEditState(
status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as BatchEditStatus,progress: freezed == progress ? _self.progress : progress // ignore: cast_nullable_to_non_nullable
as ({int done, int total,})?,pendingChanges: null == pendingChanges ? _self._pendingChanges : pendingChanges // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,originalValues: null == originalValues ? _self._originalValues : originalValues // ignore: cast_nullable_to_non_nullable
as Map<String, Map<String, String>>,originalArtists: null == originalArtists ? _self._originalArtists : originalArtists // ignore: cast_nullable_to_non_nullable
as Map<String, String?>,affectedTrackCount: null == affectedTrackCount ? _self.affectedTrackCount : affectedTrackCount // ignore: cast_nullable_to_non_nullable
as int,affectedAlbumCount: null == affectedAlbumCount ? _self.affectedAlbumCount : affectedAlbumCount // ignore: cast_nullable_to_non_nullable
as int,error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
