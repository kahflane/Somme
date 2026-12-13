// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'files.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$Place {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Place);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'Place()';
}


}

/// @nodoc
class $PlaceCopyWith<$Res>  {
$PlaceCopyWith(Place _, $Res Function(Place) __);
}


/// Adds pattern-matching-related methods to [Place].
extension PlacePatterns on Place {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( Place_Local value)?  local,TResult Function( Place_Remote value)?  remote,required TResult orElse(),}){
final _that = this;
switch (_that) {
case Place_Local() when local != null:
return local(_that);case Place_Remote() when remote != null:
return remote(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( Place_Local value)  local,required TResult Function( Place_Remote value)  remote,}){
final _that = this;
switch (_that) {
case Place_Local():
return local(_that);case Place_Remote():
return remote(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( Place_Local value)?  local,TResult? Function( Place_Remote value)?  remote,}){
final _that = this;
switch (_that) {
case Place_Local() when local != null:
return local(_that);case Place_Remote() when remote != null:
return remote(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  local,TResult Function( String session)?  remote,required TResult orElse(),}) {final _that = this;
switch (_that) {
case Place_Local() when local != null:
return local();case Place_Remote() when remote != null:
return remote(_that.session);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  local,required TResult Function( String session)  remote,}) {final _that = this;
switch (_that) {
case Place_Local():
return local();case Place_Remote():
return remote(_that.session);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  local,TResult? Function( String session)?  remote,}) {final _that = this;
switch (_that) {
case Place_Local() when local != null:
return local();case Place_Remote() when remote != null:
return remote(_that.session);case _:
  return null;

}
}

}

/// @nodoc


class Place_Local extends Place {
  const Place_Local(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Place_Local);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'Place.local()';
}


}




/// @nodoc


class Place_Remote extends Place {
  const Place_Remote({required this.session}): super._();
  

 final  String session;

/// Create a copy of Place
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$Place_RemoteCopyWith<Place_Remote> get copyWith => _$Place_RemoteCopyWithImpl<Place_Remote>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Place_Remote&&(identical(other.session, session) || other.session == session));
}


@override
int get hashCode => Object.hash(runtimeType,session);

@override
String toString() {
  return 'Place.remote(session: $session)';
}


}

/// @nodoc
abstract mixin class $Place_RemoteCopyWith<$Res> implements $PlaceCopyWith<$Res> {
  factory $Place_RemoteCopyWith(Place_Remote value, $Res Function(Place_Remote) _then) = _$Place_RemoteCopyWithImpl;
@useResult
$Res call({
 String session
});




}
/// @nodoc
class _$Place_RemoteCopyWithImpl<$Res>
    implements $Place_RemoteCopyWith<$Res> {
  _$Place_RemoteCopyWithImpl(this._self, this._then);

  final Place_Remote _self;
  final $Res Function(Place_Remote) _then;

/// Create a copy of Place
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? session = null,}) {
  return _then(Place_Remote(
session: null == session ? _self.session : session // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
