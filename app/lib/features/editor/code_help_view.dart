import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:re_editor/re_editor.dart';

import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/lsp.dart' as ls;
import '../../theme/tokens.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'code_help.dart';
import 'editor_model.dart';

/// Where the code's lines and letters are on screen. The editor does not
/// say, so this measures them the way it lays them out: one line under
/// the other, never wrapped.
class CodePlaces {
  const CodePlaces({required this.file, required this.gutter, required this.style, required this.padding, required this.barHeight});

  final EditorFile file;

  /// The line numbers, to know how wide they are.
  final GlobalKey gutter;

  /// How the code's letters are drawn.
  final TextStyle style;
  final EdgeInsets padding;

  /// How much room the find bar takes over the code now.
  final double Function() barHeight;

  double get top => barHeight();
  double get lineHeight => style.fontSize! * style.height!;

  double get gutterWidth {
    final numbers = gutter.currentContext?.findRenderObject();
    return numbers is RenderBox && numbers.hasSize ? numbers.size.width : 0;
  }

  static double _offset(ScrollController scroller) => scroller.hasClients ? scroller.offset : 0;

  Offset get scrolled => Offset(_offset(file.scroll.horizontalScroller), _offset(file.scroll.verticalScroller));

  /// Rings when the code is scrolled.
  Listenable get scrolls => Listenable.merge([file.scroll.verticalScroller, file.scroll.horizontalScroller]);

  /// Where the lines' text starts.
  double get textLeft => gutterWidth + padding.left - scrolled.dx;

  /// The top of a line that shows, by its place among them.
  double rowTop(int row) => top + padding.top + row * lineHeight - scrolled.dy;

  static final _cells = <String, double>{};
  static final _plain = RegExp(r'^[\x20-\x7e]*$');

  /// How wide one letter is.
  double get cell => _cells['${style.fontFamily} ${style.fontSize}'] ??= _measure('0');

  double _measure(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  double widthOf(String text) => text.isEmpty ? 0 : (_plain.hasMatch(text) ? cell * text.length : _measure(text));

  /// The top left of a place in the text. Null when its line is folded
  /// away or not there.
  Offset? at(int line, int character) {
    final code = file.code;
    if (line < 0 || line >= code.lineCount) return null;
    final index = code.lineIndex2Index(line);
    if (index.chunkIndex >= 0) return null;
    final text = code.codeLines[index.index].text;
    return Offset(textLeft + widthOf(text.substring(0, character.clamp(0, text.length))), rowTop(index.index));
  }

  /// The place in the text under a point. Null when no letter is there.
  (int, int)? under(Offset point) {
    final lines = file.code.codeLines;
    final row = ((point.dy - top - padding.top + scrolled.dy) / lineHeight).floor();
    final x = point.dx - textLeft;
    if (point.dy < top || point.dx < gutterWidth || x < 0 || row < 0 || row >= lines.length) return null;
    final text = lines[row].text;
    if (text.length > 4000) return null;
    final int character;
    if (_plain.hasMatch(text)) {
      character = (x / cell).floor();
    } else {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final near = painter.getPositionForOffset(Offset(x, lineHeight / 2)).offset;
      // The nearest gap between letters may be the one after the letter.
      character = near > 0 && painter.getOffsetForCaret(TextPosition(offset: near), Rect.zero).dx > x ? near - 1 : near;
      painter.dispose();
    }
    if (character >= text.length) return null;
    return (file.code.index2lineIndex(row), character);
  }
}

/// Draws a wavy line under what a language server found wrong.
class ProblemsPainter extends CustomPainter {
  ProblemsPainter({required this.help, required this.places, required this.error, required this.warning, required this.other})
    : super(repaint: Listenable.merge([help, places.file.code, places.scrolls]));

  final CodeHelp help;
  final CodePlaces places;
  final Color error, warning, other;

