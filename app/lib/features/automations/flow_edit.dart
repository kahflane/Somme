import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/auto_chat.dart' as ac;
import '../../src/rust/api/automations.dart' as au;
import 'automations_model.dart';
import 'flow_chat.dart';

/// The size of a step's card on the canvas, at 100%.
const stepWidth = 240.0, stepHeight = 84.0;

/// What is picked on the canvas.
sealed class Picked {
  const Picked();
}

class PickedNothing extends Picked {
  const PickedNothing();
}

class PickedStep extends Picked {
  const PickedStep(this.id);
  final String id;

  @override
  bool operator ==(Object other) => other is PickedStep && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class PickedLine extends Picked {
  const PickedLine(this.index);
  final int index;

  @override
  bool operator ==(Object other) => other is PickedLine && other.index == index;
  @override
  int get hashCode => index.hashCode;
}

IconData kindIcon(String? type) => switch (type) {
  'command' => LucideIcons300.server,
  'local' => LucideIcons300.laptop,
  'if' => LucideIcons300.split,
  'wait' => LucideIcons300.timer,
  'notify' => LucideIcons300.bell,
  'decide' => LucideIcons300.circleQuestionMark,
  'write' => LucideIcons300.filePen,
  'copy' => LucideIcons300.arrowUpDown,
  'ask' => LucideIcons300.hand,
  'http' => LucideIcons300.globe,
  'tls' => LucideIcons300.shieldCheck,
  'dns' => LucideIcons300.network,
  'agent' => LucideIcons300.bot,
  _ => LucideIcons300.circle,
};

String _text(Object? value) => value is String ? value : '';
String _firstLine(Object? value) {
  for (final line in _text(value).split('\n')) {
    if (line.trim().isNotEmpty) return line.trim();
  }
  return '';
}

/// A step's name: its own, or its kind's.
String stepTitle(Map<String, dynamic> node) {
  final label = _text(node['label']).trim();
  return label.isNotEmpty ? label : (automations.kind(node['type'] as String?)?.name ?? 'Step');
}

/// The names of the servers a step picked.
List<String> pickedServers(Object? pick) {
  if (pick is! Map) return const [];
  final names = <String>[];
  for (final id in (pick['ids'] as List?) ?? const []) {
    var name = 'a removed server';
    for (final host in core.library.hosts) {
      if (host.id == id) name = host.label;
    }
    names.add(name);
  }
  for (final name in (pick['names'] as List?) ?? const []) {
    names.add('$name');
  }
  final tag = _text(pick['tag']).trim();
  if (tag.isNotEmpty) names.add('#$tag');
  return names;
}

/// One line of what a step does, for its card.
String stepLine(Map<String, dynamic> node) {
  switch (node['type']) {
    case 'command':
      final names = pickedServers(node['hosts']);
      final command = _firstLine(node['command']);
      if (names.isEmpty) return command.isEmpty ? '' : 'No servers · $command';
      return command.isEmpty ? names.join(', ') : '${names.join(', ')} · $command';
    case 'local':
      return _firstLine(node['command']);
    case 'if':
      final value = _firstLine(node['value']);
      if (value.isEmpty) return '';
      final test = automations.tests.where((test) => test.value == node['test']).firstOrNull;
      if (test == null) return value;
      return test.needsAgainst ? '$value ${test.words} ${_text(node['against'])}' : '$value ${test.words}';
    case 'wait':
      final seconds = (node['seconds'] as num?)?.toInt() ?? 0;
      if (seconds == 1) return '1 second';
      if (seconds == 60) return '1 minute';
      return seconds % 60 == 0 ? '${seconds ~/ 60} minutes' : '$seconds seconds';
    case 'notify':
      return _firstLine(node['title']);
    case 'decide':
      return _firstLine(node['yes_no']);
    case 'write':
      return _firstLine(node['prompt']);
    case 'copy':
      final servers = pickedServers(node['host']);
      final server = servers.isEmpty ? 'No server' : servers.first;
      final local = _text(node['local']), remote = _text(node['remote']);
      return node['direction'] == 'download' ? '$server · $remote → $local' : '$server · $local → $remote';
    case 'ask':
      return _firstLine(node['title']);
    case 'http':
      final url = _text(node['url']).trim();
      return url.isEmpty ? '' : '${_text(node['method']).isEmpty ? 'GET' : _text(node['method']).toUpperCase()} $url';
    case 'tls':
      final host = _text(node['host']).trim();
      final port = (node['port'] as num?)?.toInt() ?? 443;
      return port == 443 ? host : '$host:$port';
    case 'dns':
      final name = _text(node['name']).trim();
      return name.isEmpty ? '' : '${_text(node['record']).isEmpty ? 'A' : _text(node['record']).toUpperCase()} $name';
    case 'agent':
      return _firstLine(node['goal']);
  }
  return '';
}

/// One automation being changed: the flow as it is on screen, what is
/// picked, and its runs. Changes are saved a moment after the last one.
class FlowEdit extends ChangeNotifier {
  FlowEdit(Saved saved) : draft = saved.flow.copy() {
    _saved = draft.encode();
    // An empty flow starts in the chat, when it can be used.
    if (draft.nodes.isEmpty && chatAllowed) tab = 2;
    automations.runsChanged.addListener(_runsMoved);
    runs = automations.runs(draft.id);
  }

