import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:re_editor/re_editor.dart';

import '../../core/core.dart';
import '../../src/rust/api/lsp.dart' as ls;
import '../terminal/term_tab.dart';
import 'editor_model.dart';

/// Suggestions for the word at the cursor.
class Suggest {
  Suggest({required this.items, required this.line, required this.character});
  final List<ls.LspItem> items;

  /// Where the cursor was when they were asked for.
  final int line, character;

  /// The one that Enter picks.
  int index = 0;
}

/// What a server says about a name, or about what is wrong at a place.
class HoverNote {
  const HoverNote({required this.line, required this.character, required this.problems, this.about});
  final int line, character;

  /// What is wrong there.
  final List<ls.LspProblem> problems;

  /// What the name there is, as Markdown.
  final String? about;
}

/// Passes on what servers say to the open files it is about.
class _Hub {
  static final docs = <int, CodeHelp>{};
  static final all = <CodeHelp>{};
  static StreamSubscription<ls.LspEvent>? _events;

  static void start() {
    _events ??= ls.lspEvents().listen((event) {
      switch (event) {
        case ls.LspEvent_Problems(:final doc, :final problems):
          docs[doc]?._problemsCame(problems);
        case ls.LspEvent_Changed():
          for (final help in all.toList()) {
            help._tell();
          }
        case ls.LspEvent_Installed():
          for (final help in all.toList()) {
            help._installEnded();
          }
      }
    });
  }
}

/// Code help for one open file, from a language server: its problems,
/// suggestions while typing, what a name is and where it is defined.
class CodeHelp extends ChangeNotifier {
  CodeHelp(this.file) {
    _Hub.start();
    _Hub.all.add(this);
    _seen = file.code.codeLines;
    file.code.addListener(_codeChanged);
    // A new file is put beside its terminal right after it is made.
    scheduleMicrotask(look);
  }

  final EditorFile file;
  bool _gone = false;

  /// Typing pauses this long before the server gets the new text, so its
  /// problems follow without a message for every letter.
  static const _pause = Duration(milliseconds: 300);

  // ---- the server

  /// What helps with the file. Null while it is looked for.
  ls.LspHelp? help;
  int _looks = 0;

  /// The number the core knows the file by, when a server helps.
  int? get doc => switch (help) {
    ls.LspHelp_Server(:final doc) => doc,
    _ => null,
  };

  ls.LspStatus? get status {
    final doc = this.doc;
    return doc == null ? null : ls.lspStatus(doc: doc);
  }

  /// The server is there to ask.
  bool get ready => status is ls.LspStatus_Ready;

  CodeLineEditingController get _code => file.code;

  /// The terminal beside the file's editor: servers are looked for where
  /// its shell looks for programs.
  int? get _term {
    for (final tab in core.work.tabs) {
      if (tab is TermTab && (tab.editor?.files.contains(file) ?? false)) return tab.pane.id;
    }
    return null;
  }

  /// Finds what helps with the file, and starts it when it may run.
  Future<void> look() async {
    final run = ++_looks;
    ls.LspHelp found;
    try {
      found = await ls.lspOpen(path: file.path, text: _code.text, term: _term);
    } on Object {
      found = const ls.LspHelp.nothing(reason: '');
    }
    if (_gone || run != _looks) {
      if (found case ls.LspHelp_Server(:final doc)) ls.lspClose(doc: doc);
      return;
    }
    _drop();
    help = found;
    if (found case ls.LspHelp_Server(:final doc)) {
      _Hub.docs[doc] = this;
      // The text may have changed while the server was looked for.
      _stale = true;
      _syncSoon();
    }
    if (found case ls.LspHelp_Installable(:final package)) _watchInstall(package);
    _tell();
  }

