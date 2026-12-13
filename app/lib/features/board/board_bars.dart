import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/tokens.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import 'board_items.dart';
import 'board_model.dart';

/// A small square button on a board's bars.
class BarButton extends StatelessWidget {
  const BarButton({super.key, required this.icon, required this.label, this.onTap, this.on = false, this.size = 32, this.iconSize = 16, this.color});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool on;
  final double size, iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        radius: 8,
        label: label,
        selected: on,
        pressScale: .9,
        onTap: onTap,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.easeOut,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: on ? t.accent.withValues(alpha: t.dark ? .28 : .14) : (s.hovered ? t.f1 : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: iconSize, color: onTap == null ? t.t3 : (color ?? (on ? t.accentText : t.tx.withValues(alpha: .85)))),
        ),
      ),
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap();
  @override
  Widget build(BuildContext context) => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 5), color: context.tk.line);
}

/// The tools, along the bottom of the board, as Freeform has them.
class ToolPalette extends StatelessWidget {
  const ToolPalette({super.key, required this.board, required this.onAi, required this.keys, required this.onImage});
  final Board board;
  final VoidCallback onAi;

  /// Asks for pictures to put on the board.
  final VoidCallback onImage;

  /// How a shortcut is written on this system.
  final String Function(String key) keys;

  static const shapes = [
    ('round', 'Rounded', LucideIcons.squareRoundCorner),
    ('rect', 'Rectangle', LucideIcons.square),
    ('ellipse', 'Ellipse', LucideIcons.circle),
    ('diamond', 'Diamond', LucideIcons.diamond),
    ('triangle', 'Triangle', LucideIcons.triangle),
    ('hexagon', 'Hexagon', LucideIcons.hexagon),
    ('parallelogram', 'Slanted', LucideIcons.rectangleHorizontal),
    ('cylinder', 'Database', LucideIcons.database),
    ('star', 'Star', LucideIcons.star),
  ];

  static const presets = [
    ('slide', 'Slide 16:9', LucideIcons.presentation),
    ('phone', 'Phone', LucideIcons.smartphone),
    ('tablet', 'Tablet', LucideIcons.tablet),
    ('browser', 'Browser', LucideIcons.appWindow),
    ('desktop', 'Desktop', LucideIcons.monitor),
  ];

  @override
  Widget build(BuildContext context) {
    final tool = board.tool;
    Widget b(BoardTool t, IconData icon, String label, String key) =>
        BarButton(icon: icon, label: '$label  ($key)', on: tool == t, onTap: () => board.tool = t);
    return GlassPanel(
      radius: 13,
      solid: true,
      padding: const EdgeInsets.all(5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          b(BoardTool.select, LucideIcons.mousePointer2, 'Select', 'V'),
          b(BoardTool.hand, LucideIcons.hand, 'Move the board', 'H'),
          const _Gap(),
          b(BoardTool.sticky, LucideIcons.stickyNote, 'Sticky note', 'N'),
          b(BoardTool.text, LucideIcons.type, 'Text', 'T'),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.shape, shapes.firstWhere((s) => s.$1 == board.nextShape, orElse: () => shapes.first).$3, 'Shape', 'R'),
              label: 'Pick a shape',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in shapes)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextShape == id,
                      onTap: () {
                        board.nextShape = id;
                        board.tool = BoardTool.shape;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          b(BoardTool.arrow, LucideIcons.moveUpRight, 'Arrow', 'A'),
          BarButton(
            icon: board.penKind == 'marker' ? LucideIcons.highlighter : (board.penKind == 'eraser' ? LucideIcons.eraser : LucideIcons.penLine),
            label: 'Draw  (P)',
            on: tool == BoardTool.pen,
            onTap: () {
              if (board.penKind == 'eraser') board.penKind = 'pen';
              board.tool = BoardTool.pen;
            },
          ),
          BarButton(icon: LucideIcons.imagePlus, label: 'Picture  (I)', onTap: onImage),
          const _Gap(),
          b(BoardTool.mind, LucideIcons.network, 'Mind map', 'M'),
          b(BoardTool.table, LucideIcons.table, 'Table', 'G'),
          b(BoardTool.chart, LucideIcons.chartColumn, 'Chart', 'C'),
          const _Gap(),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.frame, LucideIcons.frame, 'Frame, a slide', 'F'),
              label: 'Pick a frame size',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in presets)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextPreset == id,
                      onTap: () {
                        board.nextPreset = id;
                        board.tool = BoardTool.frame;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          Builder(
            builder: (context) => _WithMenu(
              tool: b(BoardTool.widget, LucideIcons.layoutTemplate, 'Wireframe', 'W'),
              label: 'Pick a part',
              onMenu: () => showPopMenuBelow(
                context,
                width: 190,
                items: [
                  for (final (id, name, icon) in WireItem.kinds)
                    MenuEntry(
                      name,
                      icon: icon,
                      checked: board.nextWidget == id,
                      onTap: () {
                        board.nextWidget = id;
                        board.tool = BoardTool.widget;
                        board.touch();
                      },
                    ),
                ],
              ),
            ),
          ),
          const _Gap(),
          BarButton(icon: LucideIcons.sparkles, label: 'Draw with AI  (${keys('J')})', onTap: onAi, color: context.tk.accentText),
        ],
      ),
    );
  }
}

