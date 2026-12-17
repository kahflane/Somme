import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/notes.dart' as rs;
import '../../src/rust/api/terminal.dart' as term;
import '../terminal/term_controller.dart';
import 'note_text.dart';

/// The sticky notes, as the core has them. Read with the vault shut too:
/// they are not secret, and float over terminals at any time.
final stickies = StickyNotes();

/// Where a terminal is: on a saved host, or in a folder of this computer.
typedef NotePlace = ({String? hostId, String? folder, String label});

class StickyNotes extends ChangeNotifier {
  List<rs.NoteDto> all = const [];
  bool loaded = false;
  int _round = 0;

  /// Notes shut on a terminal's place, until it moves: note id and place.
  final Set<String> _dismissed = {};

  Future<void> reload() async {
    final round = ++_round;
    try {
      final got = await rs.notesList();
      // A newer read is on its way: let it win.
      if (round != _round) return;
      all = got;
      loaded = true;
      notifyListeners();
    } on Object {
      // The next change reads again.
    }
  }

  Iterable<rs.NoteDto> get live => all.where((n) => !n.archived);
  List<rs.NoteDto> get floating => [...live.where((n) => n.floating)];
  List<rs.NoteDto> get onServers => [...live.where((n) => n.hosts.isNotEmpty)];
  List<rs.NoteDto> get inFolders => [...live.where((n) => n.folder != null)];
  List<rs.NoteDto> get archived => [...all.where((n) => n.archived)];

