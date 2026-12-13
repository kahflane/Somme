import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../platform/native.dart';
import '../../src/rust/api/automations.dart' as au;

/// A flow of steps, as the JSON it is saved as. Fields a flow leaves out
/// have their usual value, so every read here gives one.
class FlowDoc {
  FlowDoc(this.j);
  factory FlowDoc.parse(String document) => FlowDoc(jsonDecode(document) as Map<String, dynamic>);

  final Map<String, dynamic> j;

  String get id => (j['id'] as String?) ?? '';
  set id(String value) => j['id'] = value;
  String get name => (j['name'] as String?) ?? '';
  set name(String value) => j['name'] = value;
  String get description => (j['description'] as String?) ?? '';

  Map<String, dynamic> get start => (j['start'] ??= <String, dynamic>{'missed': 'run_once', 'agents': false}) as Map<String, dynamic>;

  /// Cron, like `0 * * * *`. Null: only by hand or by an agent.
  String? get schedule => start['schedule'] as String?;
  bool get agents => start['agents'] == true;

  List<dynamic> get inputs => (j['inputs'] ??= <dynamic>[]) as List<dynamic>;
  List<dynamic> get nodes => (j['nodes'] ??= <dynamic>[]) as List<dynamic>;
  List<dynamic> get edges => (j['edges'] ??= <dynamic>[]) as List<dynamic>;
  Map<String, dynamic> get plan => (j['plan'] as Map<String, dynamic>?) ?? const {};
  Map<String, dynamic> get scope => (j['scope'] as Map<String, dynamic>?) ?? const {};

  Map<String, dynamic>? node(String id) {
    for (final node in nodes) {
      if ((node as Map<String, dynamic>)['id'] == id) return node;
    }
    return null;
  }

  String encode() => jsonEncode(j);
  FlowDoc copy() => FlowDoc.parse(encode());
}

/// Where a step sits on the canvas, at 100%.
Offset stepAt(Map<String, dynamic> node) {
  final at = node['at'];
  if (at is List && at.length == 2) return Offset((at[0] as num).toDouble(), (at[1] as num).toDouble());
  return Offset.zero;
}

/// One run of a flow, as the core tells it.
class Run {
  Run(this.j);
  final Map<String, dynamic> j;

  Map<String, dynamic> get _head => j['head'] as Map<String, dynamic>;
  String get id => _head['id'] as String;
  String get automationId => _head['automation_id'] as String;

  /// Who started it: You, Schedule, or an agent's name.
  String get by => (j['by_words'] as String?) ?? '';
  Map<String, dynamic> get inputs => (_head['inputs'] as Map<String, dynamic>?) ?? const {};

  /// When it started and ended, in milliseconds since 1970. 0: not yet.
  int get started => (j['started'] as num?)?.toInt() ?? 0;
  int? get ended => (j['ended'] as num?)?.toInt();

  /// `running`, `ok`, `failed` or `cancelled`.
  String get status => (j['status'] as String?) ?? 'running';
  String? get error => j['error'] as String?;

  /// It is going now. A run Somme closed on still says `running`.
  bool get live => j['live'] == true;

  Map<String, dynamic> get steps => (j['steps'] as Map<String, dynamic>?) ?? const {};
  StepRun? step(String id) {
    final step = steps[id];
    return step is Map<String, dynamic> ? StepRun(step) : null;
  }
}

/// What one step did in a run.
class StepRun {
  StepRun(this.j);
  final Map<String, dynamic> j;

  /// `running`, `done`, `failed` or `skipped`.
  String get status => (j['status'] as String?) ?? 'running';
  int? get started => (j['started'] as num?)?.toInt();
  int? get ended => (j['ended'] as num?)?.toInt();
  int get attempt => (j['attempt'] as num?)?.toInt() ?? 1;

  /// The way out it took, like `yes`.
  String? get port => j['port'] as String?;

  /// One text to show: its output, or why it failed.
  String get summary => (j['summary'] as String?) ?? '';
  dynamic get result => j['result'];
  List<String> get notes => [for (final note in (j['notes'] as List?) ?? const []) '$note'];
}

/// A saved flow.
class Saved {
  Saved(this.id, this.flow, this.updatedAt);
  final String id;
  final FlowDoc flow;
  final int updatedAt;
}

