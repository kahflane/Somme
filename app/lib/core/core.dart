import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemEntity;
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Axis;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, GlobalKey, NavigatorState, WidgetsBinding;

import '../features/agents/agents_model.dart';
import '../features/automations/automations_model.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_model.dart';
import '../features/files/files_model.dart';
import '../features/git/changes.dart';
import '../features/terminal/term_controller.dart';
import '../features/terminal/term_tab.dart';
import '../features/update/update.dart';
import '../features/voice/voice.dart';
import '../platform/native.dart';
import '../platform/open_with.dart';
import '../platform/open_with_ask.dart';
import '../src/rust/api/app.dart' as api;
import '../src/rust/api/data.dart' as data;
import '../src/rust/api/editor.dart' as ed;
import '../src/rust/api/settings.dart' as rs;
import '../src/rust/api/terminal.dart' as term;
import '../theme/app_themes.dart';
import 'work_tab.dart';

/// Everything the app knows, in one place. Screens listen to the part they
/// show and nothing else, so a change redraws only what uses it.
final core = Core();

class Core {
  late api.StartInfo info;
  final settings = SettingsModel();
  final vault = VaultModel();
  final library = Library();
  final work = Workspace();
  final files = FilesModel();
  final prompts = Prompts();
  final look = TermLook();
  final notes = Notes();

  /// True while the search box over everything is open.
  final palette = ValueNotifier<bool>(false);
  final sync = ValueNotifier<api.SyncStatusDto?>(null);
  final account = ValueNotifier<data.AccountDto?>(null);

  final _terms = <int, TermController>{};

  /// A test runs the app: nothing is shown outside its window.
  bool testing = false;

  // Kept so it is not thrown away while the app runs.
  // ignore: unused_field
  AppLifecycleListener? _quitting;

  /// [testDir] is for tests: all data stays in that folder.
  Future<void> start({String? testDir}) async {
    testing = testDir != null;
    info = await api.start(testDir: testDir);
    // One stream for the whole life of the app. It is never cancelled.
    api.events().listen(_onEvent);
    settings.load();
    // Later and the switch for checks are settings: both change what shows.
    settings.addListener(updates.refresh);
    voice.refresh();
    OpenWith.instance.listen();
    settings.addListener(OpenWith.instance.sync);
    unawaited(OpenWith.instance.sync());
    // Quitting lets go of everything first: terminals, port forwards and
    // the speech model, which must be off the graphics card by then. A test
    // is ended by what runs it.
    if (!testing) {
      _quitting = AppLifecycleListener(
        onExitRequested: () async {
          try {
            await api.shutdown().timeout(const Duration(seconds: 3));
          } on Object {
            // Quitting ends them anyway.
          }
          return AppExitResponse.exit;
        },
      );
    }
    agentsModel.start();
    automations.start();
    await vault.refresh();
    HardwareKeyboard.instance.addHandler((_) {
      touched();
      return false;
    });
    Timer.periodic(const Duration(seconds: 15), (_) => _lockWhenIdle());
  }

  DateTime _lastUse = DateTime.now();

  /// The user did something: a key, a click, a scroll.
  void touched() => _lastUse = DateTime.now();

  /// How long the vault may sit unused before it locks. Null is never.
  @visibleForTesting
  Duration? idleLimit;

  /// Locks the vault once nobody has used the app for as long as the
  /// "lock when not used for" setting says.
  void _lockWhenIdle() {
    final minutes = settings.number('autoLockMinutes', 0);
    final limit = idleLimit ?? (minutes > 0 ? Duration(seconds: (minutes * 60).round()) : null);
    if (limit == null || !vault.unlocked) return;
    if (DateTime.now().difference(_lastUse) < limit) return;
    _lastUse = DateTime.now();
    vault.lock();
  }

  /// For tests: checks now instead of at the next tick.
  @visibleForTesting
  void checkIdleNow() => _lockWhenIdle();

  void register(TermController term) => _terms[term.id] = term;
  void forget(int id) => _terms.remove(id);