  /// Lets go of the server's side of the file.
  void _drop() {
    final doc = this.doc;
    if (doc == null) return;
    _Hub.docs.remove(doc);
    ls.lspClose(doc: doc);
    problems = const [];
    suggest = null;
    hover = null;
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  /// The file has a new name, so maybe another language.
  void moved() => look();

  // ---- trusting a folder

  /// Lets servers run in the file's project folder, and starts them for
  /// every open file that waited for it.
  void trust() {
    final found = help;
    if (found is! ls.LspHelp_Untrusted) return;
    try {
      ls.lspTrust(root: found.root);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    for (final other in _Hub.all.toList()) {
      if (other.help is ls.LspHelp_Untrusted) other.look();
    }
  }

  // ---- installing a server

  Timer? _installTimer;

  /// How far the install of the file's server has got.
  ls.LspInstall get install {
    final found = help;
    if (found is! ls.LspHelp_Installable) return const ls.LspInstall.idle();
    try {
      return ls.lspInstallState(package: found.package);
    } on Object {
      return const ls.LspInstall.idle();
    }
  }

  void startInstall() {
    final found = help;
    if (found is! ls.LspHelp_Installable) return;
    try {
      ls.lspInstall(package: found.package);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    // Every file that waits for this package shows how it goes.
    for (final other in _Hub.all.toList()) {
      if (other.help case ls.LspHelp_Installable(:final package) when package == found.package) other._watchInstall(package);
    }
  }

  void stopInstall() {
    final found = help;
    if (found is ls.LspHelp_Installable) ls.lspInstallCancel(package: found.package);
  }

  /// Shows an install's steps while it runs.
  void _watchInstall(String package) {
    _installTimer?.cancel();
    final now = install;
    if (now is ls.LspInstall_Idle || now is ls.LspInstall_Failed) return _tell();
    _installTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => _tell());
    _tell();
  }

  void _installEnded() {
    if (help is! ls.LspHelp_Installable) return;
    _installTimer?.cancel();
    _installTimer = null;
    // The server may be there now.
    look();
  }

  // ---- keeping the server's text in step

  late CodeLines _seen;

  /// The server has not got the text as it is now.
  bool _stale = false;
  Timer? _syncTimer;

  void _syncSoon() {
    _syncTimer?.cancel();
    _syncTimer = Timer(_pause, () {
      final doc = this.doc;
      final text = _takeText();
      if (doc != null && text != null) ls.lspSync(doc: doc, text: text);
    });
  }

  /// The text to give the server with a question: null when it has it.
  String? _takeText() {
    if (!_stale) return null;
    _stale = false;
    _syncTimer?.cancel();
    return _code.text;
  }

  /// The file was saved. Some servers only look at the code then.
  void saved() {
    final doc = this.doc;
    if (doc == null) return;
    _stale = false;
    _syncTimer?.cancel();
    ls.lspSaved(doc: doc, text: _code.text);
  }

  // ---- problems

  /// What the server found wrong in the file.
  List<ls.LspProblem> problems = const [];

  void _problemsCame(List<ls.LspProblem> found) {
    problems = found;
    _tell();
  }

  /// The problems at a place, the worst first.
  List<ls.LspProblem> problemsAt(int line, int character) {
    final found = [
      for (final problem in problems)
        if (_holds(problem.span, line, character)) problem,
    ];
    return found..sort((a, b) => a.severity.compareTo(b.severity));
  }

  static bool _holds(ls.LspSpan span, int line, int character) {
    if (line < span.line || line > span.endLine) return false;
    if (line == span.line && character < span.character) return false;
    // A problem with no width is at the one place it names.
    final empty = span.line == span.endLine && span.character == span.endCharacter;
    return line != span.endLine || (empty ? character <= span.endCharacter : character < span.endCharacter);
  }

  /// Puts the cursor on the next problem after it, going round.
  void nextProblem() {
    if (problems.isEmpty) return;
    final sorted = problems.toList()
      ..sort((a, b) => a.span.line != b.span.line ? a.span.line.compareTo(b.span.line) : a.span.character.compareTo(b.span.character));
    final at = _cursor;
    final next = sorted.firstWhere(
      (problem) => problem.span.line > at.$1 || (problem.span.line == at.$1 && problem.span.character > at.$2),
      orElse: () => sorted.first,
    );
    goTo(next.span.line, next.span.character);
  }

  // ---- where things are

  /// The cursor's line in the file and its place in the line.
  (int, int) get _cursor => (_code.index2lineIndex(_code.selection.extentIndex), _code.selection.extentOffset);

  /// Puts the cursor at a place in the file, and shows it.
  void goTo(int line, int character) => file.goToPlace(line, character);

  // ---- suggestions

  /// What to show under the cursor. Null when there is nothing to pick.
  Suggest? suggest;
  int _asks = 0;

  /// The cursor's line up to the cursor, as it was after the last change.
  (int, String)? _before;

  /// A suggestion is being put in the text: that is not typing.
  bool _putting = false;

  void _codeChanged() {
    if (_gone) return;
    final now = _code.codeLines;
    final edited = !identical(now, _seen);
    if (edited) {
      _seen = now;
      _stale = true;
      _syncSoon();
    }
    if (hover != null) {
      hover = null;
      _tell();
    }
    final selection = _code.selection;
    if (doc == null || !selection.isCollapsed || _code.isComposing) return closeSuggest();
    final line = _code.index2lineIndex(selection.extentIndex);
    final text = now[selection.extentIndex].text;
    final before = text.substring(0, selection.extentOffset.clamp(0, text.length));
    final last = _before;
    _before = (line, before);
    // A move of the cursor alone puts the suggestions away.
    if (!edited || _putting) return closeSuggest();
    final open = suggest != null;
    // Letters were typed when the line before the cursor only grew.
    final typed = last != null && last.$1 == line && before.length > last.$2.length && before.startsWith(last.$2) ? before.substring(last.$2.length) : '';
    // More than a letter at once is pasted, not typed.
    final ask = typed.isNotEmpty ? typed.length <= 2 && ls.lspIsTrigger(doc: doc!, typed: typed) : (open && _wordEnds(before));
    if (!ask) return closeSuggest();
    _ask(line, selection.extentOffset, before);
  }

  /// Whether the text before the cursor ends in a word, as after a letter
  /// of it was deleted.
  static bool _wordEnds(String before) => RegExp(r'[\p{L}\p{N}_$]$', unicode: true).hasMatch(before);

  /// Asks for suggestions at the cursor, as a key does.
  void askSuggest() {
    final selection = _code.selection;
    if (doc == null || !selection.isCollapsed) return;
    final text = _code.codeLines[selection.extentIndex].text;
    _ask(_code.index2lineIndex(selection.extentIndex), selection.extentOffset, text.substring(0, selection.extentOffset.clamp(0, text.length)));
  }

  bool _still(int line, int character) => !_gone && _cursor == (line, character) && _code.selection.isCollapsed;

  Future<void> _ask(int line, int character, String before) async {
    final doc = this.doc;
    if (doc == null) return;
    final run = ++_asks;
    try {
      final found = await ls.lspComplete(doc: doc, text: _takeText(), line: line, character: character, before: before);
      if (run != _asks || !_still(line, character)) return;
      _show(found.items, line, character);
      if (!found.more) return;
      // The server had more than it gave: what it gives for the longer
      // word takes their place, if the word is still the same then.
      final more = await ls.lspCompleteMore(doc: doc, text: _takeText(), line: line, character: character, before: before);
      if (run != _asks || !_still(line, character)) return;
      _show(more, line, character);
    } on Object {
      if (run == _asks) closeSuggest();
    }
  }

  void _show(List<ls.LspItem> items, int line, int character) {
    // The one that was picked stays picked while it is still offered.
    final picked = suggest?.items.elementAtOrNull(suggest!.index)?.label;
    final next = items.isEmpty ? null : Suggest(items: items, line: line, character: character);
    if (next != null && picked != null) {
      final at = items.indexWhere((item) => item.label == picked);
      if (at > 0 && suggest!.index > 0) next.index = at;
    }
    suggest = next;
    _tell();
  }

  void closeSuggest() {
    _asks++;
    if (suggest == null) return;
    suggest = null;
    _tell();
  }

  /// Moves the pick up or down, going round.
  void stepSuggest(int by) {
    final shown = suggest;
    if (shown == null) return;
    shown.index = (shown.index + by) % shown.items.length;
    _tell();
  }

  /// Puts a suggestion in the text: the picked one, or the one at `index`.
  void accept([int? index]) {
    final shown = suggest;
    if (shown == null) return;
    final item = shown.items[index ?? shown.index];
    closeSuggest();
    // From the last place back, so the places of the others stay true.
    final edits = [item.edit, ...item.moreEdits]
      ..sort((a, b) => a.span.line != b.span.line ? b.span.line.compareTo(a.span.line) : b.span.character.compareTo(a.span.character));
    var cursor = _endOf(item.edit);
    _putting = true;
    _code.runRevocableOp(() {
      var passed = false;
      for (final edit in edits) {
        if (!_put(edit)) continue;
        if (identical(edit, item.edit)) {
          passed = true;
        } else if (passed) {
          // An edit above the word, like a new import, moves it down.
          cursor = (cursor.$1 + '\n'.allMatches(edit.text).length - (edit.span.endLine - edit.span.line), cursor.$2);
        }
      }
      final at = _code.lineIndex2Index(cursor.$1.clamp(0, _code.lineCount - 1));
      _code.selection = CodeLineSelection.collapsed(index: at.index, offset: cursor.$2.clamp(0, _code.codeLines[at.index].text.length));
    });
    _putting = false;
  }

  /// Where the cursor is after an edit is made: at the end of its text.
  static (int, int) _endOf(ls.LspEdit edit) {
    final lines = edit.text.split('\n');
    return lines.length == 1 ? (edit.span.line, edit.span.character + edit.text.length) : (edit.span.line + lines.length - 1, lines.last.length);
  }

  /// Makes one edit. False when its place is inside folded lines.
  bool _put(ls.LspEdit edit) {
    final lines = _code.lineCount;
    if (edit.span.line >= lines) return false;
    final start = _code.lineIndex2Index(edit.span.line), end = _code.lineIndex2Index(edit.span.endLine.clamp(0, lines - 1));
    if (start.chunkIndex >= 0 || end.chunkIndex >= 0) return false;
    final first = _code.codeLines[start.index].text, last = _code.codeLines[end.index].text;
    _code.selection = CodeLineSelection(
      baseIndex: start.index,
      baseOffset: edit.span.character.clamp(0, first.length),
      extentIndex: end.index,
      extentOffset: edit.span.endLine >= lines ? last.length : edit.span.endCharacter.clamp(0, last.length),
    );
    _code.replaceSelection(edit.text);
    return true;
  }

  // ---- what a name is

  /// What to show beside the pointer. Null when there is nothing to say.
  HoverNote? hover;
  int _hovers = 0;

  /// Asks what is at a place, for the pointer resting there.
  Future<void> hoverAt(int line, int character) async {
    final run = ++_hovers;
    final found = problemsAt(line, character);
    String? about;
    final doc = this.doc;
    if (doc != null && ready) {
      try {
        about = await ls.lspHover(doc: doc, text: _takeText(), line: line, character: character);
      } on Object {
        about = null;
      }
    }
    if (_gone || run != _hovers) return;
    hover = found.isEmpty && about == null ? null : HoverNote(line: line, character: character, problems: found, about: about);
    _tell();
  }

  void closeHover() {
    _hovers++;
    if (hover == null) return;
    hover = null;
    _tell();
  }

  // ---- where a name is defined

  /// Goes to where the name at a place is defined: at the cursor, when no
  /// place is given. `open` opens another file at a place in it.
  Future<void> goToDefinition({int? line, int? character, required Future<void> Function(String path, int line, int character) open}) async {
    final doc = this.doc;
    if (doc == null) return;
    final at = _cursor;
    final List<ls.LspPlace> found;
    try {
      found = await ls.lspDefinition(doc: doc, text: _takeText(), line: line ?? at.$1, character: character ?? at.$2);
    } on Object catch (e) {
      core.notes.show("Couldn't find the definition. ${sayError(e)}", bad: true);
      return;
    }
    if (_gone) return;
    if (found.isEmpty) return core.notes.show('No definition found.');
    final place = found.first;
    if (place.path == file.path) return goTo(place.line, place.character);
    await open(place.path, place.line, place.character);
  }

  // ---- tidying

  /// The file's text, tidied by the server. Null when there is nothing to
  /// change. Throws what the server says when it can't.
  Future<String?> tidy() async {
    final doc = this.doc;
    if (doc == null) return null;
    _stale = false;
    _syncTimer?.cancel();
    return ls.lspFormat(doc: doc, text: _code.text);
  }

  @override
  void dispose() {
    _gone = true;
    _syncTimer?.cancel();
    _installTimer?.cancel();
    file.code.removeListener(_codeChanged);
    _Hub.all.remove(this);
    _drop();
    super.dispose();
  }
}