/// How a run went, in a word.
String runWord(String status) => switch (status) {
  'running' => 'Running',
  'ok' => 'Done',
  'failed' => 'Failed',
  _ => 'Stopped',
};

/// Milliseconds as a short time, like `1.2 s` or `3 min`.
String took(int ms) {
  if (ms < 1000) return '$ms ms';
  if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)} s';
  return '${ms ~/ 60000} min';
}

/// The saved automations, their newest runs, and what steps there are.
class AutomationsModel extends ChangeNotifier {
  List<Saved> saved = const [];

  /// Saved ones that could not be read, like from a newer Somme.
  int unreadable = 0;

  /// False until the saved ones were read once.
  bool loaded = false;

  /// The newest run of each automation, by automation id.
  Map<String, Run> latest = const {};

  /// The vault values' names, once read. Values are never kept here.
  List<String>? vaultNames;

  List<au.AutoKindDto> kinds = const [];
  List<au.AutoTestDto> tests = const [];

  /// Goes up with every step of every run, so open pages read runs again.
  final runsChanged = ValueNotifier<int>(0);

  /// The agent that uses the screen now.
  final screenUser = ValueNotifier<String?>(null);

  StreamSubscription<au.AutosEvent>? _events;

  /// Starts listening. One stream for the whole life of the app.
  void start() {
    _events ??= au.autosEvents().listen(_on);
    try {
      tests = au.autoTests();
    } on Object {
      tests = const [];
    }
  }

  void _on(au.AutosEvent event) {
    switch (event) {
      case au.AutosEvent_Runs():
        _readLatest();
        runsChanged.value++;
        notifyListeners();
      case au.AutosEvent_Note(:final title, :final body):
        core.notes.show(body.trim().isEmpty ? title : '$title: ${body.trim()}');
        Native.notify(title, body.trim());
      case au.AutosEvent_Screen(:final who):
        screenUser.value = who;
        // The bar floats over every app; its Stop takes the screen back.
        Native.onStopScreen = au.autoScreenStop;
        Native.screenBar(who);
    }
  }

  void _readLatest() {
    try {
      final all = jsonDecode(au.autosLatest()) as Map<String, dynamic>;
      latest = {for (final entry in all.entries) entry.key: Run(entry.value as Map<String, dynamic>)};
    } on Object {
      // The core is still starting.
    }
  }

  au.AutoKindDto? kind(String? type) {
    for (final kind in kinds) {
      if (kind.kind == type) return kind;
    }
    return null;
  }

  /// The ways out of a step of this kind.
  List<String> ports(String? type) => kind(type)?.ports ?? const ['ok'];

  /// Reads the kinds of step again: AI kinds follow the settings.
  void readKinds() {
    try {
      kinds = au.autoKinds();
    } on Object {
      // The core is still starting.
    }
  }

  /// Reads the saved automations, their runs, and the vault values' names.
  Future<void> reload() async {
    readKinds();
    try {
      final all = await au.autosList();
      saved = [for (final one in all.saved) Saved(one.id, FlowDoc.parse(one.document), one.updatedAt.toInt())];
      unreadable = all.unreadable;
      loaded = true;
    } on Object {
      // A locked vault can't open them. It is read again once it opens.
    }
    _readLatest();
    notifyListeners();
    await readVault();
  }

  Future<void> readVault() async {
    try {
      vaultNames = await au.autoVaultNames();
    } on Object {
      vaultNames = null;
    }
    notifyListeners();
  }

  Saved? get(String id) {
    for (final one in saved) {
      if (one.id == id) return one;
    }
    return null;
  }

  /// Saves a flow, new or changed, and gives back its id.
  Future<String> save(FlowDoc flow) async {
    final id = await au.autoSave(document: flow.encode());
    await reload();
    return id;
  }

  Future<void> delete(String id) async {
    await au.autoDelete(id: id);
    await reload();
  }

  /// A name no saved automation has: [base], or [base] with a number.
  String freeName(String base) {
    bool taken(String name) => saved.any((one) => one.flow.name == name);
    if (!taken(base)) return base;
    for (var n = 2; ; n++) {
      if (!taken('$base $n')) return '$base $n';
    }
  }

  /// Past runs of one automation, newest first.
  List<Run> runs(String id) {
    try {
      return [for (final run in jsonDecode(au.autoRuns(id: id)) as List) Run(run as Map<String, dynamic>)];
    } on Object {
      return const [];
    }
  }
}

final automations = AutomationsModel();