  @override
  void paint(Canvas canvas, Size size) {
    final problems = help.problems;
    final code = places.file.code;
    final lines = code.codeLines;
    if (problems.isEmpty || lines.length == 0) return;
    final lineHeight = places.lineHeight, top = places.top, left = places.textLeft;
    // The lines on screen.
    final firstRow = ((places.scrolled.dy - places.padding.top) / lineHeight).floor().clamp(0, lines.length - 1);
    final lastRow = (firstRow + (size.height / lineHeight).ceil() + 1).clamp(0, lines.length - 1);
    final first = code.index2lineIndex(firstRow);
    final lastLine = lines[lastRow];
    final last = code.index2lineIndex(lastRow) + lastLine.lineCount - 1;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(places.gutterWidth, top, size.width, size.height));
    for (final problem in problems) {
      final span = problem.span;
      if (span.endLine < first || span.line > last) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = switch (problem.severity) {
          1 => error,
          2 => warning,
          _ => other,
        };
      for (var line = math.max(span.line, first); line <= math.min(span.endLine, last); line++) {
        final index = code.lineIndex2Index(line);
        if (index.chunkIndex >= 0) continue;
        final text = lines[index.index].text;
        // A line in the middle of a problem is marked from its first letter.
        final from = (line == span.line ? span.character : text.length - text.trimLeft().length).clamp(0, text.length);
        final to = (line == span.endLine ? span.endCharacter : text.length).clamp(0, text.length);
        final start = left + places.widthOf(text.substring(0, from));
        // A problem with no width still shows, one letter wide.
        final end = to > from ? left + places.widthOf(text.substring(0, to)) : start + places.cell;
        _wave(canvas, start, end, places.rowTop(index.index) + lineHeight - 2.5, paint);
      }
    }
    canvas.restore();
  }

  static void _wave(Canvas canvas, double from, double to, double y, Paint paint) {
    const step = 2.0, rise = 1.25;
    final path = Path()..moveTo(from, y + rise);
    var up = true;
    for (var x = from + step; x < to + step; x += step) {
      path.lineTo(math.min(x, to), up ? y - rise : y + rise);
      up = !up;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(ProblemsPainter old) =>
      old.help != help || old.places.style != places.style || old.error != error || old.warning != warning || old.other != other;
}

/// Puts a small panel next to a line of the code: under it or over it,
/// where there is room.
class _Near extends SingleChildLayoutDelegate {
  _Near({required this.line, required this.below, required this.floor});

  /// The line to stay next to. The panel starts at its left.
  final Rect line;

  /// The side to take when both have room.
  final bool below;

  /// Nothing goes over this: the find bar ends here.
  final double floor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.max(0, constraints.maxWidth - 16), maxHeight: math.max(0, constraints.maxHeight - floor - 8));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final under = line.bottom + 2, over = line.top - 2 - child.height;
    final fitsUnder = under + child.height <= size.height - 4, fitsOver = over >= floor + 2;
    final y = below ? (fitsUnder || !fitsOver ? under : over) : (fitsOver || !fitsUnder ? over : under);
    return Offset(line.left.clamp(8.0, math.max(8.0, size.width - child.width - 8)), y.clamp(floor, math.max(floor, size.height - child.height)));
  }

  @override
  bool shouldRelayout(_Near old) => old.line != line || old.below != below || old.floor != floor;
}

/// The suggestions for the word being typed, under the cursor.
class SuggestList extends StatefulWidget {
  const SuggestList({super.key, required this.help, required this.places});
  final CodeHelp help;
  final CodePlaces places;

  @override
  State<SuggestList> createState() => _SuggestListState();
}

class _SuggestListState extends State<SuggestList> {
  final _scroll = ScrollController();

