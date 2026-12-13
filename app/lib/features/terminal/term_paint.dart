import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../platform/platform_info.dart' show symbolFontFallback;
import '../../src/rust/api/terminal.dart' as rs;
import 'box_drawing.dart';
import 'term_controller.dart';

/// A run with this background has none of its own.
const noColor = 0xFFFFFFFF;
const runBold = 1, runItalic = 2, runUnderline = 4, runStrike = 8, runSimple = 16;

const _monoFallback = [
  'JetBrains Mono',
  'Menlo',
  'SF Mono',
  'Cascadia Mono',
  'Consolas',
  'DejaVu Sans Mono',
  'Noto Sans Mono',
  'monospace',
  ...symbolFontFallback,
];
const _noLigatures = [ui.FontFeature.disable('liga'), ui.FontFeature.disable('calt')];

Color rgb(int value) => Color(0xFF000000 | value);

/// The size of one cell, for a font at a size on a screen.
@immutable
class TermMetrics {
  const TermMetrics._(this.family, this.fontSize, this.lineHeight, this.dpr, this.cellW, this.cellH);

  factory TermMetrics.measure({required String family, required double fontSize, required double lineHeight, required double dpr}) {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: family, fontSize: fontSize, maxLines: 1))
      ..pushStyle(ui.TextStyle(fontFamily: family, fontFamilyFallback: _monoFallback, fontSize: fontSize, fontFeatures: _noLigatures))
      ..addText('M' * 32);
    final p = builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
    final width = p.maxIntrinsicWidth / 32;
    p.dispose();
    // Whole screen pixels high, so rows never blur or leave thin gaps.
    final height = (fontSize * lineHeight * dpr).roundToDouble() / dpr;
    return TermMetrics._(family, fontSize, lineHeight, dpr, width, height);
  }

  final String family;
  final double fontSize, lineHeight, dpr, cellW, cellH;

  /// To the nearest screen pixel.
  double snap(double v) => (v * dpr).roundToDouble() / dpr;

  @override
  bool operator ==(Object other) =>
      other is TermMetrics && other.family == family && other.fontSize == fontSize && other.lineHeight == lineHeight && other.dpr == dpr;

  @override
  int get hashCode => Object.hash(family, fontSize, lineHeight, dpr);
}

class _RunPaint {
  _RunPaint(this.col, this.cells, this.bg, this.text, this.box, this.fg, this.bold);
  final int col, cells, bg, fg;
  final ui.Paragraph? text;

  /// A line-drawing letter, drawn as shapes so lines meet from cell to cell.
  final int? box;
  final bool bold;
}

class _RowPaint {
  _RowPaint(this.runs);
  final List<_RunPaint> runs;

  void dispose() {
    for (final r in runs) {
      r.text?.dispose();
    }
  }
}

/// Rows laid out and ready to draw, kept by what they look like. The same
/// row drawn again (while scrolling, or a blank line) costs nothing.
class TermPaintCache {
  TermPaintCache(this.metrics);

  final TermMetrics metrics;
  // A map literal keeps the order rows came in, so the oldest go first.
  final _rows = <int, _RowPaint>{};
  static const _most = 4000;

  ui.Paragraph paragraph(String text, int fg, int flags) {
    final m = metrics;
    final height = m.cellH / m.fontSize;
    final weight = flags & runBold != 0 ? FontWeight.w700 : FontWeight.w400;
    final style = flags & runItalic != 0 ? FontStyle.italic : FontStyle.normal;
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(
              fontFamily: m.family,
              fontSize: m.fontSize,
              height: height,
              maxLines: 1,
              // Every row is the same height, whatever letters are in it.
              strutStyle: ui.StrutStyle(
                fontFamily: m.family,
                fontFamilyFallback: _monoFallback,
                fontSize: m.fontSize,
                height: height,
                forceStrutHeight: true,
                leadingDistribution: ui.TextLeadingDistribution.even,
              ),
            ),
          )
          ..pushStyle(
            ui.TextStyle(
              color: rgb(fg),
              fontFamily: m.family,
              fontFamilyFallback: _monoFallback,
              fontSize: m.fontSize,
              height: height,
              fontWeight: weight,
              fontStyle: style,
              leadingDistribution: ui.TextLeadingDistribution.even,
              fontFeatures: _noLigatures,
              decoration: TextDecoration.combine([
                if (flags & runUnderline != 0) TextDecoration.underline,
                if (flags & runStrike != 0) TextDecoration.lineThrough,
              ]),
              decorationColor: rgb(fg),
            ),
          )
          ..addText(text);
    return builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  _RowPaint _row(rs.RowData row) {
    final kept = _rows.remove(row.hash);
    if (kept != null) {
      _rows[row.hash] = kept;
      return kept;
    }
    final runs = <_RunPaint>[];
    for (final run in row.runs) {
      final blank = run.text.trim().isEmpty && run.flags & (runUnderline | runStrike) == 0;
      final box = !blank && run.flags & runSimple == 0 ? boxDrawingCode(run.text) : null;
      runs.add(
        _RunPaint(run.col, run.cells, run.bg, blank || box != null ? null : paragraph(run.text, run.fg, run.flags), box, run.fg, run.flags & runBold != 0),
      );
    }
    final made = _RowPaint(runs);
    _rows[row.hash] = made;
    if (_rows.length > _most) {
      final oldest = _rows.keys.first;
      _rows.remove(oldest)?.dispose();
    }
    return made;
  }

