import 'dart:math' as math;
import 'dart:ui';

// Line and block letters (U+2500 to U+259F) are drawn as shapes, not from
// the font, so the lines of a table or a frame meet exactly from cell to
// cell at any font size and line height.

// Each line letter is four arms: up, right, down, left. An arm is 0 (none),
// 1 (light) or 2 (heavy). Packed as up | right << 2 | down << 4 | left << 6.
// -1 leaves the letter to the font (dashed and double lines).
int _arms(int u, int r, int d, int l) => u | r << 2 | d << 4 | l << 6;

final List<int> _lines = () {
  final t = List<int>.filled(0x80, -1);
  void set(int code, int u, int r, int d, int l) => t[code - 0x2500] = _arms(u, r, d, l);
  set(0x2500, 0, 1, 0, 1);
  set(0x2501, 0, 2, 0, 2);
  set(0x2502, 1, 0, 1, 0);
  set(0x2503, 2, 0, 2, 0);
  // Corners.
  set(0x250C, 0, 1, 1, 0);
  set(0x250D, 0, 2, 1, 0);
  set(0x250E, 0, 1, 2, 0);
  set(0x250F, 0, 2, 2, 0);
  set(0x2510, 0, 0, 1, 1);
  set(0x2511, 0, 0, 1, 2);
  set(0x2512, 0, 0, 2, 1);
  set(0x2513, 0, 0, 2, 2);
  set(0x2514, 1, 1, 0, 0);
  set(0x2515, 1, 2, 0, 0);
  set(0x2516, 2, 1, 0, 0);
  set(0x2517, 2, 2, 0, 0);
  set(0x2518, 1, 0, 0, 1);
  set(0x2519, 1, 0, 0, 2);
  set(0x251A, 2, 0, 0, 1);
  set(0x251B, 2, 0, 0, 2);
  // Tees.
  set(0x251C, 1, 1, 1, 0);
  set(0x251D, 1, 2, 1, 0);
  set(0x251E, 2, 1, 1, 0);
  set(0x251F, 1, 1, 2, 0);
  set(0x2520, 2, 1, 2, 0);
  set(0x2521, 2, 2, 1, 0);
  set(0x2522, 1, 2, 2, 0);
  set(0x2523, 2, 2, 2, 0);
  set(0x2524, 1, 0, 1, 1);
  set(0x2525, 1, 0, 1, 2);
  set(0x2526, 2, 0, 1, 1);
  set(0x2527, 1, 0, 2, 1);
  set(0x2528, 2, 0, 2, 1);
  set(0x2529, 2, 0, 1, 2);
  set(0x252A, 1, 0, 2, 2);
  set(0x252B, 2, 0, 2, 2);
  set(0x252C, 0, 1, 1, 1);
  set(0x252D, 0, 1, 1, 2);
  set(0x252E, 0, 2, 1, 1);
  set(0x252F, 0, 2, 1, 2);
  set(0x2530, 0, 1, 2, 1);
  set(0x2531, 0, 1, 2, 2);
  set(0x2532, 0, 2, 2, 1);
  set(0x2533, 0, 2, 2, 2);
  set(0x2534, 1, 1, 0, 1);
  set(0x2535, 1, 1, 0, 2);
  set(0x2536, 1, 2, 0, 1);
  set(0x2537, 1, 2, 0, 2);
  set(0x2538, 2, 1, 0, 1);
  set(0x2539, 2, 1, 0, 2);
  set(0x253A, 2, 2, 0, 1);
  set(0x253B, 2, 2, 0, 2);
  // Crosses.
  set(0x253C, 1, 1, 1, 1);
  set(0x253D, 1, 1, 1, 2);
  set(0x253E, 1, 2, 1, 1);
  set(0x253F, 1, 2, 1, 2);
  set(0x2540, 2, 1, 1, 1);
  set(0x2541, 1, 1, 2, 1);
  set(0x2542, 2, 1, 2, 1);
  set(0x2543, 2, 1, 1, 2);
  set(0x2544, 2, 2, 1, 1);
  set(0x2545, 1, 1, 2, 2);
  set(0x2546, 1, 2, 2, 1);
  set(0x2547, 2, 2, 1, 2);
  set(0x2548, 1, 2, 2, 2);
  set(0x2549, 2, 1, 2, 2);
  set(0x254A, 2, 2, 2, 1);
  set(0x254B, 2, 2, 2, 2);
  // Half lines.
  set(0x2574, 0, 0, 0, 1);
  set(0x2575, 1, 0, 0, 0);
  set(0x2576, 0, 1, 0, 0);
  set(0x2577, 0, 0, 1, 0);
  set(0x2578, 0, 0, 0, 2);
  set(0x2579, 2, 0, 0, 0);
  set(0x257A, 0, 2, 0, 0);
  set(0x257B, 0, 0, 2, 0);
  set(0x257C, 0, 2, 0, 1);
  set(0x257D, 1, 0, 2, 0);
  set(0x257E, 0, 1, 0, 2);
  set(0x257F, 2, 0, 1, 0);
  return t;
}();

/// The letter's code when it is one this file draws, else null.
int? boxDrawingCode(String text) {
  if (text.length != 1) return null;
  final code = text.codeUnitAt(0);
  if (code < 0x2500 || code > 0x259F) return null;
  if (code >= 0x2580) return code;
  // Round corners and diagonals.
  if (code >= 0x256D && code <= 0x2573) return code;
  return _lines[code - 0x2500] < 0 ? null : code;
}

