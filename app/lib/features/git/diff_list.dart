import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:re_highlight/re_highlight.dart';

import '../../core/core.dart';
import '../../src/rust/api/git.dart' as git;
import '../../theme/tokens.dart';
import '../../widgets/pressable.dart';
import '../editor/code_theme.dart';
import '../editor/languages.dart';

/// Files with more changed lines than this start folded.
const _foldLines = 1000;

/// Files with more diff lines than this show without code colors.
const _maxColorLines = 4000;

/// Which files of a diff are folded. A file the user did not touch folds by
/// itself when it is deleted or very long.
class DiffFolds extends ChangeNotifier {
  final Map<String, bool> _set = {};

  bool folded(git.FileDiff file) => _set[file.path] ?? (file.status == git.FileStatus.deleted || file.added + file.removed > _foldLines);

  void fold(git.FileDiff file, bool folded) {
    _set[file.path] = folded;
    notifyListeners();
  }
}

enum _Kind { gap, file, hunk, line, note }

/// One line of the long list of diffs.
class _Row {
  const _Row(this.kind, [this.f = 0, this.h = 0, this.l = 0]);
  final _Kind kind;
  final int f, h, l;
}

/// Code colors for one file: by hunk, then line, the colored pieces of the
/// line. Null for a line that has none.
typedef _FileColors = List<List<List<InlineSpan>?>>;

final _highlighter = Highlight();
final _known = <String>{};

/// Tabs as four spaces, so code lines up.
String _tabs(String text) => text.replaceAll('\t', '    ');

/// The lines of `code`, each as its colored pieces.
List<List<InlineSpan>> _colorLines(String code, Lang lang, Map<String, TextStyle> theme) {
  final mode = lang.mode;
  if (mode == null) return const [];
  if (_known.add(lang.id)) _highlighter.registerLanguage(lang.id, mode);
  final result = _highlighter.highlight(code: code, language: lang.id);
  final renderer = TextSpanRenderer(null, theme);
  result.render(renderer);
  final lines = <List<InlineSpan>>[[]];
  void walk(InlineSpan span, TextStyle? inherited) {
    if (span is! TextSpan) return;
    final style = span.style ?? inherited;
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      final parts = text.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) lines.add([]);
        if (parts[i].isNotEmpty) lines.last.add(TextSpan(text: parts[i], style: style));
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child, style);
    }
  }

  final span = renderer.span;
  if (span != null) walk(span, null);
  return lines;
}

/// Colors a file's diff. Each side is read as one text: the old side has
/// the removed lines, the new side the added ones, and both keep the lines
/// around them that did not change, so the code still makes sense.
_FileColors? _colorFile(git.FileDiff file, Map<String, TextStyle> theme) {
  final lang = detectLanguage(file.path);
  if (lang == null || lang.mode == null) return null;
  if (file.hunks.fold<int>(0, (n, hunk) => n + hunk.lines.length) > _maxColorLines) return null;
  final before = StringBuffer(), after = StringBuffer();
  var beforeAt = 0, afterAt = 0;
  // By hunk, then line: the side it shows from, and its line there.
  final where = <List<(bool, int)?>>[];
  for (final hunk in file.hunks) {
    final at = <(bool, int)?>[];
    for (final line in hunk.lines) {
      final text = _tabs(line.text);
      switch (line.kind) {
        case git.LineKind.removed:
          before.writeln(text);
          at.add((false, beforeAt++));
        case git.LineKind.added:
          after.writeln(text);
          at.add((true, afterAt++));
        case git.LineKind.context:
          before.writeln(text);
          beforeAt++;
          after.writeln(text);
          at.add((true, afterAt++));
        case git.LineKind.note:
          at.add(null);
      }
    }
    where.add(at);
  }
  try {
    final old = _colorLines(before.toString(), lang, theme), fresh = _colorLines(after.toString(), lang, theme);
    return [
      for (final hunk in where)
        [
          for (final at in hunk)
            if (at == null) null else (at.$1 ? fresh : old).elementAtOrNull(at.$2),
        ],
    ];
  } on Object {
    // Code the highlighter can't read shows plain.
    return null;
  }
}

(String, Color) statusMark(git.FileStatus status, Tokens t) => switch (status) {
  git.FileStatus.modified => ('M', t.warn),
  git.FileStatus.added => ('A', t.ok),
  git.FileStatus.untracked => ('U', t.ok),
  git.FileStatus.deleted => ('D', t.bad),
  git.FileStatus.renamed => ('R', t.accentText),
};

