import 'dart:io';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:path/path.dart' as p;

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/terminal.dart' as rs;
import '../../widgets/menu.dart';

/// What the system calls showing a file in its file manager.
String get revealLabel => os.isMac ? 'Reveal in Finder' : (os.isWindows ? 'Show in Explorer' : 'Show in Files');

/// The menu items for a saved file, wherever its tab shows: show it,
/// open a terminal beside it, copy where it is. A file on a server only
/// has its path to copy.
List<MenuEntry> fileEntries(String path, {required bool local}) {
  final root = local ? projectRoot(path) : null;
  return [
    if (local) ...[
      MenuEntry(revealLabel, icon: LucideIcons300.folderSearch, onTap: () => _reveal(path)),
      MenuEntry(
        'Open in Terminal',
        icon: LucideIcons300.squareTerminal,
        onTap: () => core.work.openLocal(dir: p.dirname(path)),
      ),
      MenuEntry.divider,
    ],
    MenuEntry('Copy Path', icon: LucideIcons300.copy, onTap: () => _copy(path)),
    if (root != null)
      MenuEntry(
        'Copy Relative Path',
        icon: LucideIcons300.copy,
        onTap: () => _copy(p.relative(path, from: root)),
      ),
  ];
}

/// The project a file on this computer is in: the nearest folder above it
/// that git keeps. Null when it is in none.
String? projectRoot(String path) {
  var dir = p.dirname(path);
  while (true) {
    // A worktree has a .git file, not a folder.
    if (FileSystemEntity.typeSync(p.join(dir, '.git')) != FileSystemEntityType.notFound) return dir;
    final up = p.dirname(dir);
    if (up == dir) return null;
    dir = up;
  }
}

Future<void> _reveal(String path) async {
  try {
    await rs.revealPath(path: path);
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

void _copy(String text) {
  Clipboard.setData(ClipboardData(text: text));
  core.notes.show('Copied the path');
}