  void dispose() {
    for (final row in _rows.values) {
      row.dispose();
    }
    _rows.clear();
  }
}

/// The rows of one screen: a command block's output, or the main screen.
/// It draws only the rows in view, so a history of any length scrolls the
/// same as a short one.
class TermScreen extends LeafRenderObjectWidget {
  const TermScreen({
    super.key,
    required this.term,
    required this.block,
    required this.rows,
    required this.columns,
    required this.cache,
    required this.scroll,
    required this.generation,
    required this.cursor,
    required this.selection,
    required this.selectionColor,
    required this.cursorColor,
    required this.background,
    required this.focused,
    required this.blink,
    required this.screens,
    this.composing = '',
    this.hits = const [],
    this.hit,
    this.hitColor = const Color(0x00000000),
    this.hitNowColor = const Color(0x00000000),
    this.link,
    this.linkColor = const Color(0x00000000),
  });

  final TermController term;

  /// The block's id, or null for the main screen.
  final int? block;
  final int rows, columns;
  final TermPaintCache cache;
  final ScrollController scroll;
  final int generation;
  final rs.CursorView? cursor;
  final rs.SelectionView? selection;
  final Color selectionColor, cursorColor, background;
  final bool focused;

  /// True while a blinking cursor is in its "on" half.
  final ValueListenable<bool> blink;

  /// Text an input method is still putting together, shown at the cursor.
  final String composing;

  /// Where each screen is drawn, by block, so the view can scroll to a row.
  final Map<int?, RenderTermScreen> screens;

  /// Places where searched text shows on this screen, oldest first.
  final List<rs.FindHit> hits;

  /// The one the search is on now.
  final rs.FindHit? hit;
  final Color hitColor, hitNowColor;

  /// The file or folder name under the mouse on this screen. It is underlined.
  final rs.LinkDto? link;
  final Color linkColor;

  @override
  RenderTermScreen createRenderObject(BuildContext context) => RenderTermScreen(this);

  @override
  void updateRenderObject(BuildContext context, RenderTermScreen renderObject) => renderObject.widget = this;
}

class RenderTermScreen extends RenderBox {
  RenderTermScreen(this._w);

  TermScreen _w;
  set widget(TermScreen next) {
    final old = _w;
    _w = next;
    if (attached) {
      if (old.scroll != next.scroll) {
        old.scroll.removeListener(markNeedsPaint);
        next.scroll.addListener(markNeedsPaint);
      }
      if (old.blink != next.blink) {
        old.blink.removeListener(_blinked);
        next.blink.addListener(_blinked);
      }
      if (old.block != next.block || !identical(old.screens, next.screens)) {
        if (identical(old.screens[old.block], this)) old.screens.remove(old.block);
        next.screens[next.block] = this;
      }
    }
    if (old.rows != next.rows || old.cache.metrics != next.cache.metrics) markNeedsLayout();
    markNeedsPaint();
  }

  void _blinked() {
    if (_w.cursor != null) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _w.scroll.addListener(markNeedsPaint);
    _w.blink.addListener(_blinked);
    _w.screens[_w.block] = this;
  }