  void _onEvent(api.AppEvent event) {
    switch (event) {
      case api.AppEvent_DataChanged():
        library.reload();
      case api.AppEvent_SyncStatus(:final field0):
        sync.value = field0;
      case api.AppEvent_ForwardStopped(:final ruleId, :final reason):
        final label = library.forwards.where((rule) => rule.id == ruleId).firstOrNull?.label ?? 'Port forward';
        library.reload();
        if (reason != null) notes.show('Port forward stopped: $reason', bad: true);
        // It can stop while the user is elsewhere, so tell the notification center.
        Native.notify('$label stopped', reason ?? 'It stopped.');
      case api.AppEvent_Prompt(:final id, :final title, :final kind):
        prompts.add(PromptRequest(id, title, kind));
      case api.AppEvent_TermChanged(:final id):
        _terms[id]?.changed();
      case api.AppEvent_TermSignal(:final id, :final signal):
        _terms[id]?.signal(signal);
        // Connecting may have saved a new server key.
        if (signal == api.TermSignal.statusChanged) library.reload();
      case api.AppEvent_TermClipboard(:final text):
        if (settings.flag('remoteClipboardWrite')) Clipboard.setData(ClipboardData(text: text));
      case api.AppEvent_UpdateChanged():
        updates.refresh();
      case api.AppEvent_VoiceChanged():
        voice.refresh();
    }
  }

  /// After the vault opens: read what is saved, then the account.
  Future<void> opened() async {
    await library.reload();
    // Saved automations are sealed too, so they are read only now.
    unawaited(automations.reload());
    // Pinned tabs name saved hosts, so they open once those are read.
    await work.openPinned();
    await work.openLastFiles();
    await work.openAsked();
    unawaited(askOpenWith());
    try {
      account.value = await data.accountLoad();
      sync.value = await data.syncStatus();
    } on Object {
      // No account is fine: the app works without one.
    }
  }
}

/// What went wrong, in words to show a person.
/// The app's navigator, for sheets opened by code that has no widget of
/// its own to open them from.
final navKey = GlobalKey<NavigatorState>();

String sayError(Object error) => switch (error) {
  api.ApiError(:final message) => message,
  StateError(:final message) => message,
  _ => '$error',
};

// ---------------------------------------------------------------- settings

/// Settings, as the core keeps them. Names are the ones in the settings file.
class SettingsModel extends ChangeNotifier {
  Map<String, dynamic> _all = const {};

  void load() {
    _all = jsonDecode(rs.settingsGet()) as Map<String, dynamic>;
    notifyListeners();
  }

  /// Changes some settings and saves them.
  void set(Map<String, dynamic> patch) {
    _all = jsonDecode(rs.settingsPatch(patch: jsonEncode(patch))) as Map<String, dynamic>;
    notifyListeners();
  }

  dynamic operator [](String name) => _all[name];
  bool flag(String name) => _all[name] == true;
  String text(String name, [String or = '']) => _all[name] is String ? _all[name] as String : or;
  double number(String name, double or) => _all[name] is num ? (_all[name] as num).toDouble() : or;

  /// `dark`, `light` or `system`.
  String get appearance => text('appearance', 'dark');
  String get fontFamily => text('fontFamily', 'JetBrains Mono');
  double get fontSize => number('fontSize', 12);
  double get uiFontSize => number('uiFontSize', 14);
  double get lineHeight => number('lineHeight', 1.25);

  bool isDark(Brightness system) => switch (appearance) {
    'light' => false,
    'system' => system == Brightness.dark,
    _ => true,
  };

  AppTheme theme(Brightness system) {
    final dark = isDark(system);
    return appThemeNamed(text(dark ? 'darkTheme' : 'lightTheme'), dark: dark);
  }
}

// ---------------------------------------------------------------- vault

class VaultModel extends ChangeNotifier {
  api.VaultStatusDto? status;
  String? error;

  bool get ready => status != null;
  bool get unlocked => status?.unlocked ?? false;

