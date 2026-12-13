// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'automations.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$AutosEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutosEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AutosEvent()';
}


}

/// @nodoc
class $AutosEventCopyWith<$Res>  {
$AutosEventCopyWith(AutosEvent _, $Res Function(AutosEvent) __);
}


/// Adds pattern-matching-related methods to [AutosEvent].
extension AutosEventPatterns on AutosEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( AutosEvent_Runs value)?  runs,TResult Function( AutosEvent_Note value)?  note,TResult Function( AutosEvent_Screen value)?  screen,required TResult orElse(),}){
final _that = this;
switch (_that) {
case AutosEvent_Runs() when runs != null:
return runs(_that);case AutosEvent_Note() when note != null:
return note(_that);case AutosEvent_Screen() when screen != null:
return screen(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( AutosEvent_Runs value)  runs,required TResult Function( AutosEvent_Note value)  note,required TResult Function( AutosEvent_Screen value)  screen,}){
final _that = this;
switch (_that) {
case AutosEvent_Runs():
return runs(_that);case AutosEvent_Note():
return note(_that);case AutosEvent_Screen():
return screen(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( AutosEvent_Runs value)?  runs,TResult? Function( AutosEvent_Note value)?  note,TResult? Function( AutosEvent_Screen value)?  screen,}){
final _that = this;
switch (_that) {
case AutosEvent_Runs() when runs != null:
return runs(_that);case AutosEvent_Note() when note != null:
return note(_that);case AutosEvent_Screen() when screen != null:
return screen(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  runs,TResult Function( String title,  String body)?  note,TResult Function( String? who)?  screen,required TResult orElse(),}) {final _that = this;
switch (_that) {
case AutosEvent_Runs() when runs != null:
return runs();case AutosEvent_Note() when note != null:
return note(_that.title,_that.body);case AutosEvent_Screen() when screen != null:
return screen(_that.who);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  runs,required TResult Function( String title,  String body)  note,required TResult Function( String? who)  screen,}) {final _that = this;
switch (_that) {
case AutosEvent_Runs():
return runs();case AutosEvent_Note():
return note(_that.title,_that.body);case AutosEvent_Screen():
return screen(_that.who);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  runs,TResult? Function( String title,  String body)?  note,TResult? Function( String? who)?  screen,}) {final _that = this;
switch (_that) {
case AutosEvent_Runs() when runs != null:
return runs();case AutosEvent_Note() when note != null:
return note(_that.title,_that.body);case AutosEvent_Screen() when screen != null:
return screen(_that.who);case _:
  return null;

}
}

}

/// @nodoc


class AutosEvent_Runs extends AutosEvent {
  const AutosEvent_Runs(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutosEvent_Runs);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AutosEvent.runs()';
}


}




/// @nodoc


class AutosEvent_Note extends AutosEvent {
  const AutosEvent_Note({required this.title, required this.body}): super._();
  

 final  String title;
 final  String body;

/// Create a copy of AutosEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AutosEvent_NoteCopyWith<AutosEvent_Note> get copyWith => _$AutosEvent_NoteCopyWithImpl<AutosEvent_Note>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutosEvent_Note&&(identical(other.title, title) || other.title == title)&&(identical(other.body, body) || other.body == body));
}


@override
int get hashCode => Object.hash(runtimeType,title,body);

@override
String toString() {
  return 'AutosEvent.note(title: $title, body: $body)';
}


}

/// @nodoc
abstract mixin class $AutosEvent_NoteCopyWith<$Res> implements $AutosEventCopyWith<$Res> {
  factory $AutosEvent_NoteCopyWith(AutosEvent_Note value, $Res Function(AutosEvent_Note) _then) = _$AutosEvent_NoteCopyWithImpl;
@useResult
$Res call({
 String title, String body
});




}
/// @nodoc
class _$AutosEvent_NoteCopyWithImpl<$Res>
    implements $AutosEvent_NoteCopyWith<$Res> {
  _$AutosEvent_NoteCopyWithImpl(this._self, this._then);

  final AutosEvent_Note _self;
  final $Res Function(AutosEvent_Note) _then;

/// Create a copy of AutosEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? title = null,Object? body = null,}) {
  return _then(AutosEvent_Note(
title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class AutosEvent_Screen extends AutosEvent {
  const AutosEvent_Screen({this.who}): super._();
  

 final  String? who;

/// Create a copy of AutosEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AutosEvent_ScreenCopyWith<AutosEvent_Screen> get copyWith => _$AutosEvent_ScreenCopyWithImpl<AutosEvent_Screen>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AutosEvent_Screen&&(identical(other.who, who) || other.who == who));
}


@override
int get hashCode => Object.hash(runtimeType,who);

@override
String toString() {
  return 'AutosEvent.screen(who: $who)';
}


}

/// @nodoc
abstract mixin class $AutosEvent_ScreenCopyWith<$Res> implements $AutosEventCopyWith<$Res> {
  factory $AutosEvent_ScreenCopyWith(AutosEvent_Screen value, $Res Function(AutosEvent_Screen) _then) = _$AutosEvent_ScreenCopyWithImpl;
@useResult
$Res call({
 String? who
});




}
/// @nodoc
class _$AutosEvent_ScreenCopyWithImpl<$Res>
    implements $AutosEvent_ScreenCopyWith<$Res> {
  _$AutosEvent_ScreenCopyWithImpl(this._self, this._then);

  final AutosEvent_Screen _self;
  final $Res Function(AutosEvent_Screen) _then;

/// Create a copy of AutosEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? who = freezed,}) {
  return _then(AutosEvent_Screen(
who: freezed == who ? _self.who : who // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
