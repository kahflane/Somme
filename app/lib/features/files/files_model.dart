import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/files.dart' as fs;
import 'trust_certificate.dart';

enum PaneState { picker, connecting, open }

enum SortBy { name, modified, size }

/// One side of the file screen: a folder on this computer or on a host.
class FilePane extends ChangeNotifier {
  FilePane(this.side);

  /// 0 is the left side, 1 the right.
  final int side;

  PaneState state = PaneState.picker;
  fs.Place? place;

  /// "This computer", or the name of the host.
  String label = '';
  String? hostId;
  String home = '/';
  String path = '';

  List<fs.FileEntry> _all = const [];

  /// What the list shows: sorted, and without hidden files unless asked.
  List<fs.FileEntry> entries = const [];

  /// Paths of the picked rows.
  final Set<String> selected = {};

  /// Where a shift-click range starts.
  String? _anchor;

  /// The row the keyboard is on.
  String? cursor;

  bool loading = false;
  String? error;
  bool showHidden = false;
  SortBy sortBy = SortBy.name;
  bool ascending = true;

  /// Bumped when the source or folder changes, so late answers are dropped.
  int _round = 0;

  bool get isLocal => place is fs.Place_Local;
  bool get isOpen => state == PaneState.open && place != null;

  List<fs.FileEntry> get picked => [
    for (final e in entries)
      if (selected.contains(e.path)) e,
  ];

  void openLocal() {
    _leave();
    place = const fs.Place.local();
    label = 'This computer';
    hostId = null;
    home = fs.filesHome();
    state = PaneState.open;
    go(home);
  }

  Future<void> openHost(data.HostDto host) async {
    _leave();
    final round = _round;
    label = host.label;
    hostId = host.id;
    state = PaneState.connecting;
    error = null;
    notifyListeners();
    try {
      final session = await fs.filesOpen(hostId: host.id);
      if (round != _round) {
        // The user picked something else while this was connecting.
        fs.filesClose(session: session.id).ignore();
        return;
      }
      place = fs.Place.remote(session: session.id);
      home = session.home;
      state = PaneState.open;
      await go(home);
    } on Object catch (e) {
      if (round != _round) return;
      // An FTPS server with a certificate of its own: asked about once, then
      // opened again with it trusted.
      if (untrustedCertificate(e) case final pin?) {
        state = PaneState.picker;
        notifyListeners();
        final trusted = await askTrustCertificate(host, pin);
        if (trusted != null && round == _round) return openHost(trusted);
        if (round != _round) return;
        error = 'Did not connect to ${host.label}: its certificate is not trusted.';
        notifyListeners();
        return;
      }
      state = PaneState.picker;
      error = 'Could not connect to ${host.label}: ${sayError(e)}';
      notifyListeners();
    }
  }

  /// Back to the list of places to open.
  void disconnect() {
    _leave();
    state = PaneState.picker;
    error = null;
    notifyListeners();
  }

  void _leave() {
    _round++;
    final old = place;
    if (old is fs.Place_Remote) fs.filesClose(session: old.session).ignore();
    place = null;
    _all = const [];
    entries = const [];
    selected.clear();
    _anchor = cursor = null;
    path = '';
    loading = false;
  }

  Future<void> go(String to) async {
    final at = place;
    if (at == null) return;
    final round = ++_round;
    final target = to.trim().isEmpty ? home : to.trim();
    loading = true;
    error = null;
    notifyListeners();
    try {
      final got = await fs.filesList(place: at, path: target);
      if (round != _round) return;
      final moved = target != path;
      path = target;
      _all = got;
      loading = false;
      if (moved) {
        selected.clear();
        _anchor = cursor = null;
      }
      _apply();
    } on Object catch (e) {
      if (round != _round) return;
      loading = false;
      // The folder on screen stays. Only say what went wrong.
      if (path.isEmpty) {
        path = target;
        _all = const [];
        entries = const [];
        error = sayError(e);
      } else {
        core.notes.show('Could not open $target: ${sayError(e)}', bad: true);
      }
      notifyListeners();
    }
  }

  Future<void> reload() => go(path);

  void up() {
    final at = place;
    if (at == null) return;
    final parent = fs.filesParent(place: at, path: path);
    if (parent != null && parent != path) go(parent);
  }

  void goHome() => go(home);

  /// Whether [e] opens like a folder. A link on a server does not say what
  /// it points to, so it is tried as one.
  bool opens(fs.FileEntry e) => e.isDir || (e.isSymlink && !isLocal);

  /// Opens a folder, or a link on a server that may be one. When the link
  /// is not a folder, a note says so and the folder on screen stays. False
  /// when [e] is a plain file, which nothing was done with.
  bool open(fs.FileEntry e) {
    if (!opens(e)) return false;
    go(e.path);
    return true;
  }

  void toggleHidden() {
    showHidden = !showHidden;
    _apply();
  }

  void sort(SortBy by) {
    if (sortBy == by) {
      ascending = !ascending;
    } else {
      sortBy = by;
      ascending = true;
    }
    _apply();
  }