  static const _saveAfter = Duration(milliseconds: 600);

  FlowDoc draft;
  late String _saved;
  Timer? _saveTimer;
  bool _saving = false;
  bool _gone = false;

  Picked picked = const PickedNothing();

  /// 0: settings, 1: runs, 2: chat.
  int tab = 0;

  /// The assistant's chat about this automation.
  late final chat = FlowChat(this);

  /// Whether the Chat tab shows: AI and building by chatting are on.
  static bool get chatAllowed {
    try {
      return ac.autoChatAllowed();
    } on Object {
      return false;
    }
  }

  /// The tab on screen: the chat's goes when the chat is turned off.
  int get shownTab => tab == 2 && !chatAllowed ? 0 : tab;

  /// The run shown in the runs tab.
  String? run;
  List<Run> runs = const [];

  /// The dry run is open in the runs tab.
  bool dry = false;

  /// Goes up when the canvas should put every step in view.
  final fit = ValueNotifier<int>(0);

  /// Goes up when the forms should read the flow again: it was changed
  /// from outside them.
  int formsRead = 0;

  String get id => draft.id;

  String get statusWords => _saving || _saveTimer != null ? 'Saving…' : (draft.encode() == _saved ? 'Saved' : 'Not saved');

  void _runsMoved() {
    runs = automations.runs(draft.id);
    notifyListeners();
  }

  /// Goes up with every change that is kept in the flow.
  int version = 0;
  int _checkedAt = -1;
  List<String> _problems = const [];
  au.AutoScopeDto? _scope;
  au.AutoNextDto? _next;

  /// Asks the core about the flow once for each change, not once a frame.
  void _check() {
    if (_checkedAt == version) return;
    _checkedAt = version;
    final document = draft.encode();
    try {
      _problems = au.autoProblems(document: document);
      _scope = au.autoScope(document: document);
      _next = au.autoNextRun(document: document);
    } on Object {
      _problems = const [];
      _scope = null;
      _next = null;
    }
  }

  /// What stops it from running, the most important first.
  List<String> get problems {
    _check();
    final found = [..._problems];
    final saved = automations.vaultNames;
    if (saved != null) {
      try {
        for (final name in au.autoVaultUsed(document: draft.encode())) {
          if (!saved.contains(name)) found.add('No vault value named “$name”. Add it under Vault values.');
        }
      } on Object {
        // The flow can't be read, and the list says so already.
      }
    }
    return found;
  }

  /// What it may change while it runs. Null when it says nothing about that.
  au.AutoScopeDto? get scope {
    _check();
    return _scope;
  }

  /// When it runs next. Null when it has no schedule.
  au.AutoNextDto? get next {
    _check();
    return _next;
  }

  /// The flow changed: show it, and save it soon.
  void changed() {
    version++;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveAfter, saveNow);
    notifyListeners();
  }

  /// Shows a change that is not kept in the flow, like what is picked.
  void touch() => notifyListeners();

