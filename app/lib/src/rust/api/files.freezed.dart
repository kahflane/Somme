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

/// @nodoc
mixin _$SendEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SendEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SendEvent()';
}


}

/// @nodoc
class $SendEventCopyWith<$Res>  {
$SendEventCopyWith(SendEvent _, $Res Function(SendEvent) __);
}


/// Adds pattern-matching-related methods to [SendEvent].
extension SendEventPatterns on SendEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( SendEvent_Moved value)?  moved,TResult Function( SendEvent_Done value)?  done,TResult Function( SendEvent_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case SendEvent_Moved() when moved != null:
return moved(_that);case SendEvent_Done() when done != null:
return done(_that);case SendEvent_Failed() when failed != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( SendEvent_Moved value)  moved,required TResult Function( SendEvent_Done value)  done,required TResult Function( SendEvent_Failed value)  failed,}){
final _that = this;
switch (_that) {
case SendEvent_Moved():
return moved(_that);case SendEvent_Done():
return done(_that);case SendEvent_Failed():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( SendEvent_Moved value)?  moved,TResult? Function( SendEvent_Done value)?  done,TResult? Function( SendEvent_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case SendEvent_Moved() when moved != null:
return moved(_that);case SendEvent_Done() when done != null:
return done(_that);case SendEvent_Failed() when failed != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( int bytes)?  moved,TResult Function()?  done,TResult Function( String kind,  String message)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case SendEvent_Moved() when moved != null:
return moved(_that.bytes);case SendEvent_Done() when done != null:
return done();case SendEvent_Failed() when failed != null:
return failed(_that.kind,_that.message);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( int bytes)  moved,required TResult Function()  done,required TResult Function( String kind,  String message)  failed,}) {final _that = this;
switch (_that) {
case SendEvent_Moved():
return moved(_that.bytes);case SendEvent_Done():
return done();case SendEvent_Failed():
return failed(_that.kind,_that.message);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( int bytes)?  moved,TResult? Function()?  done,TResult? Function( String kind,  String message)?  failed,}) {final _that = this;
switch (_that) {
case SendEvent_Moved() when moved != null:
return moved(_that.bytes);case SendEvent_Done() when done != null:
return done();case SendEvent_Failed() when failed != null:
return failed(_that.kind,_that.message);case _:
  return null;

}
}

}

/// @nodoc


class SendEvent_Moved extends SendEvent {
  const SendEvent_Moved({required this.bytes}): super._();
  

 final  int bytes;

/// Create a copy of SendEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SendEvent_MovedCopyWith<SendEvent_Moved> get copyWith => _$SendEvent_MovedCopyWithImpl<SendEvent_Moved>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SendEvent_Moved&&(identical(other.bytes, bytes) || other.bytes == bytes));
}


@override
int get hashCode => Object.hash(runtimeType,bytes);

@override
String toString() {
  return 'SendEvent.moved(bytes: $bytes)';
}


}

/// @nodoc
abstract mixin class $SendEvent_MovedCopyWith<$Res> implements $SendEventCopyWith<$Res> {
  factory $SendEvent_MovedCopyWith(SendEvent_Moved value, $Res Function(SendEvent_Moved) _then) = _$SendEvent_MovedCopyWithImpl;
@useResult
$Res call({
 int bytes
});




}
/// @nodoc
class _$SendEvent_MovedCopyWithImpl<$Res>
    implements $SendEvent_MovedCopyWith<$Res> {
  _$SendEvent_MovedCopyWithImpl(this._self, this._then);

  final SendEvent_Moved _self;
  final $Res Function(SendEvent_Moved) _then;

/// Create a copy of SendEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? bytes = null,}) {
  return _then(SendEvent_Moved(
bytes: null == bytes ? _self.bytes : bytes // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc


class SendEvent_Done extends SendEvent {
  const SendEvent_Done(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SendEvent_Done);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'SendEvent.done()';
}


}




/// @nodoc


class SendEvent_Failed extends SendEvent {
  const SendEvent_Failed({required this.kind, required this.message}): super._();
  

 final  String kind;
 final  String message;

/// Create a copy of SendEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SendEvent_FailedCopyWith<SendEvent_Failed> get copyWith => _$SendEvent_FailedCopyWithImpl<SendEvent_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SendEvent_Failed&&(identical(other.kind, kind) || other.kind == kind)&&(identical(other.message, message) || other.message == message));
}


@override
int get hashCode => Object.hash(runtimeType,kind,message);

@override
String toString() {
  return 'SendEvent.failed(kind: $kind, message: $message)';
}


}

/// @nodoc
abstract mixin class $SendEvent_FailedCopyWith<$Res> implements $SendEventCopyWith<$Res> {
  factory $SendEvent_FailedCopyWith(SendEvent_Failed value, $Res Function(SendEvent_Failed) _then) = _$SendEvent_FailedCopyWithImpl;
@useResult
$Res call({
 String kind, String message
});




}
/// @nodoc
class _$SendEvent_FailedCopyWithImpl<$Res>
    implements $SendEvent_FailedCopyWith<$Res> {
  _$SendEvent_FailedCopyWithImpl(this._self, this._then);

  final SendEvent_Failed _self;
  final $Res Function(SendEvent_Failed) _then;

/// Create a copy of SendEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? kind = null,Object? message = null,}) {
  return _then(SendEvent_Failed(
kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as String,message: null == message ? _self.message : message // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
