// Window buttons (minimize, maximize or restore, close) and drag areas for
// Windows and Linux.
//
// The app hides the system title bar on every desktop and draws its own
// window. The Mac keeps its own traffic lights (see MainFlutterWindow.swift),
// so on the Mac everything here draws nothing. On Windows the buttons follow
// Windows 11 (46 x 32, thin glyphs, close turns red). On Linux they follow
// GNOME (round buttons, the person's chosen button order).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/tokens.dart';
import 'platform_info.dart';

/// Maximize the window, or bring it back to its old size if it already is.
Future<void> toggleMaximize() async {
  if (await windowManager.isMaximized()) {
    await windowManager.unmaximize();
  } else {
    await windowManager.maximize();
  }
}

/// The title strip for Windows and Linux: a thin band across the top of the
/// window with the window buttons. The whole app sits below it, so the
/// buttons never cover a button of the app, on any screen. The window
/// background runs under the strip, so strip and app look like one surface.
/// Drag the strip to move the window; double click it to maximize.
///
/// On the Mac it only returns [child] (the Mac keeps its traffic lights).
///
/// Use it once, in `MaterialApp.builder`.
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final strip = captionHeight;
    if (strip == 0) return child;
    final media = MediaQuery.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        const _WindowBackground(),
        Padding(
          padding: EdgeInsets.only(top: strip),
          // Tell the app how much room it really has.
          child: MediaQuery(
            data: media.copyWith(size: Size(media.size.width, math.max(0, media.size.height - strip))),
            child: child,
          ),
        ),
        Positioned(top: 0, left: 0, right: 0, height: strip, child: const _TitleStrip()),
        // Windows hides the top resize edge together with the title bar,
        // so we give it back: a thin band along the very top.
        if (isWindows) const Positioned(top: 0, left: 0, right: 0, height: 5, child: _TopResizeEdge()),
      ],
    );
  }
}

/// The same background the app paints on its window, for under the strip.
class _WindowBackground extends StatelessWidget {
  const _WindowBackground();

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<Tokens>();
    if (tokens == null) return ColoredBox(color: Theme.of(context).scaffoldBackgroundColor);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.windowBase,
        gradient: tokens.window.length == 3
            ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: tokens.window, stops: const [0, .52, 1])
            : null,
      ),
    );
  }
}

class _TitleStrip extends StatelessWidget {
  const _TitleStrip();

  @override
  Widget build(BuildContext context) {
    final layout = windowButtonLayout;
    final tokens = Theme.of(context).extension<Tokens>();
    final dark = tokens?.dark ?? Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        const WindowDragArea(child: SizedBox.expand()),
        Row(
          children: [
            if (layout.left.isNotEmpty)
              WindowButtons(kinds: layout.left)
            else if (isWindows)
              // Windows 11 shows the app name at the left of the title bar.
              IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(
                    'Somme',
                    style: TextStyle(
                      fontFamily: uiFontFamily,
                      fontFamilyFallback: uiFontFallback,
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      decoration: TextDecoration.none,
                      color: (dark ? Colors.white : Colors.black).withValues(alpha: .62),
                    ),
                  ),
                ),
              ),
            const Spacer(),
            if (layout.right.isNotEmpty) WindowButtons(kinds: layout.right),
          ],
        ),
      ],
    );
  }
}

/// Drag here to move the window. Double click maximizes or restores it. A
/// right click opens the system window menu (Windows and Linux).
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (isMac) return DragToMoveArea(child: child);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: toggleMaximize,
      onSecondaryTapUp: (_) => windowManager.popUpWindowMenu(),
      child: child,
    );
  }
}

