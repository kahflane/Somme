import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../widgets/canvas_camera.dart';

import 'board_formula.dart';
import 'board_model.dart';

// ------------------------------------------------------------------ text

/// Text on a board, with the Markdown people type in notes: # headings,
/// - lists, - [ ] checks, > quotes, **bold**, *italic*, `code`, ~~struck~~
/// and [links](…). Drawn at the board's own sizes, in the thing's own ink.
class BoardText extends StatelessWidget {
  const BoardText(this.text, {super.key, required this.size, required this.color, this.align = TextAlign.center, this.bold = false, this.maxLines});
  final String text;
  final double size;
  final Color color;
  final TextAlign align;
  final bool bold;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      span(text, size: size, color: color, bold: bold),
      textAlign: align,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }

  static TextSpan span(String text, {required double size, required Color color, bool bold = false}) {
    final base = TextStyle(fontSize: size, color: color, height: 1.32, fontWeight: bold ? FontWeight.w600 : FontWeight.w400);
    final lines = text.split('\n');
    final spans = <InlineSpan>[];
    for (final (i, raw) in lines.indexed) {
      if (i > 0) spans.add(const TextSpan(text: '\n'));
      var line = raw;
      var style = base;
      String? lead;
      final heading = RegExp(r'^(#{1,3})\s+').firstMatch(line);
      if (heading != null) {
        final level = heading.group(1)!.length;
        style = base.copyWith(fontSize: size * (level == 1 ? 1.45 : (level == 2 ? 1.25 : 1.1)), fontWeight: FontWeight.w700, height: 1.25);
        line = line.substring(heading.end);
      } else if (RegExp(r'^\s*[-*•]\s+\[( |x|X)\]\s+').firstMatch(line) case final m?) {
        final done = m.group(1)!.toLowerCase() == 'x';
        lead = done ? '☑︎ ' : '☐ ';
        line = line.substring(m.end);
        if (done) style = base.copyWith(decoration: TextDecoration.lineThrough, color: color.withValues(alpha: .6));
      } else if (RegExp(r'^\s*[-*•]\s+').firstMatch(line) case final m?) {
        final depth = (m.group(0)!.length - m.group(0)!.trimLeft().length) ~/ 2;
        lead = '${'   ' * depth}•  ';
        line = line.substring(m.end);
      } else if (RegExp(r'^\s*(\d+)[.)]\s+').firstMatch(line) case final m?) {
        lead = '${m.group(1)}.  ';
        line = line.substring(m.end);
      } else if (RegExp(r'^>\s?').firstMatch(line) case final m?) {
        style = base.copyWith(fontStyle: FontStyle.italic, color: color.withValues(alpha: .75));
        lead = '▎ ';
        line = line.substring(m.end);
      }
      if (lead != null) {
        spans.add(
          TextSpan(
            text: lead,
            style: style.copyWith(color: color.withValues(alpha: .7), decoration: TextDecoration.none),
          ),
        );
      }
      spans.addAll(_inline(line, style));
    }
    return TextSpan(style: base, children: spans);
  }

  static final _marks = RegExp(r'(\*\*(.+?)\*\*)|(__(.+?)__)|(~~(.+?)~~)|(`([^`]+)`)|(\*([^*\s][^*]*?)\*)|(_([^_\s][^_]*?)_)|(\[([^\]]+)\]\(([^)]+)\))');

  static List<InlineSpan> _inline(String text, TextStyle style) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _marks.allMatches(text)) {
      if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start), style: style));
      if (m.group(2) ?? m.group(4) case final strong?) {
        out.addAll(_inline(strong, style.copyWith(fontWeight: FontWeight.w700)));
      } else if (m.group(6) case final struck?) {
        out.add(
          TextSpan(
            text: struck,
            style: style.copyWith(decoration: TextDecoration.lineThrough),
          ),
        );
      } else if (m.group(8) case final code?) {
        out.add(
          TextSpan(
            text: code,
            style: style.copyWith(fontFamily: 'JetBrains Mono', fontSize: (style.fontSize ?? 14) * .9, backgroundColor: style.color!.withValues(alpha: .1)),
          ),
        );
      } else if (m.group(10) ?? m.group(12) case final em?) {
        out.addAll(_inline(em, style.copyWith(fontStyle: FontStyle.italic)));
      } else if (m.group(14) case final label?) {
        out.add(
          TextSpan(
            text: label,
            style: style.copyWith(decoration: TextDecoration.underline, color: const Color(0xFF2F7CF6)),
          ),
        );
      }
      at = m.end;
    }
    if (at < text.length) out.add(TextSpan(text: text.substring(at), style: style));
    return out;
  }
}