  void _apply() {
    final list = [
      for (final e in _all)
        if (showHidden || !e.name.startsWith('.')) e,
    ];
    int byName(fs.FileEntry a, fs.FileEntry b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
    list.sort((a, b) {
      // Folders always come first.
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      final c = switch (sortBy) {
        SortBy.name => byName(a, b),
        SortBy.modified => (a.modifiedAt ?? 0).compareTo(b.modifiedAt ?? 0),
        SortBy.size => a.size.compareTo(b.size),
      };
      final ordered = c == 0 ? byName(a, b) : c;
      return ascending ? ordered : -ordered;
    });
    entries = list;
    final there = {for (final e in list) e.path};
    selected.removeWhere((p) => !there.contains(p));
    if (cursor != null && !there.contains(cursor)) cursor = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ picking rows

  int _indexOf(String? path) => path == null ? -1 : entries.indexWhere((e) => e.path == path);

  /// A click on a row. [toggle] is with Cmd or Ctrl, [range] with Shift.
  void pick(fs.FileEntry e, {bool toggle = false, bool range = false}) {
    if (range && _anchor != null) {
      final a = _indexOf(_anchor), b = _indexOf(e.path);
      if (a >= 0 && b >= 0) {
        selected
          ..clear()
          ..addAll([for (var i = a < b ? a : b; i <= (a < b ? b : a); i++) entries[i].path]);
      }
    } else if (toggle) {
      if (!selected.remove(e.path)) selected.add(e.path);
      _anchor = e.path;
    } else {
      selected
        ..clear()
        ..add(e.path);
      _anchor = e.path;
    }
    cursor = e.path;
    notifyListeners();
  }

  /// Makes sure [e] is picked, for a right click or the start of a drag.
  void include(fs.FileEntry e) {
    if (selected.contains(e.path)) return;
    pick(e);
  }

  void clearPicked() {
    if (selected.isEmpty) return;
    selected.clear();
    notifyListeners();
  }

  void pickAll() {
    selected
      ..clear()
      ..addAll(entries.map((e) => e.path));
    notifyListeners();
  }

  /// Moves the keyboard row up or down. Returns its new index, or -1.
  int step(int by, {bool extend = false}) {
    if (entries.isEmpty) return -1;
    final from = _indexOf(cursor);
    final to = (from < 0 ? (by > 0 ? 0 : entries.length - 1) : from + by).clamp(0, entries.length - 1);
    pick(entries[to], range: extend);
    return to;
  }

  // ------------------------------------------------------------ changes

  /// Null when it worked, else what went wrong.
  Future<String?> _do(Future<void> Function(fs.Place at) work) async {
    final at = place;
    if (at == null) return 'Open a folder first.';
    try {
      await work(at);
      await reload();
      return null;
    } on Object catch (e) {
      return sayError(e);
    }
  }

  Future<String?> makeFolder(String name) => _do(
    (at) => fs.filesMkdir(
      place: at,
      path: fs.filesJoin(place: at, dir: path, name: name),
    ),
  );

  Future<String?> rename(fs.FileEntry e, String name) => _do(
    (at) => fs.filesRename(
      place: at,
      from: e.path,
      to: fs.filesJoin(place: at, dir: path, name: name),
    ),
  );

  Future<String?> delete(List<fs.FileEntry> list) => _do((at) async {
    for (final e in list) {
      await fs.filesRemove(place: at, entry: e);
    }
  });

  @override
  void dispose() {
    _leave();
    super.dispose();
  }
}

/// A file or folder being copied from one side to the other.
class Transfer {
  Transfer(this.name, this.from, this.to, this.dir);

  /// [from] and [to] name the two sides. [dir] is the folder it goes into.
  final String name, from, to, dir;

  /// How many files were copied. Null while it runs.
  int? files;
  String? error;

  bool get running => files == null && error == null;
}

/// The file screen: two sides and what is being copied between them. It
/// lives in the core, so leaving the screen keeps folders and connections.
class FilesModel extends ChangeNotifier {
  final panes = [FilePane(0), FilePane(1)];
  final List<Transfer> transfers = [];
  bool _started = false;

  FilePane other(FilePane pane) => panes[1 - pane.side];

  /// The first visit opens this computer on the left.
  void start() {
    if (_started) return;
    _started = true;
    panes[0].openLocal();
  }

  /// Opens a host on the right side, the way "Open files" on a host does.
  void openHost(data.HostDto host) {
    start();
    panes[1].openHost(host);
  }

  /// Copies [entries] of [from] into the folder open on the other side.
  Future<void> send(FilePane from, List<fs.FileEntry> entries) async {
    final to = other(from);
    final source = from.place;
    if (source == null || entries.isEmpty) return;
    if (to.place == null || !to.isOpen) {
      core.notes.show('Open this computer or a host on the other side first.', bad: true);
      return;
    }
    await _copy(source, from.label, entries, to);
  }

  /// Copies files and folders of this computer, dropped in from outside
  /// the app, into the folder open in [to].
  Future<void> receive(FilePane to, List<String> paths) async {
    if (!to.isOpen) return;
    final entries = [for (final path in paths) ?fs.filesLocalEntry(path: path)];
    if (entries.isEmpty) return;
    await _copy(const fs.Place.local(), 'This computer', entries, to);
  }

  Future<void> _copy(fs.Place source, String sourceLabel, List<fs.FileEntry> entries, FilePane to) async {
    final target = to.place;
    if (target == null) return;
    final dir = to.path;
    final jobs = [for (final e in entries) (e, Transfer(e.name, sourceLabel, to.label, dir))];
    transfers.insertAll(0, jobs.map((j) => j.$2));
    notifyListeners();
    for (final (entry, job) in jobs) {
      try {
        job.files = await fs.filesCopy(from: source, entry: entry, to: target, destDir: dir);
      } on Object catch (e) {
        job.error = sayError(e);
      }
      notifyListeners();
      // Show what arrived, if that folder is still the one on screen.
      if (to.place == target && to.path == dir) to.reload();
    }
  }

  void clearFinished() {
    transfers.removeWhere((t) => !t.running);
    notifyListeners();
  }

  /// The vault locked: connections close and both sides start over.
  void reset() {
    for (final p in panes) {
      p.disconnect();
    }
    transfers.clear();
    _started = false;
    notifyListeners();
  }
}