/// The window buttons in the given order. Draws nothing on the Mac.
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key, this.kinds});

  /// Which buttons, in order. Defaults to this system's own set.
  final List<WindowButtonKind>? kinds;

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> with WindowListener {
  bool _maximized = false;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    if (isMac) return;
    windowManager.addListener(this);
    unawaited(_readState());
  }

  Future<void> _readState() async {
    try {
      final maximized = await windowManager.isMaximized();
      final active = await windowManager.isFocused();
      if (!mounted) return;
      setState(() {
        _maximized = maximized;
        _active = active;
      });
    } on Object {
      // No window plugin (tests): keep the defaults.
    }
  }

  @override
  void dispose() {
    if (!isMac) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);
  @override
  void onWindowRestore() => unawaited(_readState());
  @override
  void onWindowFocus() => setState(() => _active = true);
  @override
  void onWindowBlur() => setState(() => _active = false);

  @override
  Widget build(BuildContext context) {
    if (isMac) return const SizedBox.shrink();
    final kinds = widget.kinds ?? [...windowButtonLayout.left, ...windowButtonLayout.right];
    final linux = isLinux;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: linux ? 4 : 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final kind in kinds)
            _CaptionButton(
              kind: kind,
              maximized: _maximized,
              active: _active,
              linux: linux,
              onTap: switch (kind) {
                WindowButtonKind.minimize => windowManager.minimize,
                WindowButtonKind.maximize => toggleMaximize,
                WindowButtonKind.close => windowManager.close,
              },
            ),
        ],
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({required this.kind, required this.maximized, required this.active, required this.linux, required this.onTap});

  final WindowButtonKind kind;
  final bool maximized, active, linux;
  final Future<void> Function() onTap;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false, _down = false;

  void _forget() {
    _hover = false;
    _down = false;
  }

  String get _label => switch (widget.kind) {
    WindowButtonKind.minimize => 'Minimize',
    WindowButtonKind.maximize => widget.maximized ? 'Restore' : 'Maximize',
    WindowButtonKind.close => 'Close',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<Tokens>();
    final dark = tokens?.dark ?? Theme.of(context).brightness == Brightness.dark;
    final ink = tokens?.tx ?? (dark ? Colors.white : Colors.black);
    final face = widget.linux ? _linuxFace(ink) : _windowsFace(ink, dark);

    return Semantics(
      button: true,
      label: _label,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(_forget),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTap: () {
            // The pointer may never "leave" a window that gets minimized
            // or closed, so forget the hover now.
            setState(_forget);
            unawaited(widget.onTap());
          },
          child: face,
        ),
      ),
    );
  }

  /// Windows 11: a 46 x 32 block, a soft grey on hover, red for close.
  Widget _windowsFace(Color ink, bool dark) {
    final close = widget.kind == WindowButtonKind.close;
    // Colours from the Windows 11 caption buttons.
    const closeRed = Color(0xFFC42B1C);
    final Color fill;
    if (close && (_hover || _down)) {
      fill = _down ? closeRed.withValues(alpha: .9) : closeRed;
    } else if (_down) {
      fill = dark ? const Color(0x0FFFFFFF) : const Color(0x0C000000);
    } else if (_hover) {
      fill = dark ? const Color(0x17FFFFFF) : const Color(0x12000000);
    } else {
      fill = const Color(0x00000000);
    }
    Color glyph = ink.withValues(alpha: widget.active ? .9 : .4);
    if (close && (_hover || _down)) glyph = Colors.white.withValues(alpha: _down ? .75 : 1);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 90),
      curve: Motion.smooth,
      width: 46,
      height: 32,
      color: fill,
      alignment: Alignment.center,
      child: CustomPaint(size: const Size(10, 10), painter: _WindowsGlyph(widget.kind, widget.maximized, glyph)),
    );
  }

  /// GNOME: a round button with a light circle behind a small symbol.
  Widget _linuxFace(Color ink) {
    final circle = ink.withValues(alpha: _down ? .28 : (_hover ? .15 : .10));
    final glyph = ink.withValues(alpha: widget.active ? .9 : .5);
    return SizedBox(
      width: 34,
      height: 38,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Motion.smooth,
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: circle, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: CustomPaint(size: const Size(16, 16), painter: _GnomeGlyph(widget.kind, widget.maximized, glyph)),
        ),
      ),
    );
  }
}

/// A line width that lands on whole screen pixels, so thin glyphs stay sharp.
double _hairline(double devicePixelRatio, {double physical = 1}) => math.max(1.0, (devicePixelRatio * physical).roundToDouble()) / devicePixelRatio;