// ------------------------------------------------------------------ colours

/// The colours a board offers first: a neutral row, then twelve hues.
abstract final class BoardColors {
  static const neutrals = [0xFF1C1C1E, 0xFF48484A, 0xFF8E8E93, 0xFFD1D1D6, 0xFFF2F2F7, 0xFFFFFFFF];
  static const hues = [
    0xFFFF3B30, // red
    0xFFFF6B3D, // orange red
    0xFFFF9F0A, // orange
    0xFFFFCC00, // yellow
    0xFF9BD447, // lime
    0xFF34C759, // green
    0xFF30C7B5, // teal
    0xFF32ADE6, // cyan
    0xFF0A6CF0, // blue
    0xFF5E5CE6, // indigo
    0xFFAF52DE, // purple
    0xFFFF2D55, // pink
  ];

  /// Sticky notes come in soft paper colours.
  static const paper = [0xFFFFE680, 0xFFFFC48A, 0xFFFFA8A8, 0xFFF5B3E6, 0xFFD2B8FF, 0xFFA8D1FF, 0xFFA6E8D8, 0xFFC4ECA0, 0xFFE5E5EA];

  /// A lighter and a darker step of a colour, for the picker's shades.
  static int shade(int argb, double by) {
    final c = HSLColor.fromColor(Color(argb));
    final l = (c.lightness + by).clamp(0.05, 0.97);
    return c.withLightness(l).toColor().toARGB32();
  }

  /// Dark or light text, whichever reads on this fill.
  static Color inkOn(Color fill) => fill.computeLuminance() > .45 || fill.a < .35 ? const Color(0xFF1C1C1E) : Colors.white;
}

// ------------------------------------------------------------------ shapes

/// The outline of a shape in a box.
Path shapePath(String shape, Rect r) {
  final p = Path();
  switch (shape) {
    case 'rect':
      p.addRect(r);
    case 'ellipse':
      p.addOval(r);
    case 'diamond':
      p
        ..moveTo(r.center.dx, r.top)
        ..lineTo(r.right, r.center.dy)
        ..lineTo(r.center.dx, r.bottom)
        ..lineTo(r.left, r.center.dy)
        ..close();
    case 'triangle':
      p
        ..moveTo(r.center.dx, r.top)
        ..lineTo(r.right, r.bottom)
        ..lineTo(r.left, r.bottom)
        ..close();
    case 'hexagon':
      final d = math.min(r.width * .22, r.height * .5);
      p
        ..moveTo(r.left + d, r.top)
        ..lineTo(r.right - d, r.top)
        ..lineTo(r.right, r.center.dy)
        ..lineTo(r.right - d, r.bottom)
        ..lineTo(r.left + d, r.bottom)
        ..lineTo(r.left, r.center.dy)
        ..close();
    case 'parallelogram':
      final d = math.min(r.width * .2, r.height * .6);
      p
        ..moveTo(r.left + d, r.top)
        ..lineTo(r.right, r.top)
        ..lineTo(r.right - d, r.bottom)
        ..lineTo(r.left, r.bottom)
        ..close();
    case 'cylinder':
      final e = math.min(r.height * .18, 22.0);
      p
        ..moveTo(r.left, r.top + e / 2)
        ..arcTo(Rect.fromLTWH(r.left, r.top, r.width, e), math.pi, math.pi, false)
        ..lineTo(r.right, r.bottom - e / 2)
        ..arcTo(Rect.fromLTWH(r.left, r.bottom - e, r.width, e), 0, math.pi, false)
        ..close()
        ..addArc(Rect.fromLTWH(r.left, r.top, r.width, e), 0, math.pi);
    case 'star':
      final c = r.center;
      for (var i = 0; i < 10; i++) {
        final a = -math.pi / 2 + i * math.pi / 5;
        final rad = i.isEven ? 1.0 : .45;
        final pt = Offset(c.dx + math.cos(a) * r.width / 2 * rad, c.dy + math.sin(a) * r.height / 2 * rad);
        i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
      }
      p.close();
    default:
      p.addRRect(RRect.fromRectAndRadius(r, Radius.circular(math.min(14, math.min(r.width, r.height) / 4))));
  }
  return p;
}