  Future<void> refresh() async {
    try {
      status = await api.vaultStatus();
      error = null;
    } on Object catch (e) {
      error = sayError(e);
    }
    notifyListeners();
    if (unlocked) unawaited(core.opened());
  }

  Future<String?> _do(Future<api.VaultStatusDto> work) async {
    try {
      status = await work;
      notifyListeners();
      if (unlocked) unawaited(core.opened());
      return null;
    } on Object catch (e) {
      return sayError(e);
    }
  }

  /// Each gives null when it worked, else why it did not.
  Future<String?> setup(String password, {required bool remember}) => _do(api.vaultSetup(password: password, remember: remember));
  Future<String?> unlock(String password, {required bool remember}) => _do(api.vaultUnlock(password: password, remember: remember));
  Future<String?> lock() async {
    final failed = await _do(api.vaultLock());
    // Connections made with the vault's keys do not outlive it.
    if (failed == null) {
      core.files.reset();
      core.palette.value = false;
    }
    return failed;
  }
}

// ---------------------------------------------------------------- saved things

class Library extends ChangeNotifier {
  List<data.HostDto> hosts = const [];
  List<data.GroupDto> groups = const [];
  List<data.IdentityDto> identities = const [];
  List<data.KeyDto> keys = const [];
  List<data.SnippetDto> snippets = const [];
  List<data.ForwardDto> forwards = const [];
  List<data.KnownHostDto> knownHosts = const [];
  bool loaded = false;
  int _round = 0;

  Future<void> reload() async {
    final round = ++_round;
    try {
      final got = await Future.wait([
        data.hostsList(),
        data.groupsList(),
        data.identitiesList(),
        data.keysList(),
        data.snippetsList(),
        data.forwardsList(),
        data.knownHostsList(),
      ]);
      // A newer read is on its way: let it win.
      if (round != _round) return;
      hosts = got[0] as List<data.HostDto>;
      groups = got[1] as List<data.GroupDto>;
      identities = got[2] as List<data.IdentityDto>;
      keys = got[3] as List<data.KeyDto>;
      snippets = got[4] as List<data.SnippetDto>;
      forwards = got[5] as List<data.ForwardDto>;
      knownHosts = got[6] as List<data.KnownHostDto>;
      loaded = true;
      notifyListeners();
    } on Object {
      // The vault is locked or closing. The next change reads again.
    }
  }

  data.HostDto? host(String? id) {
    for (final h in hosts) {
      if (h.id == id) return h;
    }
    return null;
  }

  data.KeyDto? key(String? id) {
    for (final k in keys) {
      if (k.id == id) return k;
    }
    return null;
  }

  data.IdentityDto? identity(String? id) {
    for (final i in identities) {
      if (i.id == id) return i;
    }
    return null;
  }

  /// The name a host signs in with: its own, or its identity's.
  String? userOf(data.HostDto h) {
    final own = h.username;
    if (own != null && own.isNotEmpty) return own;
    return identity(h.identityId)?.username;
  }
}

// ---------------------------------------------------------------- pages and tabs

/// The pages in the sidebar.
enum Section { hosts, files, keychain, forwards, snippets, knownHosts, automations, settings }

class Workspace extends ChangeNotifier {
  Section section = Section.hosts;
  final List<WorkTab> tabs = [];

  /// The tab in front, or null when a sidebar page shows.
  WorkTab? active;

  /// The tabs that hold terminals.
  Iterable<TermTab> get termTabs => tabs.whereType<TermTab>();

  /// The tab in front, when it holds terminals.
  TermTab? get termTab {
    final tab = active;
    return tab is TermTab ? tab : null;
  }

  /// The terminal tab used last. It may be behind a sidebar page now.
  TermTab? _last;
  TermTab? get last => _last ?? termTabs.lastOrNull;

  /// The terminal that has the keyboard, in the tab in front.
  TermController? get pane => termTab?.pane;

  TermTab? tabOf(TermController term) {
    for (final tab in termTabs) {
      if (tab.panes.contains(term)) return tab;
    }
    return null;
  }