IconData _statusIcon(git.FileStatus status) => switch (status) {
  git.FileStatus.modified => LucideIcons.filePen,
  git.FileStatus.added || git.FileStatus.untracked => LucideIcons.filePlus,
  git.FileStatus.deleted => LucideIcons.fileMinus,
  git.FileStatus.renamed => LucideIcons.arrowRightLeft,
};

/// `src/ui/` and `main.rs` from `src/ui/main.rs`.
(String, String) splitPath(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? ('', path) : (path.substring(0, cut + 1), path.substring(cut + 1));
}

/// The height of a line of a diff, and the size of its letters.
(double, double) diffMetrics() {
  final size = core.settings.fontSize.clamp(6, 72) * .9;
  return (size, (size * 1.6).roundToDouble());
}

/// Diffs of files in one long list: a bar for each file, then its changed
/// lines with their numbers.
class DiffList extends StatefulWidget {
  const DiffList({super.key, required this.files, required this.folds, this.version = 0});
  final List<git.FileDiff> files;
  final DiffFolds folds;

  /// Goes up when the files were read anew.
  final int version;

  @override
  State<DiffList> createState() => DiffListState();
}

class DiffListState extends State<DiffList> {
  final _down = ScrollController();
  final _across = ScrollController();
  List<_Row> _rows = const [];

  /// The most characters a line has, which sets how wide the list scrolls.
  int _widest = 0;
  int _version = -1;

  /// Code colors by file, made the first time a file's lines show.
  final Map<int, _FileColors?> _colors = {};
  final Set<int> _coloring = {};

  List<git.FileDiff> get _list => widget.files;
  DiffFolds get _folds => widget.folds;

  @override
  void initState() {
    super.initState();
    _folds.addListener(_changed);
    _build();
  }

  @override
  void didUpdateWidget(DiffList old) {
    super.didUpdateWidget(old);
    if (old.folds != widget.folds) {
      old.folds.removeListener(_changed);
      widget.folds.addListener(_changed);
    }
    if (old.files != widget.files || old.version != widget.version || old.folds != widget.folds) _build();
  }

