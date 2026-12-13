import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../core/core.dart';
import '../src/rust/api/open_with.dart' as ow;

/// Opening files and folders in Somme from outside it: "Open With" in
/// Finder, Explorer or a file manager, a drop on the app's icon, or
/// `Somme <path>` in a shell.
class OpenWith {
  OpenWith._();
  static final instance = OpenWith._();

  /// The Mac says here what it asks Somme to open.
  static const _channel = MethodChannel('somme/open');
  bool _started = false;

  /// Starts to listen, and opens what the app was started with.
  Future<void> start(List<String> args) async {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _open(_strings(call.arguments));
    });
    _open(fromArgs(args));
    if (!Platform.isMacOS) return;
    try {
      // What the Mac asked for before the app could listen.
      _open(_strings(await _channel.invokeMethod<Object?>('waiting')));
    } on Object {
      // No one answers in a test of one screen. Nothing was asked for then.
    }
  }

  bool _listening = false;

  /// Takes what copies of Somme started later are asked to open: only one
  /// Somme opens the database, so they hand it over and quit. Asked once the
  /// core runs.
  void listen() {
    if (_listening) return;
    _listening = true;
    try {
      ow.openListen().listen((paths) {
        _open(paths);
        // A test's window stays where it is.
        if (!core.testing) unawaited(_toFront());
      });
    } on Object {
      // Without the link, a later copy says the database is in use.
    }
  }

  Future<void> _toFront() async {
    try {
      await windowManager.show();
      await windowManager.focus();
    } on Object {
      // It opened the paths all the same.
    }
  }

  /// Whether Somme asks before it goes in the system's "Open With". The
  /// Mac app says by itself what it opens.
  static bool get asks => ow.openWithAsks();

  /// What was last done for "Open With", so only a change is done again.
  bool? _applied;
  bool _applying = false;

  /// Puts Somme in "Open With", or takes it out, when the setting changed.
  Future<void> sync() async {
    if (!asks) return;
    final wanted = core.settings['openWith'];
    if (wanted is! bool || _applying || _applied == wanted) return;
    _applying = true;
    try {
      await ow.openWithApply(on_: wanted);
    } on Object catch (e) {
      core.notes.show('Could not ${wanted ? 'add Somme to' : 'take Somme out of'} Open With. ${sayError(e)}', bad: true);
    }
    // Tried once. The next start tries again.
    _applied = wanted;
    _applying = false;
    // The setting may have changed meanwhile.
    unawaited(sync());
  }

  static List<String> _strings(Object? list) => [
    if (list is List)
      for (final item in list)
        if (item is String) item,
  ];

  void _open(List<String> paths) {
    if (paths.isNotEmpty) core.work.openPaths(paths);
  }

  /// Paths given on the command line, made whole. Options are left out, and
  /// so is anything that is not there: some systems add words of their own.
  static List<String> fromArgs(List<String> args, {String? here}) {
    final from = here ?? Directory.current.path;
    return [
      for (final arg in args)
        if (arg.isNotEmpty && !arg.startsWith('-'))
          if (_whole(arg, from) case final path when FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) path,
    ];
  }

  static String _whole(String path, String here) {
    final whole = File(path).isAbsolute ? path : '$here${Platform.pathSeparator}$path';
    return File(whole).absolute.path;
  }
}