class ShapePainter extends CustomPainter {
  ShapePainter({required this.shape, required this.fill, required this.stroke, this.width = 2});
  final String shape;
  final Color fill, stroke;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(width / 2);
    final path = shapePath(shape, r);
    canvas.drawPath(path, Paint()..color = fill);
    if (stroke.a > 0 && width > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(ShapePainter old) => old.shape != shape || old.fill != fill || old.stroke != stroke || old.width != width;
}

// ------------------------------------------------------------------ lines

/// Every arrow and mind map branch on the board, in board points.
class LinesPainter extends CustomPainter {
  LinesPainter({required this.board, required this.ink, required this.accent, required this.revision, this.preview});
  final Board board;
  final Color ink, accent;
  final int revision;

  /// An arrow being drawn, from and to.
  final (Offset, Offset)? preview;

  @override
  void paint(Canvas canvas, Size size) {
    // Mind map branches: soft curves from a node's right side to its child.
    for (final node in board.items) {
      if (node.kind != ItemKind.mind || node.parent == null) continue;
      final parent = board.item(node.parent);
      if (parent == null || parent.collapsed || board.hiddenInMind(node)) continue;
      final a = Offset(parent.x + parent.w, parent.y + parent.h / 2);
      final b = Offset(node.x, node.y + node.h / 2);
      final mid = (a.dx + b.dx) / 2;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..cubicTo(mid, a.dy, mid, b.dy, b.dx, b.dy);
      final depth = board.depthOf(node);
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(board.branchColor(node)).withValues(alpha: .85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = depth <= 1 ? 3 : 2
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final arrow in board.items) {
      if (arrow.kind != ItemKind.arrow) continue;
      final ends = board.arrowEnds(arrow);
      if (ends == null) continue;
      final picked = board.picked.contains(arrow.id);
      _arrow(canvas, arrow, ends.$1, ends.$2, picked ? accent : (arrow.stroke != null ? Color(arrow.stroke!) : ink), picked);
    }
    if (preview case (final a, final b)) {
      _arrow(canvas, BoardItem(id: '', kind: ItemKind.arrow, line: 'straight'), a, b, accent, false);
    }
  }

  void _arrow(Canvas canvas, BoardItem arrow, Offset a, Offset b, Color color, bool picked) {
    final points = Board.arrowPoints(arrow, a, b);
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    if (arrow.line == 'curve' && points.length > 2) {
      final horizontal = (b.dx - a.dx).abs() >= (b.dy - a.dy).abs();
      final p1 = horizontal ? Offset(a.dx + (b.dx - a.dx) * .5, a.dy) : Offset(a.dx, a.dy + (b.dy - a.dy) * .5);
      final p2 = horizontal ? Offset(a.dx + (b.dx - a.dx) * .5, b.dy) : Offset(b.dx, a.dy + (b.dy - a.dy) * .5);
      path.cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, b.dx, b.dy);
    } else {
      for (final p in points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = picked ? 2.6 : 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (arrow.dashed) {
      for (final metric in path.computeMetrics()) {
        var d = 0.0;
        while (d < metric.length) {
          canvas.drawPath(metric.extractPath(d, math.min(d + 8, metric.length)), paint);
          d += 14;
        }
      }
    } else {
      canvas.drawPath(path, paint);
    }
    // The tip points the way the line arrives.
    final tail = points.length > 1 ? points[points.length - 2] : a;
    final dir = (b - tail).distance == 0 ? const Offset(1, 0) : (b - tail) / (b - tail).distance;
    if (arrow.head == 'arrow') {
      final side = Offset(-dir.dy, dir.dx);
      final tip = Path()
        ..moveTo(b.dx, b.dy)
        ..lineTo(b.dx - dir.dx * 12 + side.dx * 6, b.dy - dir.dy * 12 + side.dy * 6)
        ..lineTo(b.dx - dir.dx * 12 - side.dx * 6, b.dy - dir.dy * 12 - side.dy * 6)
        ..close();
      canvas.drawPath(tip, Paint()..color = color);
    } else if (arrow.head == 'dot') {
      canvas.drawCircle(b, 4.5, Paint()..color = color);
    }
    if (arrow.text.isNotEmpty) {
      final mid = points[points.length ~/ 2];
      final tp = TextPainter(
        text: TextSpan(
          text: arrow.text,
          style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w500),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 220);
      final box = Rect.fromCenter(center: mid, width: tp.width + 12, height: tp.height + 6);
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(6)),
        Paint()..color = const Color(0xF0FFFFFF).withValues(alpha: ink.computeLuminance() > .5 ? .0 : .92),
      );
      tp.paint(canvas, box.topLeft + const Offset(6, 3));
    }
  }

