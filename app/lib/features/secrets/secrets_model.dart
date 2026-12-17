import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/core.dart';
import '../../src/rust/api/secrets.dart' as rs;
import '../notes/notes_model.dart' show homeDir;
import '../notes/note_text.dart' show homeFolder, inFolder;
import '../terminal/term_controller.dart';

/// The secret store, as the app sees it: names, never values. Read only
/// with the vault open, and emptied when it shuts.
final secretStore = SecretStore();

/// The environments a project's secrets are kept for.
const environments = ['development', 'staging', 'production'];

String envLabel(String env) => switch (env) {
  'development' => 'Development',
  'staging' => 'Staging',
  'production' => 'Production',
  _ => env,
};

/// What a terminal loaded: the project, none for Everywhere, and the
/// environment.
typedef LoadedFrom = ({String? project, String? env});

class SecretStore extends ChangeNotifier {
  List<rs.SecretProjectDto> projects = const [];
  List<rs.SecretDto> all = const [];
  bool loaded = false;
  int _round = 0;
  bool _open = false;

  /// What each terminal loaded, by terminal id.
  final Map<int, LoadedFrom> _from = {};

  /// The names loaded in each terminal, by terminal id.
  final Map<int, List<String>> _names = {};

  /// Pasted tokens the user said Not Now to, until Somme starts again.
  final Set<int> _notNow = {};

  void start() {
    core.vault.addListener(_vaultChanged);
    _vaultChanged();
  }

  void _vaultChanged() {
    final open = core.vault.unlocked;
    if (open == _open) return;
    _open = open;
    if (open) {
      unawaited(reload());
    } else {
      _round++;
      projects = const [];
      all = const [];
      loaded = false;
      notifyListeners();
    }
  }

  Future<void> reload() async {
    if (!core.vault.unlocked) return;
    final round = ++_round;
    try {
      final got = await rs.secretsList();
      if (round != _round) return;
      projects = got.projects;
      all = got.secrets;
      loaded = true;
      notifyListeners();
    } on Object {
      // The next change reads again.
    }
  }

  rs.SecretProjectDto? project(String? id) {
    if (id == null) return null;
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Secrets kept for every project.
  List<rs.SecretDto> get everywhere => [...all.where((s) => s.project == null)];

  /// A project's own secrets for [env].
  List<rs.SecretDto> inProject(String project, String env) => [...all.where((s) => s.project == project && s.envs.contains(env))];

  /// How many secrets a project has, or Everywhere for none.
  int count(String? project) => project == null ? everywhere.length : {for (final s in all.where((s) => s.project == project)) s.name}.length;

  /// What a terminal loads for [project] and [env]: Everywhere, then the
  /// project's own, which win.
  List<String> namesFor(String? project, String? env) {
    final own = project == null || env == null ? <String>[] : [for (final s in inProject(project, env)) s.name];
    return [
      for (final s in everywhere)
        if (!own.contains(s.name)) s.name,
      ...own,
    ]..sort();
  }

  /// The project whose folder holds [folder], the deepest one.
  rs.SecretProjectDto? projectAt(String folder) {
    rs.SecretProjectDto? best;
    for (final p in projects) {
      final f = p.folder;
      if (f == null || !inFolder(folder, f)) continue;
      if (best == null || f.length > best.folder!.length) best = p;
    }
    return best;
  }

  /// A terminal's folder, as projects keep folders: `~/…`.
  String? folderOf(TermController term) {
    if (!term.local || term.replay || term.deviceId != null) return null;
    final raw = term.frame?.cwd;
    if (raw == null || raw.isEmpty) return null;
    return homeFolder(raw, term.frame?.home ?? homeDir);
  }

  // ---------------------------------------------------------- terminals

  LoadedFrom? loadedFrom(int term) => _from[term];
  List<String> loadedNames(int term) => _names[term] ?? const [];

  /// How many terminals have [name] loaded.
  int usedBy(String name) => _names.values.where((names) => names.contains(name)).length;

  String labelFor(String? project, String? env) {
    final p = this.project(project);
    if (p == null) return 'Everywhere';
    return env == null ? p.name : '${p.name} · ${envLabel(env)}';
  }

  /// Loads into a terminal, unseen. Returns the names loaded.
  Future<List<String>> load(TermController term, {String? project, String? env, List<String> skip = const []}) async {
    final label = labelFor(project, env);
    final names = await rs.termLoadSecrets(id: term.id, project: project, env: env, label: label, skip: skip);
    _from[term.id] = (project: project, env: env);
    _names[term.id] = names;
    notifyListeners();
    return names;
  }

  void unload(TermController term) {
    rs.termUnloadSecrets(id: term.id);
    _from.remove(term.id);
    _names.remove(term.id);
    notifyListeners();
  }

  /// A terminal ended.
  void forget(int term) {
    final had = _from.remove(term) != null;
    final named = _names.remove(term) != null;
    _lastFolder.remove(term);
    if (had || named) notifyListeners();
  }

  final Map<int, String> _lastFolder = {};

  /// Loads a project by itself when a terminal comes into its folder, if
  /// the project says so. Waits for a prompt; leaves alone a terminal that
  /// has that project loaded already.
  void watch(TermController term) {
    if (!loaded || !core.vault.unlocked) return;
    final frame = term.frame;
    if (frame == null || !frame.atPrompt) return;
    final folder = folderOf(term);
    if (folder == null || _lastFolder[term.id] == folder) return;
    _lastFolder[term.id] = folder;
    final p = projectAt(folder);
    final env = p?.auto;
    if (p == null || env == null) return;
    final had = _from[term.id];
    if (had != null && had.project == p.id && had.env == env) return;
    final label = labelFor(p.id, env);
    final note = term.addNote('Loading $label…');
    load(term, project: p.id, env: env).then(
      (names) => term.endNote(note, 'Loaded $label: ${names.length} ${names.length == 1 ? 'secret' : 'secrets'}', NoteState.done),
      onError: (Object e) => term.endNote(note, sayError(e), NoteState.failed),
    );
  }

  // ---------------------------------------------------------- pasting

  /// Looks at pasted text for a token worth keeping, and offers it.
  Future<void> spot(TermController term, String text) async {
    if (!core.vault.unlocked || text.trim().length < 16) return;
    final found = await rs.secretSpot(text: text);
    if (found == null || _notNow.contains(found.value.hashCode)) return;
    term.spotted.value = found;
  }

  void notNow(TermController term) {
    final found = term.spotted.value;
    if (found != null) _notNow.add(found.value.hashCode);
    term.spotted.value = null;
  }

  // ---------------------------------------------------------- copying

  Timer? _clear;

  /// Copies a value, and takes it off the clipboard after 30 seconds if it
  /// is still there.
  Future<void> copy(String id) async {
    final value = await rs.secretValue(id: id);
    await Clipboard.setData(ClipboardData(text: value));
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 30), () async {
      final now = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (now == value) await Clipboard.setData(const ClipboardData(text: ''));
    });
    core.notes.show('Copied. It leaves the clipboard in 30 seconds.');
  }
}
