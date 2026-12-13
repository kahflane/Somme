// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'terminal.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$PickAct {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PickAct);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PickAct()';
}


}

/// @nodoc
class $PickActCopyWith<$Res>  {
$PickActCopyWith(PickAct _, $Res Function(PickAct) __);
}


/// Adds pattern-matching-related methods to [PickAct].
extension PickActPatterns on PickAct {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( PickAct_Run value)?  run,TResult Function( PickAct_Open value)?  open,TResult Function( PickAct_Ask value)?  ask,TResult Function( PickAct_Nothing value)?  nothing,required TResult orElse(),}){
final _that = this;
switch (_that) {
case PickAct_Run() when run != null:
return run(_that);case PickAct_Open() when open != null:
return open(_that);case PickAct_Ask() when ask != null:
return ask(_that);case PickAct_Nothing() when nothing != null:
return nothing(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( PickAct_Run value)  run,required TResult Function( PickAct_Open value)  open,required TResult Function( PickAct_Ask value)  ask,required TResult Function( PickAct_Nothing value)  nothing,}){
final _that = this;
switch (_that) {
case PickAct_Run():
return run(_that);case PickAct_Open():
return open(_that);case PickAct_Ask():
return ask(_that);case PickAct_Nothing():
return nothing(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( PickAct_Run value)?  run,TResult? Function( PickAct_Open value)?  open,TResult? Function( PickAct_Ask value)?  ask,TResult? Function( PickAct_Nothing value)?  nothing,}){
final _that = this;
switch (_that) {
case PickAct_Run() when run != null:
return run(_that);case PickAct_Open() when open != null:
return open(_that);case PickAct_Ask() when ask != null:
return ask(_that);case PickAct_Nothing() when nothing != null:
return nothing(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String command)?  run,TResult Function( String path)?  open,TResult Function( PickAsk ask)?  ask,TResult Function()?  nothing,required TResult orElse(),}) {final _that = this;
switch (_that) {
case PickAct_Run() when run != null:
return run(_that.command);case PickAct_Open() when open != null:
return open(_that.path);case PickAct_Ask() when ask != null:
return ask(_that.ask);case PickAct_Nothing() when nothing != null:
return nothing();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String command)  run,required TResult Function( String path)  open,required TResult Function( PickAsk ask)  ask,required TResult Function()  nothing,}) {final _that = this;
switch (_that) {
case PickAct_Run():
return run(_that.command);case PickAct_Open():
return open(_that.path);case PickAct_Ask():
return ask(_that.ask);case PickAct_Nothing():
return nothing();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String command)?  run,TResult? Function( String path)?  open,TResult? Function( PickAsk ask)?  ask,TResult? Function()?  nothing,}) {final _that = this;
switch (_that) {
case PickAct_Run() when run != null:
return run(_that.command);case PickAct_Open() when open != null:
return open(_that.path);case PickAct_Ask() when ask != null:
return ask(_that.ask);case PickAct_Nothing() when nothing != null:
return nothing();case _:
  return null;

}
}

}

/// @nodoc


class PickAct_Run extends PickAct {
  const PickAct_Run({required this.command}): super._();
  

 final  String command;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PickAct_RunCopyWith<PickAct_Run> get copyWith => _$PickAct_RunCopyWithImpl<PickAct_Run>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PickAct_Run&&(identical(other.command, command) || other.command == command));
}


@override
int get hashCode => Object.hash(runtimeType,command);

@override
String toString() {
  return 'PickAct.run(command: $command)';
}


}

/// @nodoc
abstract mixin class $PickAct_RunCopyWith<$Res> implements $PickActCopyWith<$Res> {
  factory $PickAct_RunCopyWith(PickAct_Run value, $Res Function(PickAct_Run) _then) = _$PickAct_RunCopyWithImpl;
@useResult
$Res call({
 String command
});




}
/// @nodoc
class _$PickAct_RunCopyWithImpl<$Res>
    implements $PickAct_RunCopyWith<$Res> {
  _$PickAct_RunCopyWithImpl(this._self, this._then);

  final PickAct_Run _self;
  final $Res Function(PickAct_Run) _then;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? command = null,}) {
  return _then(PickAct_Run(
command: null == command ? _self.command : command // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PickAct_Open extends PickAct {
  const PickAct_Open({required this.path}): super._();
  

 final  String path;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PickAct_OpenCopyWith<PickAct_Open> get copyWith => _$PickAct_OpenCopyWithImpl<PickAct_Open>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PickAct_Open&&(identical(other.path, path) || other.path == path));
}


@override
int get hashCode => Object.hash(runtimeType,path);

@override
String toString() {
  return 'PickAct.open(path: $path)';
}


}

/// @nodoc
abstract mixin class $PickAct_OpenCopyWith<$Res> implements $PickActCopyWith<$Res> {
  factory $PickAct_OpenCopyWith(PickAct_Open value, $Res Function(PickAct_Open) _then) = _$PickAct_OpenCopyWithImpl;
@useResult
$Res call({
 String path
});




}
/// @nodoc
class _$PickAct_OpenCopyWithImpl<$Res>
    implements $PickAct_OpenCopyWith<$Res> {
  _$PickAct_OpenCopyWithImpl(this._self, this._then);

  final PickAct_Open _self;
  final $Res Function(PickAct_Open) _then;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? path = null,}) {
  return _then(PickAct_Open(
path: null == path ? _self.path : path // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PickAct_Ask extends PickAct {
  const PickAct_Ask({required this.ask}): super._();
  

 final  PickAsk ask;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PickAct_AskCopyWith<PickAct_Ask> get copyWith => _$PickAct_AskCopyWithImpl<PickAct_Ask>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PickAct_Ask&&(identical(other.ask, ask) || other.ask == ask));
}


@override
int get hashCode => Object.hash(runtimeType,ask);

@override
String toString() {
  return 'PickAct.ask(ask: $ask)';
}


}

/// @nodoc
abstract mixin class $PickAct_AskCopyWith<$Res> implements $PickActCopyWith<$Res> {
  factory $PickAct_AskCopyWith(PickAct_Ask value, $Res Function(PickAct_Ask) _then) = _$PickAct_AskCopyWithImpl;
@useResult
$Res call({
 PickAsk ask
});




}
/// @nodoc
class _$PickAct_AskCopyWithImpl<$Res>
    implements $PickAct_AskCopyWith<$Res> {
  _$PickAct_AskCopyWithImpl(this._self, this._then);

  final PickAct_Ask _self;
  final $Res Function(PickAct_Ask) _then;

/// Create a copy of PickAct
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? ask = null,}) {
  return _then(PickAct_Ask(
ask: null == ask ? _self.ask : ask // ignore: cast_nullable_to_non_nullable
as PickAsk,
  ));
}


}

/// @nodoc


class PickAct_Nothing extends PickAct {
  const PickAct_Nothing(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PickAct_Nothing);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PickAct.nothing()';
}


}




// dart format on