  @override
  bool shouldRepaint(LinesPainter old) => true;
}

// ------------------------------------------------------------------ pen

/// A drawn line: soft curves through its points, round at the ends. A
/// marker is wide and see-through, for marking things up.
class PenPainter extends CustomPainter {
  PenPainter({required this.points, required this.color, required this.width, this.marker = false, this.onBoard = false});

  /// x and y in turn: from 0 to 1 across the box, or board points when
  /// [onBoard].
  final List<double> points;
  final Color color;
  final double width;
  final bool marker;
  final bool onBoard;

  static Path path(List<Offset> pts) {
    final path = Path();
    if (pts.isEmpty) return path;
    path.moveTo(pts.first.dx, pts.first.dy);
    if (pts.length < 3) {
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      return path;
    }
    // Through the middle of each step, curving at the points.
    for (var i = 1; i < pts.length - 1; i++) {
      final mid = (pts[i] + pts[i + 1]) / 2;
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  static Paint paintFor(Color color, double width, bool marker) => Paint()
    ..color = marker ? color.withValues(alpha: .38) : color
    ..style = PaintingStyle.stroke
    ..strokeWidth = marker ? width * 3.2 : width
    ..strokeCap = marker ? StrokeCap.square : StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = [
      for (var i = 0; i + 1 < points.length; i += 2) onBoard ? Offset(points[i], points[i + 1]) : Offset(points[i] * size.width, points[i + 1] * size.height),
    ];
    if (pts.isEmpty) return;
    final paint = paintFor(color, width, marker);
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, paint.strokeWidth / 2, Paint()..color = paint.color);
      return;
    }
    canvas.drawPath(path(pts), paint);
  }

  @override
  bool shouldRepaint(PenPainter old) => old.points != points || old.color != color || old.width != width || old.marker != marker;
}

// ------------------------------------------------------------------ grid