  /// The files in the editor that would take what is typed: the one in the
  /// tab in front, when the keyboard is in it.
  EditorGroup? get editor {
    final tab = active;
    if (tab is EditorTab) return tab.group;
    if (tab is TermTab && tab.editorHasKeys) return tab.editor;
    return null;
  }

  /// Every editor: the ones beside terminals and the ones in their own tabs.
  Iterable<EditorGroup> get editors sync* {
    for (final tab in tabs) {
      if (tab is EditorTab) yield tab.group;
      if (tab is TermTab && tab.editor != null) yield tab.editor!;
    }
  }

  void go(Section s) {
    if (section == s && active == null) return;
    section = s;
    active = null;
    notifyListeners();
  }

  void show(WorkTab tab) {
    if (active == tab) return;
    active = tab;
    if (tab is TermTab) _last = tab;
    notifyListeners();
  }

  // ---- git changes

  /// Shows the git changes of the repo that holds `dir`, or what `commit`
  /// changed there, in a tab of its own.
  void openChanges(String dir, {String? commit}) {
    for (final tab in tabs.whereType<ChangesTab>()) {
      if (tab.commit != commit || !tab.shows(dir)) continue;
      tab.reload();
      show(tab);
      return;
    }
    final tab = ChangesTab(dir, commit: commit);
    tabs.add(tab);
    active = tab;
    notifyListeners();
  }

  // ---- editor tabs

  /// A new empty file in a tab of its own. It is saved nowhere yet.
  Future<void> newEditor() async {
    final tab = EditorTab();
    final file = await newScratch(tab.group);
    if (file == null) return tab.dispose();
    _addEditor(tab);
  }

  /// Opens a file in a tab of its own, or shows the tab it is open in.
  /// `disk` is 0 for this computer. `front` false leaves the tab behind.
  Future<void> openInTab(String path, {int disk = 0, String? place, int? line, bool front = true, bool quiet = false, bool inside = false}) async {
    for (final tab in tabs.whereType<EditorTab>()) {
      final open = tab.group.find(path, disk);
      if (open == null) continue;
      tab.group.show(open);
      if (line != null) open.goToLine(line);
      if (front) show(tab);
      return;
    }
    final tab = EditorTab();
    final shown = await openInEditor(tab.group, path: path, disk: disk, place: place, line: line, quiet: quiet, inside: inside);
    if (!shown || tab.group.isEmpty) return tab.dispose();
    _addEditor(tab, front: front);
  }

  /// What Somme was asked to open while the vault was locked.
  final List<String> _asked = [];

  /// When each path was last asked for. The system can ask twice for one.
  final Map<String, DateTime> _askedAt = {};

  /// Opens what Somme is asked to open from outside it: a folder in a new
  /// terminal there, a file in the editor. Files are never handed back to
  /// the system, which may send them here again. While the vault is locked
  /// they wait for it to open.
  Future<void> openPaths(List<String> paths) async {
    if (!core.vault.unlocked) {
      _asked.addAll(paths);
      return;
    }
    final now = DateTime.now();
    for (final path in paths) {
      final last = _askedAt[path];
      if (last != null && now.difference(last) < const Duration(seconds: 2)) continue;
      _askedAt[path] = now;
      if (FileSystemEntity.isDirectorySync(path)) {
        openLocal(dir: path);
      } else {
        await openInTab(path, inside: true);
      }
    }
  }

  /// The vault opened: opens what was asked for while it was locked.
  Future<void> openAsked() {
    final paths = [..._asked];
    _asked.clear();
    return openPaths(paths);
  }

