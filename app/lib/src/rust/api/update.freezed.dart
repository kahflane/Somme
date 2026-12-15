// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'update.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$UpdateStage {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'UpdateStage()';
}


}

/// @nodoc
class $UpdateStageCopyWith<$Res>  {
$UpdateStageCopyWith(UpdateStage _, $Res Function(UpdateStage) __);
}


/// Adds pattern-matching-related methods to [UpdateStage].
extension UpdateStagePatterns on UpdateStage {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( UpdateStage_Idle value)?  idle,TResult Function( UpdateStage_Downloading value)?  downloading,TResult Function( UpdateStage_Checking value)?  checking,TResult Function( UpdateStage_Ready value)?  ready,TResult Function( UpdateStage_Restarting value)?  restarting,TResult Function( UpdateStage_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case UpdateStage_Idle() when idle != null:
return idle(_that);case UpdateStage_Downloading() when downloading != null:
return downloading(_that);case UpdateStage_Checking() when checking != null:
return checking(_that);case UpdateStage_Ready() when ready != null:
return ready(_that);case UpdateStage_Restarting() when restarting != null:
return restarting(_that);case UpdateStage_Failed() when failed != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( UpdateStage_Idle value)  idle,required TResult Function( UpdateStage_Downloading value)  downloading,required TResult Function( UpdateStage_Checking value)  checking,required TResult Function( UpdateStage_Ready value)  ready,required TResult Function( UpdateStage_Restarting value)  restarting,required TResult Function( UpdateStage_Failed value)  failed,}){
final _that = this;
switch (_that) {
case UpdateStage_Idle():
return idle(_that);case UpdateStage_Downloading():
return downloading(_that);case UpdateStage_Checking():
return checking(_that);case UpdateStage_Ready():
return ready(_that);case UpdateStage_Restarting():
return restarting(_that);case UpdateStage_Failed():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( UpdateStage_Idle value)?  idle,TResult? Function( UpdateStage_Downloading value)?  downloading,TResult? Function( UpdateStage_Checking value)?  checking,TResult? Function( UpdateStage_Ready value)?  ready,TResult? Function( UpdateStage_Restarting value)?  restarting,TResult? Function( UpdateStage_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case UpdateStage_Idle() when idle != null:
return idle(_that);case UpdateStage_Downloading() when downloading != null:
return downloading(_that);case UpdateStage_Checking() when checking != null:
return checking(_that);case UpdateStage_Ready() when ready != null:
return ready(_that);case UpdateStage_Restarting() when restarting != null:
return restarting(_that);case UpdateStage_Failed() when failed != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  idle,TResult Function( int done,  int total)?  downloading,TResult Function()?  checking,TResult Function()?  ready,TResult Function()?  restarting,TResult Function( String field0)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case UpdateStage_Idle() when idle != null:
return idle();case UpdateStage_Downloading() when downloading != null:
return downloading(_that.done,_that.total);case UpdateStage_Checking() when checking != null:
return checking();case UpdateStage_Ready() when ready != null:
return ready();case UpdateStage_Restarting() when restarting != null:
return restarting();case UpdateStage_Failed() when failed != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  idle,required TResult Function( int done,  int total)  downloading,required TResult Function()  checking,required TResult Function()  ready,required TResult Function()  restarting,required TResult Function( String field0)  failed,}) {final _that = this;
switch (_that) {
case UpdateStage_Idle():
return idle();case UpdateStage_Downloading():
return downloading(_that.done,_that.total);case UpdateStage_Checking():
return checking();case UpdateStage_Ready():
return ready();case UpdateStage_Restarting():
return restarting();case UpdateStage_Failed():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  idle,TResult? Function( int done,  int total)?  downloading,TResult? Function()?  checking,TResult? Function()?  ready,TResult? Function()?  restarting,TResult? Function( String field0)?  failed,}) {final _that = this;
switch (_that) {
case UpdateStage_Idle() when idle != null:
return idle();case UpdateStage_Downloading() when downloading != null:
return downloading(_that.done,_that.total);case UpdateStage_Checking() when checking != null:
return checking();case UpdateStage_Ready() when ready != null:
return ready();case UpdateStage_Restarting() when restarting != null:
return restarting();case UpdateStage_Failed() when failed != null:
return failed(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class UpdateStage_Idle extends UpdateStage {
  const UpdateStage_Idle(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Idle);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'UpdateStage.idle()';
}


}




/// @nodoc


class UpdateStage_Downloading extends UpdateStage {
  const UpdateStage_Downloading({required this.done, required this.total}): super._();
  

 final  int done;
 final  int total;

/// Create a copy of UpdateStage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$UpdateStage_DownloadingCopyWith<UpdateStage_Downloading> get copyWith => _$UpdateStage_DownloadingCopyWithImpl<UpdateStage_Downloading>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Downloading&&(identical(other.done, done) || other.done == done)&&(identical(other.total, total) || other.total == total));
}


@override
int get hashCode => Object.hash(runtimeType,done,total);

@override
String toString() {
  return 'UpdateStage.downloading(done: $done, total: $total)';
}


}

/// @nodoc
abstract mixin class $UpdateStage_DownloadingCopyWith<$Res> implements $UpdateStageCopyWith<$Res> {
  factory $UpdateStage_DownloadingCopyWith(UpdateStage_Downloading value, $Res Function(UpdateStage_Downloading) _then) = _$UpdateStage_DownloadingCopyWithImpl;
@useResult
$Res call({
 int done, int total
});




}
/// @nodoc
class _$UpdateStage_DownloadingCopyWithImpl<$Res>
    implements $UpdateStage_DownloadingCopyWith<$Res> {
  _$UpdateStage_DownloadingCopyWithImpl(this._self, this._then);

  final UpdateStage_Downloading _self;
  final $Res Function(UpdateStage_Downloading) _then;

/// Create a copy of UpdateStage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? done = null,Object? total = null,}) {
  return _then(UpdateStage_Downloading(
done: null == done ? _self.done : done // ignore: cast_nullable_to_non_nullable
as int,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc


class UpdateStage_Checking extends UpdateStage {
  const UpdateStage_Checking(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Checking);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'UpdateStage.checking()';
}


}




/// @nodoc


class UpdateStage_Ready extends UpdateStage {
  const UpdateStage_Ready(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Ready);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'UpdateStage.ready()';
}


}




/// @nodoc


class UpdateStage_Restarting extends UpdateStage {
  const UpdateStage_Restarting(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Restarting);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'UpdateStage.restarting()';
}


}




/// @nodoc


class UpdateStage_Failed extends UpdateStage {
  const UpdateStage_Failed(this.field0): super._();
  

 final  String field0;

/// Create a copy of UpdateStage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$UpdateStage_FailedCopyWith<UpdateStage_Failed> get copyWith => _$UpdateStage_FailedCopyWithImpl<UpdateStage_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is UpdateStage_Failed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'UpdateStage.failed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $UpdateStage_FailedCopyWith<$Res> implements $UpdateStageCopyWith<$Res> {
  factory $UpdateStage_FailedCopyWith(UpdateStage_Failed value, $Res Function(UpdateStage_Failed) _then) = _$UpdateStage_FailedCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$UpdateStage_FailedCopyWithImpl<$Res>
    implements $UpdateStage_FailedCopyWith<$Res> {
  _$UpdateStage_FailedCopyWithImpl(this._self, this._then);

  final UpdateStage_Failed _self;
  final $Res Function(UpdateStage_Failed) _then;

/// Create a copy of UpdateStage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(UpdateStage_Failed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