  @override
  void detach() {
    _w.scroll.removeListener(markNeedsPaint);
    _w.blink.removeListener(_blinked);
    if (identical(_w.screens[_w.block], this)) _w.screens.remove(_w.block);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get sizedByParent => false;

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(Size(constraints.maxWidth, _w.rows * _w.cache.metrics.cellH));

  @override
  void performLayout() {
    size = constraints.constrain(Size(constraints.maxWidth, _w.rows * _w.cache.metrics.cellH));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final w = _w;
    final m = w.cache.metrics;
    if (w.rows == 0 || size.isEmpty) return;

    // Which rows are in view.
    var top = 0.0, bottom = size.height;
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport is RenderBox) {
      final y = localToGlobal(Offset.zero, ancestor: viewport).dy;
      top = -y;
      bottom = viewport.size.height - y;
    }
    final first = ((top / m.cellH).floor() - 1).clamp(0, w.rows);
    final last = ((bottom / m.cellH).ceil() + 1).clamp(0, w.rows);
    if (last <= first) return;

    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.clipRect(Offset.zero & size);

    final data = w.term.rows(w.block, first, last - first);
    final fill = Paint()..isAntiAlias = false;
    final sel = w.selection;
    final hasSel = sel != null && sel.block == w.block;
    // The first found place that reaches into the rows in view.
    final hits = w.hits;
    var hitFrom = 0;
    if (hits.isNotEmpty) {
      var low = 0, high = hits.length;
      while (low < high) {
        final mid = (low + high) >> 1;
        if (hits[mid].endRow < first) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      hitFrom = low;
    }

    for (var i = 0; i < data.length; i++) {
      final row = data[i];
      if (row == null) continue;
      final index = first + i;
      final y = index * m.cellH;
      final laid = w.cache._row(row);
      for (final run in laid.runs) {
        if (run.bg == noColor) continue;
        fill.color = rgb(run.bg);
        canvas.drawRect(Rect.fromLTRB(m.snap(run.col * m.cellW), y, m.snap((run.col + run.cells) * m.cellW), y + m.cellH), fill);
      }
      for (var h = hitFrom; h < hits.length && hits[h].startRow <= index; h++) {
        final hit = hits[h];
        if (hit.endRow < index) continue;
        final from = index == hit.startRow ? hit.startCol : 0;
        final to = index == hit.endRow ? hit.endCol + 1 : w.columns;
        final now = identical(hit, w.hit);
        fill.color = now ? w.hitNowColor : w.hitColor;
        final rect = Rect.fromLTRB(m.snap(from * m.cellW), y, m.snap(to * m.cellW), y + m.cellH);
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), fill);
      }
      if (hasSel && index >= sel.startRow && index <= sel.endRow) {
        final from = sel.isBlock || index == sel.startRow ? sel.startCol : 0;
        final to = sel.isBlock || index == sel.endRow ? sel.endCol + 1 : w.columns;
        if (to > from) {
          fill.color = w.selectionColor;
          canvas.drawRect(Rect.fromLTRB(m.snap(from * m.cellW), y, m.snap(to * m.cellW), y + m.cellH), fill);
        }
      }
      for (final run in laid.runs) {
        final x = run.col * m.cellW;
        if (run.box != null) {
          paintBoxDrawing(canvas, run.box!, Rect.fromLTWH(m.snap(x), y, m.snap(x + m.cellW) - m.snap(x), m.cellH), rgb(run.fg), m.dpr, bold: run.bold);
        } else if (run.text != null) {
          canvas.drawParagraph(run.text!, Offset(x, y));
        }
      }
    }

    final link = w.link;
    if (link != null && link.row >= first && link.row < last) {
      final y = m.snap((link.row + 1) * m.cellH - 2);
      fill.color = w.linkColor;
      canvas.drawRect(Rect.fromLTRB(m.snap(link.startCol * m.cellW), y, m.snap(link.endCol * m.cellW), y + 1), fill);
    }

    final cursor = w.cursor;
    if (cursor != null && cursor.block == w.block && cursor.row >= first && cursor.row < last) {
      _paintCursor(canvas, cursor, m);
    }
    canvas.restore();
  }

  void _paintCursor(Canvas canvas, rs.CursorView cursor, TermMetrics m) {
    final w = _w;
    final x = m.snap(cursor.col * m.cellW);
    final y = cursor.row * m.cellH;
    final width = m.snap((cursor.col + (cursor.wide ? 2 : 1)) * m.cellW) - x;
    final cell = Rect.fromLTWH(x, y, width, m.cellH);

    if (w.composing.isNotEmpty) {
      // Text still being put together sits at the cursor, underlined.
      final p = w.cache.paragraph(w.composing, w.cursorColor.toARGB32() & 0xFFFFFF, runUnderline);
      canvas.drawRect(Rect.fromLTWH(x, y, p.maxIntrinsicWidth, m.cellH), Paint()..color = w.background);
      canvas.drawParagraph(p, Offset(x, y));
      p.dispose();
      return;
    }
    if (!w.focused) {
      canvas.drawRect(
        cell.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = w.cursorColor.withValues(alpha: .7),
      );
      return;
    }
    if (cursor.blinks && !w.blink.value) return;
    final paint = Paint()..color = w.cursorColor;
    switch (cursor.kind) {
      case rs.CursorKind.block:
        canvas.drawRRect(RRect.fromRectAndRadius(cell, const Radius.circular(1.5)), paint);
        if (cursor.text.isNotEmpty) {
          final p = w.cache.paragraph(cursor.text, w.background.toARGB32() & 0xFFFFFF, 0);
          canvas.drawParagraph(p, Offset(cursor.col * m.cellW, y));
          p.dispose();
        }
      case rs.CursorKind.bar:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 2, m.cellH), const Radius.circular(1)), paint);
      case rs.CursorKind.underline:
        canvas.drawRect(Rect.fromLTWH(x, y + m.cellH - 2, width, 2), paint);
    }
  }
}