/// A tool with a small arrow under it that opens its choices.
class _WithMenu extends StatelessWidget {
  const _WithMenu({required this.tool, required this.label, required this.onMenu});
  final Widget tool;
  final String label;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        tool,
        Positioned(
          right: -1,
          bottom: -1,
          child: Tooltip(
            message: label,
            waitDuration: const Duration(milliseconds: 500),
            child: GestureDetector(
              onTap: onMenu,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(LucideIcons.chevronDown, size: 9, color: t.t2),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// How big the board is drawn: smaller, the size, bigger, and fit.
class ZoomControl extends StatelessWidget {
  const ZoomControl({super.key, required this.zoom, required this.onZoom, required this.onFit, required this.onActual});
  final double zoom;
  final ValueChanged<double> onZoom;
  final VoidCallback onFit, onActual;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return GlassPanel(
      radius: 11,
      solid: true,
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BarButton(icon: LucideIcons.minus, label: 'Smaller', size: 28, iconSize: 14, onTap: () => onZoom(zoom / 1.25)),
          Tooltip(
            message: 'Actual size',
            waitDuration: const Duration(milliseconds: 500),
            child: Pressable(
              radius: 7,
              label: 'Actual size',
              onTap: onActual,
              builder: (context, s) => Container(
                width: 50,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: s.hovered ? t.f1 : Colors.transparent, borderRadius: BorderRadius.circular(7)),
                child: Text('${(zoom * 100).round()}%', style: t.small.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ),
          ),
          BarButton(icon: LucideIcons.plus, label: 'Bigger', size: 28, iconSize: 14, onTap: () => onZoom(zoom * 1.25)),
          BarButton(icon: LucideIcons.scan, label: 'Fit everything  (⇧1)', size: 28, iconSize: 14, onTap: onFit),
        ],
      ),
    );
  }
}

/// While drawing: pen, highlighter or eraser, the colour, and how thick.
class PenBar extends StatelessWidget {
  const PenBar({super.key, required this.board});
  final Board board;

  static const colors = [0xFF1C1C1E, 0xFFFFFFFF, 0xFFFF3B30, 0xFFFF9F0A, 0xFFFFCC00, 0xFF34C759, 0xFF0A6CF0, 0xFFAF52DE];
  static const widths = [2.0, 4.0, 8.0];

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    void set(void Function() change) {
      change();
      board.touch();
    }

    return GlassPanel(
      radius: 12,
      solid: true,
      padding: const EdgeInsets.all(4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (kind, icon, label) in const [
            ('pen', LucideIcons.penLine, 'Pen  (P)'),
            ('marker', LucideIcons.highlighter, 'Highlighter'),
            ('eraser', LucideIcons.eraser, 'Eraser  (E)'),
          ])
            BarButton(icon: icon, label: label, size: 30, iconSize: 15, on: board.penKind == kind, onTap: () => set(() => board.penKind = kind)),
          const _Gap(),
          for (final c in colors)
            Tooltip(
              message: colorHex(c),
              waitDuration: const Duration(milliseconds: 500),
              child: Pressable(
                radius: 12,
                label: 'Pen ${colorHex(c)}',
                pressScale: .9,
                onTap: () => set(() {
                  board.penColor = c;
                  if (board.penKind == 'eraser') board.penKind = 'pen';
                }),
                builder: (context, s) => SizedBox(
                  width: 26,
                  height: 30,
                  child: Center(
                    child: AnimatedContainer(
                      duration: Motion.fast,
                      width: board.penColor == c ? 20 : (s.hovered ? 18 : 16),
                      height: board.penColor == c ? 20 : (s.hovered ? 18 : 16),
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(color: board.penColor == c ? t.accent : t.line2, width: board.penColor == c ? 2 : .8),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const _Gap(),
          for (final w in widths)
            Pressable(
              radius: 7,
              label: 'Line ${w.round()}',
              pressScale: .9,
              selected: board.penWidth == w,
              onTap: () => set(() => board.penWidth = w),
              builder: (context, s) => AnimatedContainer(
                duration: Motion.fast,
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: board.penWidth == w ? t.accent.withValues(alpha: t.dark ? .28 : .14) : (s.hovered ? t.f1 : Colors.transparent),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: 16,
                  height: w.clamp(2, 7),
                  decoration: BoxDecoration(color: t.tx.withValues(alpha: .85), borderRadius: BorderRadius.circular(4)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
