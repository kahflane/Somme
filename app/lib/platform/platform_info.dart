// Facts about the system the app runs on, in one place.
//
// Mac, Windows and Linux each have their own words, keys and window rules.
// Screens ask here instead of checking `Platform` themselves, so the three
// systems stay in step.
import 'dart:io' show Platform, Process;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;

/// The three desktop systems Somme runs on.
enum DesktopOs { mac, windows, linux }

/// Tests can pretend to be another system. Leave it null in the app.
DesktopOs? debugDesktopOsOverride;

/// The system the app runs on now.
DesktopOs get desktopOs {
  final forced = debugDesktopOsOverride;
  if (forced != null) return forced;
  if (Platform.isMacOS) return DesktopOs.mac;
  if (Platform.isWindows) return DesktopOs.windows;
  // Anything else (Linux, BSD) gets the Linux look.
  return DesktopOs.linux;
}

bool get isMac => desktopOs == DesktopOs.mac;
bool get isWindows => desktopOs == DesktopOs.windows;
bool get isLinux => desktopOs == DesktopOs.linux;

// ---------------------------------------------------------------- words

/// What we call this device: "Mac", "PC" or "computer".
/// Same words as `deviceWord` in theme/tokens.dart.
String get deviceWord => switch (desktopOs) {
  DesktopOs.mac => 'Mac',
  DesktopOs.windows => 'PC',
  DesktopOs.linux => 'computer',
};

/// "this Mac", "this PC" or "this computer".
String get thisDevice => 'this $deviceWord';

/// Where people allow the microphone, camera and screen for an app.
String get privacySettingsName => switch (desktopOs) {
  DesktopOs.mac => 'System Settings',
  DesktopOs.windows => 'Windows Settings, under Privacy',
  DesktopOs.linux => 'your system settings',
};

// ---------------------------------------------------------------- keys

/// The main shortcut key: Command on the Mac, Control everywhere else.
LogicalKeyboardKey get shortcutKey => isMac ? LogicalKeyboardKey.meta : LogicalKeyboardKey.control;

/// The name of that key as people see it: "⌘" or "Ctrl".
String get shortcutKeyLabel => isMac ? '⌘' : 'Ctrl';

