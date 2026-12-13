// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'board.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$BoardAiEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BoardAiEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'BoardAiEvent()';
}


}

/// @nodoc
class $BoardAiEventCopyWith<$Res>  {
$BoardAiEventCopyWith(BoardAiEvent _, $Res Function(BoardAiEvent) __);
}


/// Adds pattern-matching-related methods to [BoardAiEvent].
extension BoardAiEventPatterns on BoardAiEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( BoardAiEvent_Text value)?  text,TResult Function( BoardAiEvent_Done value)?  done,TResult Function( BoardAiEvent_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case BoardAiEvent_Text() when text != null:
return text(_that);case BoardAiEvent_Done() when done != null:
return done(_that);case BoardAiEvent_Failed() when failed != null:
return failed(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( BoardAiEvent_Text value)  text,required TResult Function( BoardAiEvent_Done value)  done,required TResult Function( BoardAiEvent_Failed value)  failed,}){
final _that = this;
switch (_that) {
case BoardAiEvent_Text():
return text(_that);case BoardAiEvent_Done():
return done(_that);case BoardAiEvent_Failed():
return failed(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( BoardAiEvent_Text value)?  text,TResult? Function( BoardAiEvent_Done value)?  done,TResult? Function( BoardAiEvent_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case BoardAiEvent_Text() when text != null:
return text(_that);case BoardAiEvent_Done() when done != null:
return done(_that);case BoardAiEvent_Failed() when failed != null:
return failed(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  text,TResult Function()?  done,TResult Function( String field0)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case BoardAiEvent_Text() when text != null:
return text(_that.field0);case BoardAiEvent_Done() when done != null:
return done();case BoardAiEvent_Failed() when failed != null:
return failed(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  text,required TResult Function()  done,required TResult Function( String field0)  failed,}) {final _that = this;
switch (_that) {
case BoardAiEvent_Text():
return text(_that.field0);case BoardAiEvent_Done():
return done();case BoardAiEvent_Failed():
return failed(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  text,TResult? Function()?  done,TResult? Function( String field0)?  failed,}) {final _that = this;
switch (_that) {
case BoardAiEvent_Text() when text != null:
return text(_that.field0);case BoardAiEvent_Done() when done != null:
return done();case BoardAiEvent_Failed() when failed != null:
return failed(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class BoardAiEvent_Text extends BoardAiEvent {
  const BoardAiEvent_Text(this.field0): super._();
  

 final  String field0;

/// Create a copy of BoardAiEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BoardAiEvent_TextCopyWith<BoardAiEvent_Text> get copyWith => _$BoardAiEvent_TextCopyWithImpl<BoardAiEvent_Text>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BoardAiEvent_Text&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'BoardAiEvent.text(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $BoardAiEvent_TextCopyWith<$Res> implements $BoardAiEventCopyWith<$Res> {
  factory $BoardAiEvent_TextCopyWith(BoardAiEvent_Text value, $Res Function(BoardAiEvent_Text) _then) = _$BoardAiEvent_TextCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$BoardAiEvent_TextCopyWithImpl<$Res>
    implements $BoardAiEvent_TextCopyWith<$Res> {
  _$BoardAiEvent_TextCopyWithImpl(this._self, this._then);

  final BoardAiEvent_Text _self;
  final $Res Function(BoardAiEvent_Text) _then;

/// Create a copy of BoardAiEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(BoardAiEvent_Text(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class BoardAiEvent_Done extends BoardAiEvent {
  const BoardAiEvent_Done(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BoardAiEvent_Done);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'BoardAiEvent.done()';
}


}




/// @nodoc


class BoardAiEvent_Failed extends BoardAiEvent {
  const BoardAiEvent_Failed(this.field0): super._();
  

 final  String field0;

/// Create a copy of BoardAiEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BoardAiEvent_FailedCopyWith<BoardAiEvent_Failed> get copyWith => _$BoardAiEvent_FailedCopyWithImpl<BoardAiEvent_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BoardAiEvent_Failed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'BoardAiEvent.failed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $BoardAiEvent_FailedCopyWith<$Res> implements $BoardAiEventCopyWith<$Res> {
  factory $BoardAiEvent_FailedCopyWith(BoardAiEvent_Failed value, $Res Function(BoardAiEvent_Failed) _then) = _$BoardAiEvent_FailedCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$BoardAiEvent_FailedCopyWithImpl<$Res>
    implements $BoardAiEvent_FailedCopyWith<$Res> {
  _$BoardAiEvent_FailedCopyWithImpl(this._self, this._then);

  final BoardAiEvent_Failed _self;
  final $Res Function(BoardAiEvent_Failed) _then;

/// Create a copy of BoardAiEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(BoardAiEvent_Failed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