  rs.NoteDto? byId(String id) {
    for (final n in all) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// A new note, not kept until it has text. It floats over the window,
  /// and is first on the Notes page.
  rs.NoteDto? draft;
  String _draftKey = '';
  int _drafts = 0;

  /// What each new note was saved as, by id: its paper keeps the key it
  /// had, so the caret stays in it.
  final Map<String, String> _keys = {};

  /// The paper that takes the caret when it shows, by [paperKey].
  String? _focus;

  /// The key a note's paper is drawn under.
  String paperKey(rs.NoteDto n) => n.id.isEmpty ? _draftKey : (_keys[n.id] ?? n.id);

  /// True once, for the paper that should take the caret now.
  bool takeFocus(String key) {
    if (_focus != key) return false;
    _focus = null;
    return true;
  }

  /// A new note with the caret in it, as Windows' Sticky Notes makes one.
  /// An empty new note on screen is used again.
  void create({String body = '', bool floating = true}) {
    final d = draft;
    if (d != null && body.isEmpty && d.body.isEmpty) {
      draft = d.copyWith(floating: floating || d.floating);
    } else {
      _draftKey = 'new ${++_drafts}';
      draft = newNote(body: body, floating: floating, color: 'yellow');
    }
    _focus = _draftKey;
    notifyListeners();
  }

  /// Changes the new note before it is kept: its colour.
  void setDraft(rs.NoteDto note) {
    if (draft == null) return;
    draft = note;
    notifyListeners();
  }

  /// Puts the new note away, unkept.
  void drop() {
    if (draft == null) return;
    draft = null;
    notifyListeners();
  }

  /// Saves a note, and shows it saved at once. Returns it as saved. A new
  /// note's [draftKey] stays its paper's key.
  Future<rs.NoteDto?> save(rs.NoteDto note, {String? draftKey}) async {
    _round++;
    final at = all.indexWhere((n) => n.id == note.id);
    if (note.id.isNotEmpty && at >= 0) {
      all = [...all]..[at] = note;
      notifyListeners();
    }
    try {
      final saved = await rs.noteSave(note: note);
      if (draftKey != null && note.id.isEmpty) {
        _keys[saved.id] = draftKey;
        if (_draftKey == draftKey) draft = null;
      }
      final now = all.indexWhere((n) => n.id == saved.id);
      all = now >= 0 ? ([...all]..[now] = saved) : [saved, ...all];
      notifyListeners();
      return saved;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      unawaited(reload());
      return null;
    }
  }

  Future<void> delete(String id) async {
    _round++;
    all = [...all.where((n) => n.id != id)];
    notifyListeners();
    try {
      await rs.noteDelete(id: id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      unawaited(reload());
    }
  }

  /// Puts [text] at the end of a note, kept as it is.
  Future<void> addQuote(rs.NoteDto note, String text) async {
    final saved = await save(note.copyWith(body: withQuote(note.body, text)));
    if (saved != null) core.notes.show('Added to "${noteLine(saved.title, saved.body)}"');
  }

  /// Where [pane] is, for the notes that show there. Null for a terminal
  /// on another computer of yours, or a replay.
  NotePlace? placeOf(TermController pane) {
    if (pane.replay || pane.deviceId != null) return null;
    final hostId = pane.hostId;
    if (hostId != null) return (hostId: hostId, folder: null, label: core.library.host(hostId)?.label ?? pane.label);
    if (!pane.local) return null;
    final frame = pane.frame;
    final raw = frame?.cwd ?? term.termCurrentDir(id: pane.id);
    if (raw == null || raw.isEmpty) return null;
    final folder = homeFolder(raw, frame?.home ?? homeDir);
    return (hostId: null, folder: folder, label: folder);
  }

  /// The notes that show in a terminal at [place], and are not shut there.
  List<rs.NoteDto> at(NotePlace? place) {
    if (place == null) return const [];
    return [
      for (final n in live)
        if (!n.floating && _fits(n, place) && !_dismissed.contains(_key(n, place))) n,
    ];
  }

  /// Notes that show at [place] or float: the ones a terminal's text can be
  /// added to.
  List<rs.NoteDto> near(NotePlace? place) => [
    ...floating,
    for (final n in live)
      if (!n.floating && place != null && _fits(n, place)) n,
  ];

  bool _fits(rs.NoteDto n, NotePlace place) {
    final hostId = place.hostId;
    if (hostId != null) return n.hosts.contains(hostId);
    final folder = n.folder;
    return folder != null && place.folder != null && inFolder(place.folder!, folder);
  }

  String _key(rs.NoteDto n, NotePlace place) => '${n.id} ${place.hostId ?? place.folder}';

  /// Shuts a note on a terminal's place, until Somme starts again.
  void dismiss(rs.NoteDto n, NotePlace place) {
    _dismissed.add(_key(n, place));
    notifyListeners();
  }
}

/// The keys for a new note from anywhere: ⌥⌘N on the Mac (⇧⌘N is New
/// Board), Ctrl+Shift+M elsewhere (Ctrl+Shift+Alt+N is New Board there).
SingleActivator get quickNoteKey => os.isMac
    ? const SingleActivator(LogicalKeyboardKey.keyN, meta: true, alt: true)
    : const SingleActivator(LogicalKeyboardKey.keyM, control: true, shift: true);

String get quickNoteLabel => os.isMac ? '⌥⌘N' : 'Ctrl+Shift+M';

/// This computer's home folder.
String? get homeDir => Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];

/// A note not saved yet.
rs.NoteDto newNote({String title = '', String body = '', List<String> hosts = const [], String? folder, bool floating = false, String color = ''}) =>
    rs.NoteDto(
      id: '',
      title: title,
      body: body,
      color: color,
      pinned: false,
      floating: floating,
      folded: false,
      archived: false,
      hosts: hosts,
      folder: folder,
      createdAt: 0,
      updatedAt: 0,
    );

extension NoteEdit on rs.NoteDto {
  rs.NoteDto copyWith({
    String? title,
    String? body,
    String? color,
    bool? pinned,
    bool? floating,
    bool? folded,
    bool? archived,
    List<String>? hosts,
    String? Function()? folder,
  }) => rs.NoteDto(
    id: id,
    title: title ?? this.title,
    body: body ?? this.body,
    color: color ?? this.color,
    pinned: pinned ?? this.pinned,
    floating: floating ?? this.floating,
    folded: folded ?? this.folded,
    archived: archived ?? this.archived,
    hosts: hosts ?? this.hosts,
    folder: folder == null ? this.folder : folder(),
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  String get line => noteLine(title, body);
}
