// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'editor.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$MdPlace {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MdPlace);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'MdPlace()';
}


}

/// @nodoc
class $MdPlaceCopyWith<$Res>  {
$MdPlaceCopyWith(MdPlace _, $Res Function(MdPlace) __);
}


/// Adds pattern-matching-related methods to [MdPlace].
extension MdPlacePatterns on MdPlace {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( MdPlace_Web value)?  web,TResult Function( MdPlace_Inline value)?  inline,TResult Function( MdPlace_File value)?  file,TResult Function( MdPlace_Blocked value)?  blocked,required TResult orElse(),}){
final _that = this;
switch (_that) {
case MdPlace_Web() when web != null:
return web(_that);case MdPlace_Inline() when inline != null:
return inline(_that);case MdPlace_File() when file != null:
return file(_that);case MdPlace_Blocked() when blocked != null:
return blocked(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( MdPlace_Web value)  web,required TResult Function( MdPlace_Inline value)  inline,required TResult Function( MdPlace_File value)  file,required TResult Function( MdPlace_Blocked value)  blocked,}){
final _that = this;
switch (_that) {
case MdPlace_Web():
return web(_that);case MdPlace_Inline():
return inline(_that);case MdPlace_File():
return file(_that);case MdPlace_Blocked():
return blocked(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( MdPlace_Web value)?  web,TResult? Function( MdPlace_Inline value)?  inline,TResult? Function( MdPlace_File value)?  file,TResult? Function( MdPlace_Blocked value)?  blocked,}){
final _that = this;
switch (_that) {
case MdPlace_Web() when web != null:
return web(_that);case MdPlace_Inline() when inline != null:
return inline(_that);case MdPlace_File() when file != null:
return file(_that);case MdPlace_Blocked() when blocked != null:
return blocked(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  web,TResult Function()?  inline,TResult Function( String path)?  file,TResult Function()?  blocked,required TResult orElse(),}) {final _that = this;
switch (_that) {
case MdPlace_Web() when web != null:
return web();case MdPlace_Inline() when inline != null:
return inline();case MdPlace_File() when file != null:
return file(_that.path);case MdPlace_Blocked() when blocked != null:
return blocked();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  web,required TResult Function()  inline,required TResult Function( String path)  file,required TResult Function()  blocked,}) {final _that = this;
switch (_that) {
case MdPlace_Web():
return web();case MdPlace_Inline():
return inline();case MdPlace_File():
return file(_that.path);case MdPlace_Blocked():
return blocked();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  web,TResult? Function()?  inline,TResult? Function( String path)?  file,TResult? Function()?  blocked,}) {final _that = this;
switch (_that) {
case MdPlace_Web() when web != null:
return web();case MdPlace_Inline() when inline != null:
return inline();case MdPlace_File() when file != null:
return file(_that.path);case MdPlace_Blocked() when blocked != null:
return blocked();case _:
  return null;

}
}

}

/// @nodoc


class MdPlace_Web extends MdPlace {
  const MdPlace_Web(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MdPlace_Web);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'MdPlace.web()';
}


}




/// @nodoc


class MdPlace_Inline extends MdPlace {
  const MdPlace_Inline(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MdPlace_Inline);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'MdPlace.inline()';
}


}




/// @nodoc


class MdPlace_File extends MdPlace {
  const MdPlace_File({required this.path}): super._();
  

 final  String path;

/// Create a copy of MdPlace
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$MdPlace_FileCopyWith<MdPlace_File> get copyWith => _$MdPlace_FileCopyWithImpl<MdPlace_File>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MdPlace_File&&(identical(other.path, path) || other.path == path));
}


@override
int get hashCode => Object.hash(runtimeType,path);

@override
String toString() {
  return 'MdPlace.file(path: $path)';
}


}

/// @nodoc
abstract mixin class $MdPlace_FileCopyWith<$Res> implements $MdPlaceCopyWith<$Res> {
  factory $MdPlace_FileCopyWith(MdPlace_File value, $Res Function(MdPlace_File) _then) = _$MdPlace_FileCopyWithImpl;
@useResult
$Res call({
 String path
});




}
/// @nodoc
class _$MdPlace_FileCopyWithImpl<$Res>
    implements $MdPlace_FileCopyWith<$Res> {
  _$MdPlace_FileCopyWithImpl(this._self, this._then);

  final MdPlace_File _self;
  final $Res Function(MdPlace_File) _then;

/// Create a copy of MdPlace
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? path = null,}) {
  return _then(MdPlace_File(
path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class MdPlace_Blocked extends MdPlace {
  const MdPlace_Blocked(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MdPlace_Blocked);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'MdPlace.blocked()';
}


}




// dart format on