/// The Windows 11 caption glyphs (like Segoe Fluent Icons ChromeMinimize,
/// ChromeMaximize, ChromeRestore and ChromeClose), drawn in a 10 x 10 box.
class _WindowsGlyph extends CustomPainter {
  _WindowsGlyph(this.kind, this.maximized, this.color);
  final WindowButtonKind kind;
  final bool maximized;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final dpr = WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
    final w = _hairline(dpr);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..isAntiAlias = true;
    final h = w / 2;
    switch (kind) {
      case WindowButtonKind.minimize:
        final y = (5 * dpr).roundToDouble() / dpr + h;
        canvas.drawLine(Offset(0, y), Offset(10, y), p);
      case WindowButtonKind.maximize when !maximized:
        canvas.drawRRect(RRect.fromLTRBR(h, h, 10 - h, 10 - h, const Radius.circular(1.5)), p);
      case WindowButtonKind.maximize:
        // Restore: a front square and the edges of one behind it.
        final front = RRect.fromLTRBR(h, 2 + h, 8 - h, 10 - h, const Radius.circular(1.2));
        final back = RRect.fromLTRBR(2 + h, h, 10 - h, 8 - h, const Radius.circular(1.2));
        canvas.save();
        canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRect(front.outerRect.inflate(w))));
        canvas.drawRRect(back, p);
        canvas.restore();
        canvas.drawRRect(front, p);
      case WindowButtonKind.close:
        canvas.drawLine(const Offset(0, 0), const Offset(10, 10), p);
        canvas.drawLine(const Offset(10, 0), const Offset(0, 10), p);
    }
  }

  @override
  bool shouldRepaint(_WindowsGlyph old) => old.kind != kind || old.maximized != maximized || old.color != color;
}

/// GNOME's window symbols, drawn in a 16 x 16 box.
class _GnomeGlyph extends CustomPainter {
  _GnomeGlyph(this.kind, this.maximized, this.color);
  final WindowButtonKind kind;
  final bool maximized;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    switch (kind) {
      case WindowButtonKind.minimize:
        canvas.drawLine(const Offset(4.5, 10.5), const Offset(11.5, 10.5), p);
      case WindowButtonKind.maximize when !maximized:
        canvas.drawRRect(RRect.fromLTRBR(4.5, 4.5, 11.5, 11.5, const Radius.circular(1.5)), p);
      case WindowButtonKind.maximize:
        canvas.drawRRect(RRect.fromLTRBR(4.25, 6.25, 9.75, 11.75, const Radius.circular(1.2)), p);
        final back = Path()
          ..moveTo(6.25, 4.25)
          ..lineTo(10.5, 4.25)
          ..arcToPoint(const Offset(11.75, 5.5), radius: const Radius.circular(1.25))
          ..lineTo(11.75, 9.75);
        canvas.drawPath(back, p);
      case WindowButtonKind.close:
        canvas.drawLine(const Offset(5, 5), const Offset(11, 11), p);
        canvas.drawLine(const Offset(11, 5), const Offset(5, 11), p);
    }
  }

  @override
  bool shouldRepaint(_GnomeGlyph old) => old.kind != kind || old.maximized != maximized || old.color != color;
}

/// The thin top strip that resizes the window from its top edge (Windows).
/// Off while the window is maximized.
class _TopResizeEdge extends StatefulWidget {
  const _TopResizeEdge();

  @override
  State<_TopResizeEdge> createState() => _TopResizeEdgeState();
}

class _TopResizeEdgeState extends State<_TopResizeEdge> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(
      windowManager.isMaximized().then((m) {
        if (mounted) setState(() => _maximized = m);
      }, onError: (Object _) {}),
    );
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    if (_maximized) return const SizedBox.shrink();
    Widget edge(ResizeEdge e, MouseCursor cursor) => MouseRegion(
      cursor: cursor,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onPanStart: (_) => windowManager.startResizing(e)),
    );
    return Row(
      children: [
        SizedBox(width: 8, child: edge(ResizeEdge.topLeft, SystemMouseCursors.resizeUpLeftDownRight)),
        Expanded(child: edge(ResizeEdge.top, SystemMouseCursors.resizeUpDown)),
        SizedBox(width: 8, child: edge(ResizeEdge.topRight, SystemMouseCursors.resizeUpRightDownLeft)),
      ],
    );
  }
}