  static const _row = 24.0;
  static const _rows = 8;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the list so the picked row is on it.
  void _showPicked(Suggest shown) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final top = shown.index * _row, view = _scroll.position.viewportDimension, at = _scroll.offset;
      final to = top < at ? top : (top + _row > at + view ? top + _row - view : at);
      if (to != at) _scroll.jumpTo(to.clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final help = widget.help, places = widget.places;
    return ListenableBuilder(
      listenable: Listenable.merge([help, places.scrolls]),
      builder: (context, _) {
        final shown = help.suggest;
        final cursor = shown == null ? null : places.at(shown.line, shown.character);
        if (shown == null || cursor == null) return const SizedBox.shrink();
        // The names line up with the word that is typed.
        final word = shown.items[shown.index].edit.span;
        final start = (word.line == shown.line ? places.at(word.line, word.character) : null) ?? cursor;
        final line = Rect.fromLTWH(math.max(start.dx - 34, places.gutterWidth), cursor.dy, 0, places.lineHeight);
        // The cursor's line is scrolled away.
        if (line.bottom < places.top) return const SizedBox.shrink();
        _showPicked(shown);
        final about = shown.items[shown.index].about;
        final t = context.tk;
        return CustomSingleChildLayout(
          delegate: _Near(line: line, below: true, floor: places.top),
          child: CodeEditorTapRegion(
            child: PopPanel(
              radius: 10,
              child: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: SizedBox(
                        height: math.min(shown.items.length, _rows) * _row,
                        child: ListView.builder(
                          controller: _scroll,
                          padding: EdgeInsets.zero,
                          itemExtent: _row,
                          itemCount: shown.items.length,
                          itemBuilder: (context, i) => _SuggestRow(item: shown.items[i], picked: i == shown.index, onTap: () => help.accept(i)),
                        ),
                      ),
                    ),
                    if (about != null && about.trim().isNotEmpty) ...[
                      Container(height: 1, color: t.line),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 96),
                        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 9), child: _Markdown(about, dim: true)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SuggestRow extends StatelessWidget {
  const _SuggestRow({required this.item, required this.picked, required this.onTap});
  final ls.LspItem item;
  final bool picked;
  final VoidCallback onTap;

  /// A small picture for what kind of thing a suggestion names, by the
  /// protocol's numbers.
  static IconData _icon(int kind) => switch (kind) {
    2 || 3 || 4 => LucideIcons.parentheses,
    5 || 6 || 10 || 12 || 20 || 21 => LucideIcons.variable,
    7 || 8 || 13 || 22 || 25 => LucideIcons.box,
    9 || 17 || 19 => LucideIcons.package,
    14 || 24 => LucideIcons.type,
    15 => LucideIcons.textCursorInput,
    _ => LucideIcons.circleSmall,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final label = item.label;
    final cut = item.matched.clamp(0, label.length);
    final detail = item.detail;
    final name = Text.rich(
      TextSpan(
        children: [
          // What is typed already, in the accent: never bolder.
          TextSpan(
            text: label.substring(0, cut),
            style: TextStyle(color: picked ? t.onAccent : t.accentText),
          ),
          TextSpan(text: label.substring(cut)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: 12.5 * t.uiScale, height: 1.2, color: picked ? t.onAccent : t.tx),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: picked ? t.accent : Colors.transparent, borderRadius: BorderRadius.circular(6)),
        child: Row(
          children: [
            Icon(_icon(item.kind), size: 13, color: picked ? t.onAccent : t.t3),
            const SizedBox(width: 8),
            Expanded(child: name),
            // A few words more, at the row's end.
            if (detail != null && detail.isNotEmpty) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5 * t.uiScale, height: 1.2, color: picked ? t.onAccent.withValues(alpha: .8) : t.t3),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What a server says about the name under the pointer, and what is wrong
/// there, next to its line.
class HoverCard extends StatelessWidget {
  const HoverCard({super.key, required this.help, required this.places, required this.onEnter, required this.onExit});
  final CodeHelp help;
  final CodePlaces places;

  /// The pointer came onto the card, or left it.
  final VoidCallback onEnter, onExit;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([help, places.scrolls]),
      builder: (context, _) {
        final note = help.hover;
        final at = note == null ? null : places.at(note.line, note.character);
        if (note == null || at == null || at.dy + places.lineHeight < places.top) return const SizedBox.shrink();
        final t = context.tk;
        final about = note.about;
        return CustomSingleChildLayout(
          delegate: _Near(line: Rect.fromLTWH(math.max(at.dx - 12, places.gutterWidth), at.dy, 0, places.lineHeight), below: false, floor: places.top),
          child: MouseRegion(
            onEnter: (_) => onEnter(),
            onExit: (_) => onExit(),
            child: CodeEditorTapRegion(
              child: PopPanel(
                radius: 10,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480, maxHeight: 260),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                    // As wide as what it says, and the line between as wide as that.
                    child: IntrinsicWidth(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (i, problem) in note.problems.indexed)
                            Padding(
                              padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                              child: _ProblemLine(problem),
                            ),
                          if (note.problems.isNotEmpty && about != null)
                            Container(width: double.infinity, height: 1, margin: const EdgeInsets.symmetric(vertical: 8), color: t.line),
                          if (about != null) _Markdown(about),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProblemLine extends StatelessWidget {
  const _ProblemLine(this.problem);
  final ls.LspProblem problem;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, color) = switch (problem.severity) {
      1 => (LucideIcons.circleX, t.bad),
      2 => (LucideIcons.triangleAlert, t.warn),
      _ => (LucideIcons.info, t.t3),
    };
    final source = problem.source;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 13, color: color),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: problem.message),
                if (source != null && source.isNotEmpty)
                  TextSpan(
                    text: '  $source',
                    style: TextStyle(color: t.t3),
                  ),
              ],
            ),
            style: TextStyle(fontSize: 12.5 * t.uiScale, height: 1.4, color: t.tx),
          ),
        ),
      ],
    );
  }
}

/// The little Markdown servers write: paragraphs, code and bold.
class _Markdown extends StatelessWidget {
  const _Markdown(this.text, {this.dim = false});
  final String text;

  /// For words under a list, a step quieter.
  final bool dim;

  static final _rule = RegExp(r'^\s*(-{3,}|\*{3,}|_{3,})\s*$');
  static final _heading = RegExp(r'^#{1,6}\s+');
  static final _marks = RegExp(r'`([^`]+)`|\*\*([^*]+)\*\*|\[([^\]]+)\]\([^)]*\)');

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final body = TextStyle(fontSize: 12.5 * t.uiScale, height: 1.4, color: dim ? t.t2 : t.tx);
    final mono = TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: 12 * t.uiScale, height: 1.45, color: dim ? t.t2 : t.tx);
    final parts = <Widget>[];
    final words = <String>[];
    List<String>? code;

    void endWords() {
      if (words.isEmpty) return;
      final spans = <InlineSpan>[];
      for (final (i, line) in words.indexed) {
        final heading = _heading.hasMatch(line);
        final shown = (i == 0 ? '' : '\n') + line.replaceFirst(_heading, '');
        var at = 0;
        for (final mark in _marks.allMatches(shown)) {
          if (mark.start > at) spans.add(TextSpan(text: shown.substring(at, mark.start)));
          if (mark.group(1) case final inCode?) {
            spans.add(TextSpan(text: inCode, style: mono.copyWith(height: null)));
          } else if (mark.group(2) case final strong?) {
            spans.add(
              TextSpan(
                text: strong,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            );
          } else {
            spans.add(TextSpan(text: mark.group(3)));
          }
          at = mark.end;
        }
        final rest = TextSpan(text: shown.substring(at));
        spans.add(
          heading
              ? TextSpan(
                  children: [rest],
                  style: const TextStyle(fontWeight: FontWeight.w600),
                )
              : rest,
        );
      }
      parts.add(Text.rich(TextSpan(children: spans), style: body));
      words.clear();
    }

    void endCode(List<String> lines) {
      if (lines.isEmpty) return;
      parts.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(6)),
          child: Text(lines.join('\n'), style: mono),
        ),
      );
    }

    for (final line in text.trim().split('\n')) {
      if (line.trimLeft().startsWith('```')) {
        if (code == null) {
          endWords();
          code = [];
        } else {
          endCode(code);
          code = null;
        }
      } else if (code != null) {
        code.add(line);
      } else if (line.trim().isEmpty) {
        endWords();
      } else if (_rule.hasMatch(line)) {
        endWords();
        parts.add(Container(height: 1, color: t.line));
      } else {
        words.add(line);
      }
    }
    if (code != null) endCode(code);
    endWords();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, part) in parts.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 7),
            child: part,
          ),
      ],
    );
  }
}