  /// Asks which files of this computer to open, each in a tab of its own.
  Future<void> pickFiles() async {
    final List<picker.XFile> picked;
    try {
      picked = await picker.openFiles(confirmButtonText: 'Open');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    for (final file in picked) {
      await openInTab(file.path);
    }
  }

  /// Opens a file of a terminal's computer or server in a tab of its own.
  Future<void> openFileInTab(TermController from, String path) async {
    try {
      final disk = await ed.editorDisk(term: from.id);
      await openInTab(path, disk: disk, place: from.local ? null : from.label);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _addEditor(EditorTab tab, {bool front = true}) {
    tab.group.onDiskFree = _diskFreed;
    // The tab goes when its last file is closed.
    tab.group.addListener(() {
      if (tab.group.isEmpty && tabs.contains(tab)) close(tab);
      saveOpenFiles();
    });
    tabs.add(tab);
    if (front) active = tab;
    notifyListeners();
    saveOpenFiles();
  }

  /// Writes down which files are open in their own tabs, for the next start.
  void saveOpenFiles() {
    if (!_filesOpened) return;
    final entries = [
      for (final tab in tabs.whereType<EditorTab>())
        for (final file in tab.group.files)
          // Files on a server are not opened again: the server may ask who it is.
          if (file.disk == 0) ed.OpenEntry(path: file.path, scratch: file.scratch),
    ];
    ed.editorOpenListSave(entries: entries).catchError((Object _) {});
  }

  bool _filesOpened = false, _filesAsked = false;

  /// Opens the files that were open in their own tabs, once, at the start.
  /// They wait behind what is showing.
  Future<void> openLastFiles() async {
    if (_filesAsked) return;
    _filesAsked = true;
    try {
      // Turned off in Settings, the list is still kept, for when it is on again.
      final entries = core.settings.flag('reopenFiles') ? await ed.editorOpenList() : const <ed.OpenEntry>[];
      for (final entry in entries) {
        await openInTab(entry.path, front: false, quiet: true);
      }
    } on Object {
      // Nothing to open again.
    }
    _filesOpened = true;
    saveOpenFiles();
  }

  TermTab _add(TermController term) {
    core.register(term);
    final tab = TermTab(term);
    // Pinned tabs stay in front of the rest.
    tabs.add(tab);
    active = tab;
    _last = tab;
    notifyListeners();
    term.changed();
    return tab;
  }

  TermTab? openLocal({String? dir}) {
    try {
      return _add(TermController(term.termOpenLocal(dir: dir), label: 'Terminal', local: true));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Opens a file that a terminal named: in its output, in a list or in
  /// the files beside it. It opens in the editor beside that terminal. For
  /// an SSH shell the file is on the server. `line`, counted from 1, is
  /// where to put the cursor.
  Future<void> openFile(TermController from, String path, {int? line}) async {
    final tab = tabOf(from);
    if (tab == null) return;
    final int disk;
    try {
      disk = await ed.editorDisk(term: from.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    if (!tabs.contains(tab)) return;
    final group = tab.openEditor()..onDiskFree = _diskFreed;
    final shown = await openInEditor(group, path: path, disk: disk, place: from.local ? null : from.label, line: line);
    if (tab.editor != group) return;
    if (group.isEmpty) return tab.closeEditor();
    // A file opened in an editor that was put away brings it back.
    if (shown && tab.editorShow == EditorShow.minimized) tab.showEditor(EditorShow.beside);
    if (shown) notifyListeners();
  }

  /// The last file from a server was closed in one editor. When no other
  /// editor shows a file from it, the core lets go of the server.
  void _diskFreed(int disk) {
    final used = editors.any((group) => group.files.any((file) => file.disk == disk));
    if (!used) ed.editorDiskClose(disk: disk);
  }

  /// One more tab on the same computer or server as `from`, in `dir`.
  TermTab? openAt(TermController from, String dir) {
    if (from.local) return openLocal(dir: dir);
    final hostId = from.hostId;
    final safe = term.shellEscape(text: dir);
    if (hostId == null || safe == null) return null;
    try {
      final made = _ssh(hostId, from.label);
      final tab = _add(made);
      made.runWhenConnected('cd $safe');
      return tab;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Runs a script in the terminal used last, and shows it. With no
  /// terminal open, it starts one on this computer first.
  void runInLast(String script) {
    final tab = last;
    if (tab != null) {
      show(tab);
      term.termRun(id: tab.pane.id, text: script);
      return;
    }
    final made = openLocal()?.pane;
    // Give the new shell a moment to reach its prompt.
    if (made != null) Timer(const Duration(milliseconds: 700), () => term.termRun(id: made.id, text: script));
  }

  /// Shows a host's files next to this computer's.
  void openFiles(data.HostDto host) {
    core.files.openHost(host);
    go(Section.files);
  }

  TermTab? openHost(data.HostDto host) {
    try {
      return _add(_ssh(host.id, host.label));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  /// Plays a recorded session back in a new tab.
  TermTab? openLog(data.LogDto log) {
    try {
      return _add(
        TermController(
          term.termOpenReplay(label: log.label, file: log.file),
          label: log.label,
          local: false,
          replay: true,
        ),
      );
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return null;
    }
  }

  TermController _ssh(String hostId, String label) => TermController(
    term.termOpenSsh(hostId: hostId, label: label),
    label: label,
    local: false,
    hostId: hostId,
  );

  /// Opens one more terminal beside the one with the keyboard: on the same
  /// computer or server. A local one starts in the same folder.
  void split(Axis axis, {bool before = false}) {
    final tab = termTab;
    if (tab == null) return;
    final from = tab.pane;
    final TermController made;
    try {
      final host = from.hostId;
      if (host != null) {
        made = _ssh(host, from.label);
      } else if (from.local) {
        made = TermController(term.termOpenLocal(dir: from.frame?.cwd), label: 'Terminal', local: true);
      } else {
        return;
      }
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    core.register(made);
    tab.split(made, axis, before: before);
    made.changed();
    notifyListeners();
  }

  void _drop(TermController pane) {
    core.forget(pane.id);
    term.termClose(id: pane.id);
    pane.dispose();
  }

  /// Closes one terminal. The tab goes with its last one.
  void closePane(TermController pane) {
    final tab = tabOf(pane);
    if (tab == null) return;
    if (tab.panes.length < 2) return close(tab);
    tab.remove(pane);
    _drop(pane);
    notifyListeners();
  }

  void close(WorkTab tab) {
    final at = tabs.indexOf(tab);
    if (at < 0) return;
    tabs.removeAt(at);
    if (active == tab) active = tabs.isEmpty ? null : tabs[at.clamp(0, tabs.length - 1)];
    if (_last == tab) _last = termTab;
    notifyListeners();
    if (tab is TermTab) {
      final panes = tab.panes;
      final disks = {...?tab.editor?.files.map((file) => file.disk)};
      tab.dispose();
      panes.forEach(_drop);
      disks.where((disk) => disk != 0).forEach(_diskFreed);
      if (tab.pinned) savePinned();
    } else if (tab is EditorTab) {
      final files = tab.group.files.toList();
      // Its widgets are still on screen for this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
      for (final file in files) {
        if (file.scratch) unawaited(ed.editorScratchDrop(path: file.path));
      }
      files.map((file) => file.disk).toSet().where((disk) => disk != 0).forEach(_diskFreed);
      saveOpenFiles();
    } else {
      // Its widgets are still on screen for this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
    }
  }

  /// True when a terminal in the tab is still connected.
  bool isRunning(WorkTab tab) => tab is TermTab && tab.panes.any((p) => p.frame?.status == term.StatusKind.connected);

  /// True when files open in the tab have changes that are not saved.
  bool hasChanges(WorkTab tab) => switch (tab) {
    TermTab() => tab.editor?.hasChanges ?? false,
    // A file saved nowhere goes with its tab, so its text counts too.
    EditorTab() => tab.group.files.any((file) => file.dirty || (file.scratch && !file.isEmpty)),
    _ => false,
  };

  void move(int from, int to) {
    if (from == to || from < 0 || from >= tabs.length) return;
    final tab = tabs.removeAt(from);
    tabs.insert(to.clamp(0, tabs.length), tab);
    _sortPinned();
    notifyListeners();
  }

  /// Steps to the tab after or before the one in front.
  void step(int by) {
    if (tabs.isEmpty) return;
    final at = active == null ? (by > 0 ? -1 : 0) : tabs.indexOf(active!);
    show(tabs[(at + by) % tabs.length]);
  }

  // Pinned tabs come back at the next start.

  void _sortPinned() {
    final pinned = [
          for (final t in tabs)
            if (t.pinned) t,
        ],
        rest = [
          for (final t in tabs)
            if (!t.pinned) t,
        ];
    tabs
      ..clear()
      ..addAll(pinned)
      ..addAll(rest);
  }

  void togglePin(WorkTab tab) {
    tab.setPinned(!tab.pinned);
    _sortPinned();
    savePinned();
    notifyListeners();
  }

  /// Writes the pinned terminals down for the next start.
  void savePinned() {
    final pins = <data.PinnedTab>[];
    for (final tab in termTabs.where((t) => t.pinned)) {
      final first = tab.panes.first;
      if (first.hostId != null) {
        pins.add(data.PinnedTab(hostId: first.hostId));
      } else if (first.local) {
        pins.add(data.PinnedTab(dir: first.frame?.cwd));
      }
    }
    data.pinnedSave(tabs: pins).catchError((Object _) {});
  }

  bool _pinsOpened = false;

  /// Opens the tabs that were pinned, once, when the vault opens.
  Future<void> openPinned() async {
    if (_pinsOpened) return;
    _pinsOpened = true;
    final List<data.PinnedTab> pins;
    try {
      pins = await data.pinnedLoad();
    } on Object {
      return;
    }
    if (pins.isEmpty) return;
    final front = active;
    final section = this.section;
    for (final pin in pins) {
      final hostId = pin.hostId;
      TermTab? tab;
      if (hostId == null) {
        tab = openLocal(dir: pin.dir);
      } else {
        final host = core.library.host(hostId);
        if (host != null) tab = openHost(host);
      }
      tab?.setPinned(true);
    }
    _sortPinned();
    // Pinned tabs wait behind the page that was showing.
    active = front;
    this.section = section;
    notifyListeners();
  }
}

// ---------------------------------------------------------------- questions

class PromptRequest {
  const PromptRequest(this.id, this.title, this.kind);
  final int id;
  final String title;
  final api.PromptKindDto kind;
}

/// Questions the core waits on: a password, a new host key. One at a time.
class Prompts extends ChangeNotifier {
  final List<PromptRequest> _waiting = [];

  PromptRequest? get current => _waiting.isEmpty ? null : _waiting.first;

  void add(PromptRequest request) {
    _waiting.add(request);
    notifyListeners();
  }

  void answer(PromptRequest request, api.PromptReply reply) {
    api.answerPrompt(id: request.id, reply: reply);
    _waiting.remove(request);
    notifyListeners();
  }
}

// ---------------------------------------------------------------- terminal colors

/// The colors terminals use now. Rows come from the core already colored,
/// so a change here means every drawn row is old: [epoch] says so.
class TermLook extends ChangeNotifier {
  term.TermTheme? theme;
  int epoch = 0;
  String _key = '';

  void use(AppTheme app, SettingsModel settings) {
    final key = '${app.name}|${app.dark}|${settings['terminalMatchesTheme']}|${settings['terminalTheme']}';
    if (key == _key && theme != null) return;
    _key = key;
    theme = term.termUseAppTheme(appTheme: app.name, appIsDark: app.dark);
    epoch++;
    notifyListeners();
  }
}

// ---------------------------------------------------------------- short notes

class Note {
  Note(this.text, this.bad) : id = _next++;
  static int _next = 0;
  final int id;
  final String text;
  final bool bad;
}

/// Short messages that show for a moment at the bottom of the window.
class Notes extends ChangeNotifier {
  final List<Note> showing = [];

  void show(String text, {bool bad = false}) {
    final note = Note(text, bad);
    showing.add(note);
    notifyListeners();
    Timer(Duration(seconds: bad ? 6 : 3), () {
      showing.remove(note);
      notifyListeners();
    });
  }
}
