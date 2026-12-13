// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'data.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$SecretChange {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SecretChange);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SecretChange()';
}


}

/// @nodoc
class $SecretChangeCopyWith<$Res>  {
$SecretChangeCopyWith(SecretChange _, $Res Function(SecretChange) __);
}


/// Adds pattern-matching-related methods to [SecretChange].
extension SecretChangePatterns on SecretChange {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( SecretChange_Keep value)?  keep,TResult Function( SecretChange_Clear value)?  clear,TResult Function( SecretChange_Set value)?  set_,required TResult orElse(),}){
final _that = this;
switch (_that) {
case SecretChange_Keep() when keep != null:
return keep(_that);case SecretChange_Clear() when clear != null:
return clear(_that);case SecretChange_Set() when set_ != null:
return set_(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( SecretChange_Keep value)  keep,required TResult Function( SecretChange_Clear value)  clear,required TResult Function( SecretChange_Set value)  set_,}){
final _that = this;
switch (_that) {
case SecretChange_Keep():
return keep(_that);case SecretChange_Clear():
return clear(_that);case SecretChange_Set():
return set_(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( SecretChange_Keep value)?  keep,TResult? Function( SecretChange_Clear value)?  clear,TResult? Function( SecretChange_Set value)?  set_,}){
final _that = this;
switch (_that) {
case SecretChange_Keep() when keep != null:
return keep(_that);case SecretChange_Clear() when clear != null:
return clear(_that);case SecretChange_Set() when set_ != null:
return set_(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  keep,TResult Function()?  clear,TResult Function( String value)?  set_,required TResult orElse(),}) {final _that = this;
switch (_that) {
case SecretChange_Keep() when keep != null:
return keep();case SecretChange_Clear() when clear != null:
return clear();case SecretChange_Set() when set_ != null:
return set_(_that.value);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  keep,required TResult Function()  clear,required TResult Function( String value)  set_,}) {final _that = this;
switch (_that) {
case SecretChange_Keep():
return keep();case SecretChange_Clear():
return clear();case SecretChange_Set():
return set_(_that.value);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  keep,TResult? Function()?  clear,TResult? Function( String value)?  set_,}) {final _that = this;
switch (_that) {
case SecretChange_Keep() when keep != null:
return keep();case SecretChange_Clear() when clear != null:
return clear();case SecretChange_Set() when set_ != null:
return set_(_that.value);case _:
  return null;

}
}

}

/// @nodoc


class SecretChange_Keep extends SecretChange {
  const SecretChange_Keep(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SecretChange_Keep);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SecretChange.keep()';
}


}




/// @nodoc


class SecretChange_Clear extends SecretChange {
  const SecretChange_Clear(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SecretChange_Clear);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SecretChange.clear()';
}


}




/// @nodoc


class SecretChange_Set extends SecretChange {
  const SecretChange_Set({required this.value}): super._();
  

 final  String value;

/// Create a copy of SecretChange
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SecretChange_SetCopyWith<SecretChange_Set> get copyWith => _$SecretChange_SetCopyWithImpl<SecretChange_Set>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SecretChange_Set&&(identical(other.value, value) || other.value == value));
}


@override
int get hashCode => Object.hash(runtimeType,value);

@override
String toString() {
  return 'SecretChange.set_(value: $value)';
}


}

/// @nodoc
abstract mixin class $SecretChange_SetCopyWith<$Res> implements $SecretChangeCopyWith<$Res> {
  factory $SecretChange_SetCopyWith(SecretChange_Set value, $Res Function(SecretChange_Set) _then) = _$SecretChange_SetCopyWithImpl;
@useResult
$Res call({
 String value
});




}
/// @nodoc
class _$SecretChange_SetCopyWithImpl<$Res>
    implements $SecretChange_SetCopyWith<$Res> {
  _$SecretChange_SetCopyWithImpl(this._self, this._then);

  final SecretChange_Set _self;
  final $Res Function(SecretChange_Set) _then;

/// Create a copy of SecretChange
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? value = null,}) {
  return _then(SecretChange_Set(
value: null == value ? _self.value : value // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