  /// Takes a whole new flow, as the core changed it.
  void replace(String document, {Picked? pick}) {
    final id = draft.id;
    draft = FlowDoc.parse(document)..id = id;
    formsRead++;
    if (pick != null) picked = pick;
    if (picked case PickedStep(id: final step) when draft.node(step) == null) picked = const PickedNothing();
    if (picked case PickedLine(:final index) when index >= draft.edges.length) picked = const PickedNothing();
    changed();
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_gone || _saving) return;
    final text = draft.encode();
    if (text == _saved) {
      notifyListeners();
      return;
    }
    _saving = true;
    notifyListeners();
    try {
      await automations.save(draft);
      _saved = text;
      if (draft.schedule != null) offerBackground();
    } on Object {
      // It stays "Not saved" and goes again with the next change.
    }
    _saving = false;
    if (_gone) return;
    // Changes made while it saved go next.
    if (draft.encode() != _saved && _saveTimer == null) _saveTimer = Timer(_saveAfter, saveNow);
    notifyListeners();
  }

  void pick(Picked next) {
    if (next == picked) return;
    picked = next;
    notifyListeners();
  }

  void showTab(int next) {
    if (tab == next) return;
    tab = next;
    notifyListeners();
  }

  Map<String, dynamic>? get pickedNode => switch (picked) {
    PickedStep(:final id) => draft.node(id),
    _ => null,
  };

  // ---- steps and lines

  void addStep(String kind) {
    final after = switch (picked) {
      PickedStep(:final id) => id,
      _ => null,
    };
    try {
      final made = au.autoAddStep(document: draft.encode(), kind: kind, after: after);
      final first = draft.nodes.isEmpty;
      replace(made.document, pick: made.step == null ? null : PickedStep(made.step!));
      tab = 0;
      // The first step goes in the middle.
      if (first) fit.value++;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void connect(String from, String port, String to) {
    if (from == to) return;
    try {
      final next = au.autoConnect(document: draft.encode(), from: from, port: port, to: to);
      if (next != draft.encode()) replace(next);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void removePicked() {
    switch (picked) {
      case PickedStep(:final id):
        draft.nodes.removeWhere((node) => (node as Map)['id'] == id);
        draft.edges.removeWhere((edge) => (edge as Map)['from'] == id || edge['to'] == id);
      case PickedLine(:final index) when index < draft.edges.length:
        draft.edges.removeAt(index);
      default:
        return;
    }
    picked = const PickedNothing();
    changed();
  }

  void tidy() {
    try {
      replace(au.autoTidy(document: draft.encode()));
      fit.value++;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  // ---- runs

  /// The values typed for the next run, by input name.
  final Map<String, String> runInputs = {};

  Map<String, String> get inputsNow => {
    for (final input in draft.inputs)
      if (input case {'name': final String name}) name: runInputs[name] ?? ((input['default'] as String?) ?? ''),
  };

  bool get running => runs.any((one) => one.id == run && one.live);

  /// The run shown, when the runs tab is open.
  Run? get shownRun {
    if (tab != 1 || run == null) return null;
    for (final one in runs) {
      if (one.id == run) return one;
    }
    return null;
  }

  Future<void> start() async {
    final problems = au.autoProblems(document: draft.encode());
    if (problems.isNotEmpty) {
      core.notes.show('Fix this first: ${problems.first}', bad: true);
      return;
    }
    await saveNow();
    try {
      run = au.autoRun(document: draft.encode(), inputs: inputsNow);
      tab = 1;
      _runsMoved();
    } on Object catch (e) {
      core.notes.show("Can't run it: ${sayError(e)}", bad: true);
    }
  }

  void stop() {
    final id = run;
    if (id != null) au.autoCancel(run: id);
  }

  void showRun(String id) {
    run = id;
    notifyListeners();
  }

  /// Stops saving, as when the automation was deleted. What is on screen
  /// stays readable until the page lets go of it.
  void retire() {
    _gone = true;
    chat.close();
    _saveTimer?.cancel();
    _saveTimer = null;
  }

  @override
  void dispose() {
    retire();
    automations.runsChanged.removeListener(_runsMoved);
    chat.dispose();
    fit.dispose();
    super.dispose();
  }

  /// Saves what is left, as the editor closes.
  Future<void> close() async {
    if (_gone) return;
    final unsaved = _saveTimer != null || draft.encode() != _saved;
    retire();
    if (unsaved) {
      try {
        await automations.save(draft);
      } on Object {
        // Nothing more to do: the page is gone.
      }
    }
  }
}

bool _offering = false;

/// Asks once whether scheduled automations should run while Somme is closed.
Future<void> offerBackground() async {
  final settings = core.settings;
  if (_offering || settings.flag('automationServiceAsked')) return;
  final context = navKey.currentContext;
  if (context == null) return;
  _offering = true;
  try {
    settings.set({'automationServiceAsked': true});
    final yes = await confirm(
      context,
      title: 'Run scheduled automations while Somme is closed?',
      text:
          'Somme would start a small helper in the background when you log in. It runs your schedules, and nothing else unless you turn on agents. You can change this in Settings → Agents.',
      action: 'Run them',
      cancel: 'Not now',
      danger: false,
    );
    if (yes) settings.set({'automationService': true});
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
  _offering = false;
}