/// A shortcut that uses the main key, for example Cmd+K on the Mac and
/// Ctrl+K on Windows and Linux.
SingleActivator shortcut(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
    SingleActivator(key, meta: isMac, control: !isMac, shift: shift, alt: alt);

/// A shortcut for the app itself, like a new tab. On Windows and Linux it
/// adds Shift, because a terminal needs Ctrl+T and Ctrl+W for the shell.
SingleActivator appShortcut(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
    isMac ? SingleActivator(key, meta: true, shift: shift, alt: alt) : SingleActivator(key, control: true, shift: true, alt: alt);

/// How [appShortcut] is written: "⌘T" on the Mac, "Ctrl+Shift+T" elsewhere.
String appShortcutLabel(String key, {bool shift = false, bool alt = false}) =>
    isMac ? shortcutLabel(key, shift: shift, alt: alt) : shortcutLabel(key, shift: true, alt: alt);

/// The second thing a key does, like splitting down where the key alone
/// splits right. The Mac adds Shift. Windows and Linux have Shift in every
/// app shortcut already, so they add Alt.
SingleActivator appShortcutMore(LogicalKeyboardKey key) =>
    isMac ? SingleActivator(key, meta: true, shift: true) : SingleActivator(key, control: true, shift: true, alt: true);

String appShortcutMoreLabel(String key) => isMac ? shortcutLabel(key, shift: true) : shortcutLabel(key, shift: true, alt: true);

/// True while the main shortcut key is held down.
bool get shortcutKeyPressed {
  final keys = HardwareKeyboard.instance;
  return isMac ? keys.isMetaPressed : keys.isControlPressed;
}

/// How a shortcut is written on this system: "⌘K" or "⇧⌘K" on the Mac,
/// "Ctrl+K" or "Ctrl+Shift+K" on Windows and Linux (their own guides write
/// keys this way).
String shortcutLabel(String key, {bool shift = false, bool alt = false}) {
  if (isMac) return '${alt ? '⌥' : ''}${shift ? '⇧' : ''}⌘$key';
  return ['Ctrl', if (shift) 'Shift', if (alt) 'Alt', key].join('+');
}

// ---------------------------------------------------------------- fonts

/// The font family for text. The Mac and Windows use their own system font.
/// On Linux the app brings Inter (see app/assets/fonts), because Linux
/// systems differ a lot and GNOME's own new font is based on Inter.
String get uiFontFamily => switch (desktopOs) {
  DesktopOs.mac => '.AppleSystemUIFont',
  DesktopOs.windows => 'Segoe UI Variable Text',
  DesktopOs.linux => 'Inter',
};

/// Fonts to try when a letter is missing from the main font.
List<String> get uiFontFallback => switch (desktopOs) {
  // The same list the Mac uses today, so nothing changes there.
  DesktopOs.mac => const ['Segoe UI', 'Noto Sans', 'sans-serif'],
  // Windows 10 has no Segoe UI Variable, only Segoe UI.
  DesktopOs.windows => const ['Segoe UI', 'Segoe UI Emoji'],
  DesktopOs.linux => const ['Noto Sans', 'Cantarell', 'DejaVu Sans', 'sans-serif'],
};

/// A fixed-width font for codes and keys.
String get monoFontFamily => switch (desktopOs) {
  DesktopOs.mac => 'Menlo',
  DesktopOs.windows => 'Consolas',
  DesktopOs.linux => 'DejaVu Sans Mono',
};

/// Fonts tried when the chosen one lacks a glyph: the symbols prompts and
/// tools draw (Nerd Fonts), then emoji. Fonts that are not installed are
/// passed over.
const symbolFontFallback = [
  'Symbols Nerd Font Mono',
  'Symbols Nerd Font',
  'Hack Nerd Font Mono',
  'JetBrainsMono Nerd Font Mono',
  'MesloLGS NF',
  'Apple Color Emoji',
  'Noto Color Emoji',
  'Segoe UI Emoji',
  'Segoe UI Symbol',
];

List<String> get monoFontFallback => const ['SF Mono', 'Cascadia Mono', 'Consolas', 'Noto Sans Mono', 'Liberation Mono', 'monospace', ...symbolFontFallback];

// ---------------------------------------------------------------- window

/// Which window buttons to show and on which side.
///
/// The Mac draws its own traffic lights, so there both lists are empty.
/// Windows always has minimize, maximize and close on the right. On Linux
/// people can choose (GNOME setting "button-layout"); we read it once in
/// [initWindowChrome].
class WindowButtonLayout {
  const WindowButtonLayout({this.left = const [], this.right = const []});

  final List<WindowButtonKind> left;
  final List<WindowButtonKind> right;

  bool get isEmpty => left.isEmpty && right.isEmpty;

  /// Reads GNOME's "close,minimize:maximize" style text. Names that are not
  /// window buttons (like "appmenu" or "icon") are left out.
  static WindowButtonLayout parse(String text) {
    var t = text.trim();
    if (t.startsWith("'") && t.endsWith("'") && t.length >= 2) t = t.substring(1, t.length - 1);
    final sides = t.split(':');
    List<WindowButtonKind> side(String s) => [for (final name in s.split(',')) ?WindowButtonKind.fromName(name.trim())];
    if (sides.length < 2) return WindowButtonLayout(right: side(sides.first));
    return WindowButtonLayout(left: side(sides[0]), right: side(sides[1]));
  }

  static const windows = WindowButtonLayout(right: [WindowButtonKind.minimize, WindowButtonKind.maximize, WindowButtonKind.close]);

  /// What most Linux systems (Ubuntu, Fedora with settings changed, KDE) show.
  static const linuxDefault = windows;
}

enum WindowButtonKind {
  minimize,
  maximize,
  close;

  static WindowButtonKind? fromName(String name) => switch (name) {
    'minimize' => minimize,
    'maximize' => maximize,
    'close' => close,
    _ => null,
  };
}

WindowButtonLayout _linuxLayout = WindowButtonLayout.linuxDefault;

/// Tests can try other button layouts. Leave it null in the app.
WindowButtonLayout? debugWindowButtonLayoutOverride;

/// The window buttons this system wants.
WindowButtonLayout get windowButtonLayout =>
    debugWindowButtonLayoutOverride ??
    switch (desktopOs) {
      DesktopOs.mac => const WindowButtonLayout(),
      DesktopOs.windows => WindowButtonLayout.windows,
      DesktopOs.linux => _linuxLayout,
    };

/// Call once at start, before `runApp`. On Linux it reads where the person
/// wants the window buttons. Never throws; without the setting the usual
/// minimize, maximize, close on the right is used.
Future<void> initWindowChrome() async {
  if (!isLinux) return;
  try {
    final result = await Process.run('gsettings', ['get', 'org.gnome.desktop.wm.preferences', 'button-layout']).timeout(const Duration(seconds: 2));
    if (result.exitCode != 0) return;
    final layout = WindowButtonLayout.parse('${result.stdout}');
    // A layout with no buttons at all would leave no way to close the
    // window with the mouse, so keep the default then.
    if (!layout.isEmpty) _linuxLayout = layout;
  } on Object {
    // No gsettings (not GNOME, or inside a sandbox): keep the default.
  }
}

/// Height of the title strip at the top of the window on Windows and Linux
/// (see WindowFrame). The whole app sits below it. Zero on the Mac, where
/// the traffic lights sit in the sidebar instead.
double get captionHeight => switch (desktopOs) {
  DesktopOs.mac => 0,
  // Windows 11 caption buttons are 46 x 32.
  DesktopOs.windows => 32,
  // Room for GNOME's 24 px round buttons with a little air around them.
  DesktopOs.linux => 38,
};