  @override
  void dispose() {
    _folds.removeListener(_changed);
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_build);
  }

  void _build() {
    if (_version != widget.version) {
      _version = widget.version;
      _colors.clear();
      _coloring.clear();
    }
    final rows = <_Row>[];
    var widest = 0;
    for (final (f, file) in _list.indexed) {
      if (f > 0) rows.add(const _Row(_Kind.gap));
      rows.add(_Row(_Kind.file, f));
      if (_folds.folded(file)) continue;
      if (file.binary || file.hunks.isEmpty) {
        rows.add(_Row(_Kind.note, f));
        continue;
      }
      for (final (h, hunk) in file.hunks.indexed) {
        rows.add(_Row(_Kind.hunk, f, h));
        widest = math.max(widest, hunk.header.length);
        for (final (l, line) in hunk.lines.indexed) {
          final length = line.text.length + 3 * '\t'.allMatches(line.text).length;
          if (length > widest) widest = length;
          rows.add(_Row(_Kind.line, f, h, l));
        }
      }
    }
    _rows = rows;
    _widest = widest;
  }

  /// Unfolds a file and scrolls its diff to the top.
  void show(int f) {
    final file = _list.elementAtOrNull(f);
    if (file == null) return;
    if (_folds.folded(file)) _folds.fold(file, false);
    final at = _rows.indexWhere((row) => row.kind == _Kind.file && row.f == f);
    if (at < 0) return;
    final (_, rowH) = diffMetrics();
    // The list is as long as its rows say only after it is laid out again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_down.hasClients) return;
      _down.animateTo(math.min(at * rowH, _down.position.maxScrollExtent), duration: Motion.medium, curve: Motion.easeOut);
    });
  }

  /// The colored pieces of a line, once its file has been read. Reading
  /// starts when a line of the file first shows.
  List<InlineSpan>? _spans(_Row row, Map<String, TextStyle> theme) {
    final f = row.f;
    if (!_colors.containsKey(f)) {
      if (_coloring.add(f)) {
        final version = _version;
        final file = _list[f];
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || version != _version) return;
          final made = _colorFile(file, theme);
          setState(() => _colors[f] = made);
        });
      }
      return null;
    }
    return _colors[f]?.elementAtOrNull(row.h)?.elementAtOrNull(row.l);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (size, rowH) = diffMetrics();
    return _diffs(t, size, rowH);
  }

  Widget _diffs(Tokens t, double size, double rowH) {
    final code = t.code.copyWith(fontSize: size, height: 1.2);
    final painter = TextPainter(
      text: TextSpan(text: 'MMMMMMMMMM', style: code),
      textDirection: TextDirection.ltr,
    )..layout();
    final charW = painter.width / 10;
    painter.dispose();
    final numberW = (size * 3.6).roundToDouble(), signW = (size * 1.4).roundToDouble();
    final theme = syntaxTheme(t);
    return LayoutBuilder(
      builder: (context, box) {
        final width = math.max(box.maxWidth, numberW * 2 + signW + _widest * charW + 32);
        return SingleChildScrollView(
          controller: _across,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: ListView.builder(
              controller: _down,
              itemExtent: rowH,
              itemCount: _rows.length,
              itemBuilder: (context, i) => _row(t, _rows[i], code, theme, numberW, signW, box.maxWidth),
            ),
          ),
        );
      },
    );
  }

  Widget _row(Tokens t, _Row row, TextStyle code, Map<String, TextStyle> theme, double numberW, double signW, double shown) {
    final files = _list;
    switch (row.kind) {
      case _Kind.gap:
        return const SizedBox.shrink();
      case _Kind.file:
        final file = files[row.f];
        final folded = _folds.folded(file);
        final (dir, name) = splitPath(file.path);
        final (_, color) = statusMark(file.status, t);
        final old = file.oldPath;
        return Pressable(
          onTap: () => _folds.fold(file, !folded),
          radius: 0,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            decoration: BoxDecoration(
              color: s.hovered ? t.f2 : t.f1,
              border: Border(
                top: BorderSide(color: t.line),
                bottom: BorderSide(color: t.line),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: folded ? 0 : .25,
                  duration: Motion.fast,
                  curve: Motion.easeOut,
                  child: Icon(LucideIcons.chevronRight, size: 13, color: t.t3),
                ),
                const SizedBox(width: 7),
                Icon(_statusIcon(file.status), size: 13, color: color),
                const SizedBox(width: 8),
                if (old != null) Text('$old → ', style: t.small.copyWith(height: 1.2)),
                Text(dir, style: t.small.copyWith(height: 1.2)),
                Text(
                  name,
                  style: t.body.copyWith(fontSize: 12.5 * t.uiScale, fontWeight: FontWeight.w600, height: 1.2),
                ),
                const SizedBox(width: 10),
                Text('+${file.added}', style: t.caption.copyWith(color: t.ok, height: 1.2)),
                const SizedBox(width: 5),
                Text('−${file.removed}', style: t.caption.copyWith(color: t.bad, height: 1.2)),
              ],
            ),
          ),
        );
      case _Kind.hunk:
        return Container(
          color: t.accentText.withValues(alpha: .07),
          padding: EdgeInsets.only(left: numberW * 2 + 8),
          alignment: Alignment.centerLeft,
          child: Text(files[row.f].hunks[row.h].header, maxLines: 1, softWrap: false, style: code.copyWith(color: t.t2)),
        );
      case _Kind.note:
        final file = files[row.f];
        final note = file.binary
            ? 'Binary or large file not shown'
            : switch (file.status) {
                git.FileStatus.renamed => 'Renamed without changes',
                git.FileStatus.untracked || git.FileStatus.added => 'Empty file',
                _ => 'Only the file mode changed',
              };
        return Container(
          padding: EdgeInsets.only(left: numberW * 2 + 8),
          alignment: Alignment.centerLeft,
          child: Text(note, style: t.small.copyWith(height: 1.2)),
        );
      case _Kind.line:
        final line = files[row.f].hunks[row.h].lines[row.l];
        final (sign, tint) = switch (line.kind) {
          git.LineKind.added => ('+', t.ok),
          git.LineKind.removed => ('−', t.bad),
          git.LineKind.context => (' ', null),
          git.LineKind.note => ('', null),
        };
        final spans = line.kind == git.LineKind.note ? null : _spans(row, theme);
        Widget number(int? n) => Container(
          width: numberW,
          color: tint?.withValues(alpha: .08),
          padding: const EdgeInsets.only(right: 8),
          alignment: Alignment.centerRight,
          child: Text(n?.toString() ?? '', style: code.copyWith(color: t.t3)),
        );
        return ColoredBox(
          color: tint?.withValues(alpha: .11) ?? const Color(0x00000000),
          child: Row(
            children: [
              number(line.old),
              number(line.new_),
              SizedBox(
                width: signW,
                child: Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: Text(sign, style: code.copyWith(color: tint ?? t.t3)),
                ),
              ),
              Text.rich(
                spans != null && spans.isNotEmpty ? TextSpan(children: spans) : TextSpan(text: _tabs(line.text)),
                maxLines: 1,
                softWrap: false,
                style: code.copyWith(color: line.kind == git.LineKind.note ? t.t2 : t.tx),
              ),
            ],
          ),
        );
    }
  }
}