void paintBoxDrawing(Canvas canvas, int code, Rect cell, Color color, double dpr, {bool bold = false}) {
  if (code >= 0x2580) return _paintBlock(canvas, code, cell, color);
  double snap(double v) => (v * dpr).roundToDouble() / dpr;
  // One screen pixel for small text, thicker as the text grows.
  final light = math.max(1, (cell.width * dpr / 8).round()) / dpr;
  final heavy = light * 2;
  final cx = snap(cell.left + (cell.width - light) / 2) + light / 2;
  final cy = snap(cell.top + (cell.height - light) / 2) + light / 2;

  if (code >= 0x256D && code <= 0x2570) {
    final r = math.min(cell.width, cell.height) / 2;
    final path = Path();
    switch (code) {
      case 0x256D: // down and right
        path
          ..moveTo(cx, cell.bottom)
          ..lineTo(cx, cy + r)
          ..arcToPoint(Offset(cx + r, cy), radius: Radius.circular(r))
          ..lineTo(cell.right, cy);
      case 0x256E: // down and left
        path
          ..moveTo(cx, cell.bottom)
          ..lineTo(cx, cy + r)
          ..arcToPoint(Offset(cx - r, cy), radius: Radius.circular(r), clockwise: false)
          ..lineTo(cell.left, cy);
      case 0x256F: // up and left
        path
          ..moveTo(cx, cell.top)
          ..lineTo(cx, cy - r)
          ..arcToPoint(Offset(cx - r, cy), radius: Radius.circular(r))
          ..lineTo(cell.left, cy);
      default: // up and right
        path
          ..moveTo(cx, cell.top)
          ..lineTo(cx, cy - r)
          ..arcToPoint(Offset(cx + r, cy), radius: Radius.circular(r), clockwise: false)
          ..lineTo(cell.right, cy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = light,
    );
    return;
  }
  if (code >= 0x2571 && code <= 0x2573) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = light;
    if (code != 0x2572) canvas.drawLine(cell.bottomLeft, cell.topRight, paint);
    if (code != 0x2571) canvas.drawLine(cell.topLeft, cell.bottomRight, paint);
    return;
  }

  final arms = _lines[code - 0x2500];
  double w(int arm) => arm == 0 ? 0 : (arm == 2 ? heavy : light);
  final u = w(arms & 3), r = w(arms >> 2 & 3), d = w(arms >> 4 & 3), l = w(arms >> 6 & 3);
  // Arms reach to the far side of the thickest arm they cross, so corners
  // come out square.
  final across = math.max(l, r), along = math.max(u, d);
  final paint = Paint()
    ..color = color
    ..isAntiAlias = false;
  if (u > 0) canvas.drawRect(Rect.fromLTRB(cx - u / 2, cell.top, cx + u / 2, cy + across / 2), paint);
  if (d > 0) canvas.drawRect(Rect.fromLTRB(cx - d / 2, cy - across / 2, cx + d / 2, cell.bottom), paint);
  if (l > 0) canvas.drawRect(Rect.fromLTRB(cell.left, cy - l / 2, cx + along / 2, cy + l / 2), paint);
  if (r > 0) canvas.drawRect(Rect.fromLTRB(cx - along / 2, cy - r / 2, cell.right, cy + r / 2), paint);
}

void _paintBlock(Canvas canvas, int code, Rect c, Color color) {
  final paint = Paint()
    ..color = color
    ..isAntiAlias = false;
  void part(double l, double t, double r, double b) =>
      canvas.drawRect(Rect.fromLTRB(c.left + c.width * l, c.top + c.height * t, c.left + c.width * r, c.top + c.height * b), paint);
  switch (code) {
    case 0x2580:
      part(0, 0, 1, .5);
    case >= 0x2581 && <= 0x2588:
      part(0, 1 - (code - 0x2580) / 8, 1, 1);
    case >= 0x2589 && <= 0x258F:
      part(0, 0, (0x2590 - code) / 8, 1);
    case 0x2590:
      part(.5, 0, 1, 1);
    case 0x2591 || 0x2592 || 0x2593:
      paint.color = color.withValues(alpha: color.a * (code - 0x2590) / 4);
      part(0, 0, 1, 1);
    case 0x2594:
      part(0, 0, 1, 1 / 8);
    case 0x2595:
      part(7 / 8, 0, 1, 1);
    default:
      // Quarters: upper left, upper right, lower left, lower right.
      const quarters = {
        0x2596: 4,
        0x2597: 8,
        0x2598: 1,
        0x2599: 1 | 4 | 8,
        0x259A: 1 | 8,
        0x259B: 1 | 2 | 4,
        0x259C: 1 | 2 | 8,
        0x259D: 2,
        0x259E: 2 | 4,
        0x259F: 2 | 4 | 8,
      };
      final q = quarters[code] ?? 0;
      if (q & 1 != 0) part(0, 0, .5, .5);
      if (q & 2 != 0) part(.5, 0, 1, .5);
      if (q & 4 != 0) part(0, .5, .5, 1);
      if (q & 8 != 0) part(.5, .5, 1, 1);
  }
}