/// Soft dots that move and scale with the board, so panning shows. They
/// follow the camera on their own, drawn in one go.
class GridPainter extends CustomPainter {
  GridPainter({required this.camera, required this.color}) : super(repaint: camera);
  final CanvasCamera camera;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = camera.zoom, pan = camera.pan;
    var step = 24.0;
    while (step * zoom < 14) {
      step *= 2;
    }
    final gap = step * zoom;
    final start = Offset(pan.dx % gap, pan.dy % gap);
    final cols = ((size.width - start.dx) / gap).ceil().clamp(0, 4000), rows = ((size.height - start.dy) / gap).ceil().clamp(0, 4000);
    final points = Float32List(cols * rows * 2);
    var i = 0;
    for (var c = 0; c < cols; c++) {
      for (var r = 0; r < rows; r++) {
        points[i++] = start.dx + c * gap;
        points[i++] = start.dy + r * gap;
      }
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = color
        ..strokeWidth = zoom < .5 ? 1.8 : 2.2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(GridPainter old) => old.camera != camera || old.color != color;
}

// ------------------------------------------------------------------ charts

/// A chart's numbers: the labels down the first column, one series for each
/// other column, named by the header row.
class ChartData {
  ChartData(this.labels, this.series);
  final List<String> labels;
  final List<(String, List<double>)> series;

  static ChartData from(List<List<String>> cells) {
    if (cells.isEmpty) return ChartData([], []);
    final math = TableMath(cells);
    final cols = cells.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    // A last row that sums the others up is not a point of its own.
    final total = RegExp(r'^(total|sum|grand total|average|avg|mean)$', caseSensitive: false);
    final rows = [
      for (var r = 1; r < cells.length; r++)
        if (!(r == cells.length - 1 && cells.length > 2 && total.hasMatch(math.shown(r, 0).trim()))) r,
    ];
    final labels = [for (final r in rows) math.shown(r, 0)];
    final series = <(String, List<double>)>[];
    for (var c = 1; c < cols; c++) {
      final values = [for (final r in rows) math.number(r, c) ?? 0];
      final name = math.shown(0, c);
      if (values.any((v) => v != 0) || name.isNotEmpty) series.add((name, values));
    }
    return ChartData(labels, series);
  }

  bool get empty => labels.isEmpty || series.isEmpty;
}

class ChartPainter extends CustomPainter {
  ChartPainter({required this.kind, required this.data, required this.ink, required this.grid, required this.revision});
  final String kind;
  final ChartData data;
  final Color ink, grid;
  final int revision;

  static const colors = [0xFF0A6CF0, 0xFFFF9F0A, 0xFF34C759, 0xFFAF52DE, 0xFFFF3B30, 0xFF30C7B5, 0xFFFFCC00];