/// How many problems the file has, in its status line. A click goes to
/// the next one.
class ProblemCount extends StatelessWidget {
  const ProblemCount({super.key, required this.help});
  final CodeHelp help;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final count = help.problems.length;
    if (count == 0) return const SizedBox.shrink();
    final color = help.problems.any((problem) => problem.severity == 1) ? t.bad : t.warn;
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: Tooltip(
        message: count == 1 ? '1 problem. Click to go to it' : '$count problems. Click to go to the next one',
        waitDuration: const Duration(milliseconds: 500),
        child: Pressable(
          radius: 5,
          label: count == 1 ? '1 problem' : '$count problems',
          onTap: help.nextProblem,
          builder: (context, s) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.triangleAlert, size: 12, color: color),
                const SizedBox(width: 4),
                Text('$count', style: t.caption.copyWith(color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What helps with the file, in its status line: the server's name, or
/// what to do to get one.
class HelpState extends StatelessWidget {
  const HelpState({super.key, required this.help});
  final CodeHelp help;

  static String _megabytes(int bytes) => '${(bytes / 1000000).ceil()} MB';

  Future<void> _trust(BuildContext context, ls.LspHelp_Untrusted found) async {
    final yes = await confirm(
      context,
      title: 'Turn on code help for this folder?',
      text: '${found.server} will read ${found.root} and can run code from it, like build scripts. Only turn this on for folders you trust.',
      action: 'Trust Folder',
      danger: false,
    );
    if (yes) help.trust();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget words(String text, {Color? color}) => Flexible(
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.caption.copyWith(color: color),
      ),
    );
    final List<Widget> parts;
    switch (help.help) {
      case null:
        parts = const [];
      case ls.LspHelp_Nothing(:final reason):
        parts = [if (reason.isNotEmpty) words(reason)];
      case ls.LspHelp_Untrusted() && final found:
        parts = [_StatusButton(label: 'Turn on code help', onTap: () => _trust(context, found))];
      case ls.LspHelp_Server(:final server):
        parts = [
          switch (help.status) {
            ls.LspStatus_Stopped(:final reason) => words('$server stopped: $reason', color: t.warn),
            ls.LspStatus_Ready() => words(server),
            _ => words('$server starting…'),
          },
        ];
      case ls.LspHelp_Installable(:final label, :final reason, :final download):
        parts = switch (help.install) {
          ls.LspInstall_Idle() => [
            words(reason),
            const SizedBox(width: 8),
            _StatusButton(
              label: 'Install it for me',
              tip: download == null
                  ? "Gets the $label servers from npm, into Somme's own folder."
                  : "Gets Node.js (${_megabytes(download)}) and the $label servers, into Somme's own folder. Nothing else on this computer changes.",
              onTap: help.startInstall,
            ),
          ],
          ls.LspInstall_Node(:final done, :final total) => [
            words(done >= total && total > 0 ? 'Unpacking Node.js…' : 'Getting Node.js… ${_megabytes(done)} of ${_megabytes(total)}'),
            const SizedBox(width: 8),
            _StatusButton(label: 'Stop', onTap: help.stopInstall),
          ],
          ls.LspInstall_Npm() => [words('Installing the $label servers…')],
          ls.LspInstall_Failed(:final reason) => [
            words(reason, color: t.warn),
            const SizedBox(width: 8),
            _StatusButton(label: 'Try again', onTap: help.startInstall),
          ],
        };
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 14),
      child: Row(mainAxisSize: MainAxisSize.min, children: parts),
    );
  }
}

/// A small button in a status line.
class _StatusButton extends StatelessWidget {
  const _StatusButton({required this.label, required this.onTap, this.tip});
  final String label;
  final VoidCallback onTap;
  final String? tip;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final button = Pressable(
      radius: 5,
      label: label,
      onTap: onTap,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        height: 18,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(color: s.pressed ? t.f4 : (s.hovered ? t.f3 : t.f2), borderRadius: BorderRadius.circular(5)),
        child: Text(label, maxLines: 1, style: t.caption.copyWith(color: t.tx)),
      ),
    );
    return tip == null ? button : Tooltip(message: tip!, waitDuration: const Duration(milliseconds: 500), child: button);
  }
}