  @override
  void paint(Canvas canvas, Size size) {
    if (data.empty) return;
    if (kind == 'pie') return _pie(canvas, size);
    final all = [for (final s in data.series) ...s.$2];
    final top = all.fold<double>(0, math.max);
    final bottom = all.fold<double>(0, math.min);
    final span = (top - bottom) == 0 ? 1.0 : top - bottom;
    final nice = _niceStep(span / 4);
    final hi = (top / nice).ceil() * nice, lo = (bottom / nice).floor() * nice;
    const left = 42.0, bottomPad = 26.0, topPad = 10.0;
    final legend = data.series.length > 1 ? 20.0 : 0.0;
    final plot = Rect.fromLTRB(left, topPad + legend, size.width - 8, size.height - bottomPad);
    double yOf(double v) => plot.bottom - (v - lo) / (hi - lo == 0 ? 1 : hi - lo) * plot.height;
    final text = TextStyle(fontSize: 11, color: ink.withValues(alpha: .65));
    // Lines across, with their numbers.
    for (var v = lo; v <= hi + nice / 2; v += nice) {
      final y = yOf(v);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), Paint()..color = grid);
      _label(canvas, TableMath.format(v), Offset(plot.left - 6, y), text, alignRight: true);
    }
    final n = data.labels.length;
    final slot = plot.width / n;
    for (var i = 0; i < n; i++) {
      _label(canvas, data.labels[i], Offset(plot.left + slot * (i + .5), plot.bottom + 13), text, center: true, maxWidth: slot);
    }
    for (final (si, s) in data.series.indexed) {
      final color = Color(colors[si % colors.length]);
      if (kind == 'bar') {
        final w = slot * .7 / data.series.length;
        for (var i = 0; i < n && i < s.$2.length; i++) {
          final x = plot.left + slot * i + slot * .15 + w * si;
          final y0 = yOf(0.0.clamp(lo, hi)), y1 = yOf(s.$2[i]);
          final r = Rect.fromLTRB(x, math.min(y0, y1), x + w - 2, math.max(y0, y1));
          canvas.drawRRect(RRect.fromRectAndCorners(r, topLeft: const Radius.circular(4), topRight: const Radius.circular(4)), Paint()..color = color);
        }
      } else {
        final pts = [for (var i = 0; i < n && i < s.$2.length; i++) Offset(plot.left + slot * (i + .5), yOf(s.$2[i]))];
        if (pts.isEmpty) continue;
        final line = Path()..moveTo(pts.first.dx, pts.first.dy);
        for (final p in pts.skip(1)) {
          line.lineTo(p.dx, p.dy);
        }
        if (kind == 'area') {
          final fill = Path.from(line)
            ..lineTo(pts.last.dx, plot.bottom)
            ..lineTo(pts.first.dx, plot.bottom)
            ..close();
          canvas.drawPath(fill, Paint()..color = color.withValues(alpha: .22));
        }
        canvas.drawPath(
          line,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeJoin = StrokeJoin.round,
        );
        for (final p in pts) {
          canvas.drawCircle(p, 3.2, Paint()..color = color);
        }
      }
    }
    if (legend > 0) _legend(canvas, size, text);
  }

  void _pie(Canvas canvas, Size size) {
    final values = data.series.first.$2;
    final total = values.fold<double>(0, (s, v) => s + v.abs());
    if (total == 0) return;
    final r = math.min(size.width * .55, size.height) / 2 - 8;
    final c = Offset(r + 10, size.height / 2);
    var a = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i].abs() / total * math.pi * 2;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), a, sweep, true, Paint()..color = Color(colors[i % colors.length]));
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        a,
        sweep,
        true,
        Paint()
          ..color = const Color(0x55FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      a += sweep;
    }
    final text = TextStyle(fontSize: 12, color: ink.withValues(alpha: .8));
    var y = c.dy - values.length * 10;
    for (var i = 0; i < values.length && i < data.labels.length; i++) {
      final x = c.dx + r + 18;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y + 3, 10, 10), const Radius.circular(3)), Paint()..color = Color(colors[i % colors.length]));
      final pct = (values[i].abs() / total * 100).round();
      _label(canvas, '${data.labels[i]}  $pct%', Offset(x + 16, y + 8), text, maxWidth: size.width - x - 20);
      y += 20;
    }
  }

  void _legend(Canvas canvas, Size size, TextStyle text) {
    var x = 42.0;
    for (final (i, s) in data.series.indexed) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 4, 10, 10), const Radius.circular(3)), Paint()..color = Color(colors[i % colors.length]));
      final tp = TextPainter(
        text: TextSpan(text: s.$1, style: text),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 140);
      tp.paint(canvas, Offset(x + 14, 9 - tp.height / 2));
      x += 14 + tp.width + 14;
    }
  }

  void _label(Canvas canvas, String s, Offset at, TextStyle style, {bool alignRight = false, bool center = false, double maxWidth = 120}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: math.max(10, maxWidth));
    final dx = alignRight ? at.dx - tp.width : (center ? at.dx - tp.width / 2 : at.dx);
    tp.paint(canvas, Offset(dx, at.dy - tp.height / 2));
  }

  static double _niceStep(double raw) {
    if (raw <= 0) return 1;
    final p = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final f = raw / p;
    return (f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 5 ? 5 : 10))) * p;
  }

  @override
  bool shouldRepaint(ChartPainter old) => old.revision != revision || old.kind != kind || old.ink != ink;
}
