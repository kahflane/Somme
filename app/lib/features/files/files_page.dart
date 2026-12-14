import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/files.dart' as fs;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/host_icon.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import 'files_model.dart';

const double _rowH = 28;

/// Files on this computer and on hosts, side by side. Drag from one side to
/// the other to copy.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  @override
  void initState() {
    super.initState();
    core.files.start();
  }

  @override
  Widget build(BuildContext context) {
    final files = core.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader(title: 'Files', note: 'Drag files from one side to the other to copy them.'),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _PaneView(files.panes[0]).rise()),
                const SizedBox(width: 10),
                Expanded(child: _PaneView(files.panes[1]).rise(1)),
              ],
            ),
          ),
        ),
        _Transfers(files),
        const SizedBox(height: 10),
      ],
    );
  }
}

String sizeText(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes / 1000;
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1)} ${units[unit]}';
}

String _two(int n) => n.toString().padLeft(2, '0');

String modifiedText(int? millis) {
  if (millis == null) return '';
  final at = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  final time = '${_two(at.hour)}:${_two(at.minute)}';
  if (at.year == now.year && at.month == now.month && at.day == now.day) return 'Today $time';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final day = '${at.day} ${months[at.month - 1]}';
  return at.year == now.year ? '$day $time' : '$day ${at.year}';
}

IconData _iconFor(fs.FileEntry e) {
  if (e.isSymlink) return e.isDir ? LucideIcons300.folderSymlink : LucideIcons300.fileSymlink;
  if (e.isDir) return LucideIcons300.folder;
  final dot = e.name.lastIndexOf('.');
  final ext = dot <= 0 ? '' : e.name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'svg' || 'heic' || 'ico' => LucideIcons300.fileImage,
    'zip' || 'gz' || 'tgz' || 'bz2' || 'xz' || 'tar' || '7z' || 'rar' => LucideIcons300.fileArchive,
    'mp3' || 'wav' || 'flac' || 'm4a' || 'ogg' => LucideIcons300.fileMusic,
    'mp4' || 'mov' || 'mkv' || 'webm' || 'avi' => LucideIcons300.fileVideo,
    'rs' ||
    'dart' ||
    'js' ||
    'ts' ||
    'tsx' ||
    'jsx' ||
    'py' ||
    'go' ||
    'c' ||
    'h' ||
    'cpp' ||
    'java' ||
    'kt' ||
    'swift' ||
    'rb' ||
    'php' ||
    'html' ||
    'css' => LucideIcons300.fileCode,
    'json' || 'yaml' || 'yml' || 'toml' || 'xml' || 'ini' || 'conf' || 'env' => LucideIcons300.fileBraces,
    'sh' || 'bash' || 'zsh' || 'fish' => LucideIcons300.fileTerminal,
    'md' || 'txt' || 'log' || 'pdf' || 'doc' || 'docx' => LucideIcons300.fileText,
    'key' || 'pem' || 'pub' || 'crt' => LucideIcons300.fileKey,
    _ => LucideIcons300.file,
  };
}

bool _validName(String name) => name.isNotEmpty && name != '.' && name != '..' && !name.contains('/') && !name.contains('\\');

/// One side: where it looks, the folder, and its rows.
class _PaneView extends StatefulWidget {
  const _PaneView(this.pane);
  final FilePane pane;

  @override
  State<_PaneView> createState() => _PaneViewState();
}

class _PaneViewState extends State<_PaneView> {
  FilePane get pane => widget.pane;
  final _focus = FocusNode(debugLabel: 'file pane');
  final _scroll = ScrollController();
  final _path = TextEditingController();
  final _pathFocus = FocusNode(debugLabel: 'file path');
  bool _over = false;
  String? _lastDown;
  Duration _lastDownAt = Duration.zero;

  /// The pointer whose press landed on a row, so the list behind the row
  /// does not also read it as a press on empty space.
  int _rowPointer = -1;

  @override
  void initState() {
    super.initState();
    pane.addListener(_changed);
    _path.text = pane.path;
  }

  @override
  void dispose() {
    pane.removeListener(_changed);
    _focus.dispose();
    _scroll.dispose();
    _path.dispose();
    _pathFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_pathFocus.hasFocus && _path.text != pane.path) _path.text = pane.path;
  }

  String get _otherSide => pane.side == 0 ? 'right' : 'left';

  // ------------------------------------------------------------ actions

  void _send(List<fs.FileEntry> list) => core.files.send(pane, list);

  Future<void> _newFolder() async {
    await showSheet<void>(
      context,
      width: 360,
      builder: (_) => _NameSheet(title: 'New folder', action: 'Create', hint: 'Folder name', onDone: pane.makeFolder),
    );
  }

  Future<void> _rename(fs.FileEntry e) async {
    await showSheet<void>(
      context,
      width: 360,
      builder: (_) => _NameSheet(
        title: 'Rename',
        action: 'Rename',
        hint: 'New name',
        initial: e.name,
        onDone: (name) async => name == e.name ? null : pane.rename(e, name),
      ),
    );
  }

  Future<void> _delete(List<fs.FileEntry> list) async {
    if (list.isEmpty) return;
    final title = list.length == 1 ? 'Delete "${list.single.name}"?' : 'Delete ${list.length} items?';
    final ok = await confirm(context, title: title, text: 'Folders are deleted with everything in them. This cannot be undone.', action: 'Delete');
    if (!ok) return;
    final failed = await pane.delete(list);
    if (failed != null) core.notes.show('Could not delete: $failed', bad: true);
  }

  void _copyPath(fs.FileEntry e) {
    Clipboard.setData(ClipboardData(text: e.path));
    core.notes.show('Path copied');
  }

  void _rowMenu(Offset at, fs.FileEntry e) {
    pane.include(e);
    final picked = pane.picked;
    final many = picked.length > 1;
    showPopMenu(
      context,
      at: at,
      width: 224,
      items: [
        if (pane.opens(e) && !many) MenuEntry('Open', icon: LucideIcons300.folderOpen, onTap: () => pane.open(e)),
        MenuEntry(
          many ? 'Copy ${picked.length} items to the $_otherSide' : 'Copy to the $_otherSide',
          icon: pane.side == 0 ? LucideIcons300.arrowRight : LucideIcons300.arrowLeft,
          onTap: () => _send(picked),
        ),
        MenuEntry.divider,
        if (!many) MenuEntry('Rename…', icon: LucideIcons300.pencil, onTap: () => _rename(e)),
        if (!many) MenuEntry('Copy path', icon: LucideIcons300.copy, onTap: () => _copyPath(e)),
        MenuEntry('New folder…', icon: LucideIcons300.folderPlus, onTap: _newFolder),
        MenuEntry.divider,
        MenuEntry(many ? 'Delete ${picked.length} items…' : 'Delete…', icon: LucideIcons300.trash2, danger: true, onTap: () => _delete(picked)),
      ],
    );
  }

  void _spaceMenu(Offset at) {
    pane.clearPicked();
    showPopMenu(
      context,
      at: at,
      items: [
        MenuEntry('New folder…', icon: LucideIcons300.folderPlus, onTap: _newFolder),
        MenuEntry('Refresh', icon: LucideIcons300.refreshCw, onTap: pane.reload),
        MenuEntry('Show hidden files', icon: LucideIcons300.eye, checked: pane.showHidden, onTap: pane.toggleHidden),
      ],
    );
  }

  void _sourceMenu(BuildContext anchor) {
    final hosts = [...core.library.hosts]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    showPopMenuBelow(
      anchor,
      width: 240,
      items: [
        MenuEntry('This computer', icon: LucideIcons300.laptop, checked: pane.isLocal, onTap: pane.openLocal),
        if (hosts.isNotEmpty) MenuEntry.divider,
        for (final h in hosts)
          MenuEntry(
            h.label,
            icon: h.isFtp ? LucideIcons300.folderSync : LucideIcons300.server,
            checked: pane.hostId == h.id && !pane.isLocal,
            onTap: () => pane.openHost(h),
          ),
        if (pane.state != PaneState.picker) ...[
          MenuEntry.divider,
          MenuEntry(pane.isLocal ? 'Close' : 'Disconnect', icon: LucideIcons300.unplug, onTap: pane.disconnect),
        ],
      ],
    );
  }

  // ------------------------------------------------------------ keys

  void _reveal(int index) {
    if (index < 0 || !_scroll.hasClients) return;
    final top = index * _rowH, bottom = top + _rowH;
    final p = _scroll.position;
    if (top < p.pixels) {
      _scroll.jumpTo(top);
    } else if (bottom > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(bottom - p.viewportDimension);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !pane.isOpen) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final mod = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown && mod) {
      final picked = pane.picked;
      if (picked.length == 1) pane.open(picked.single);
    } else if (key == LogicalKeyboardKey.arrowUp && mod) {
      pane.up();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _reveal(pane.step(1, extend: keys.isShiftPressed));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _reveal(pane.step(-1, extend: keys.isShiftPressed));
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      final picked = pane.picked;
      if (picked.length == 1 && pane.opens(picked.single)) {
        pane.open(picked.single);
      } else if (picked.isNotEmpty) {
        _send(picked);
      }
    } else if (key == LogicalKeyboardKey.backspace && mod || key == LogicalKeyboardKey.delete) {
      _delete(pane.picked);
    } else if (key == LogicalKeyboardKey.backspace) {
      pane.up();
    } else if (key == LogicalKeyboardKey.keyA && mod) {
      pane.pickAll();
    } else if (key == LogicalKeyboardKey.keyR && mod) {
      pane.reload();
    } else if (key == LogicalKeyboardKey.f2) {
      final picked = pane.picked;
      if (picked.length == 1) _rename(picked.single);
    } else if (key == LogicalKeyboardKey.escape) {
      pane.clearPicked();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _rowDown(PointerDownEvent event, fs.FileEntry e) {
    _rowPointer = event.pointer;
    _focus.requestFocus();
    if (event.buttons & kSecondaryMouseButton != 0) {
      _rowMenu(event.position, e);
      return;
    }
    if (event.buttons & kPrimaryMouseButton == 0) return;
    final keys = HardwareKeyboard.instance;
    final toggle = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
    final again = _lastDown == e.path && event.timeStamp - _lastDownAt < const Duration(milliseconds: 350);
    _lastDown = e.path;
    _lastDownAt = event.timeStamp;
    if (again && !toggle && !keys.isShiftPressed) {
      _lastDown = null;
      // A double click opens a folder and copies a file to the other side.
      if (!pane.open(e)) _send([e]);
      return;
    }
    // A press on a row that is already picked keeps the others, so a group
    // can be dragged. The click that ends without a drag narrows it down.
    if (pane.selected.contains(e.path) && !toggle && !keys.isShiftPressed) {
      pane.cursor = e.path;
      return;
    }
    pane.pick(e, toggle: toggle, range: keys.isShiftPressed);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([pane, core.library, core.work]),
      builder: (context, _) {
        // Files dragged in from outside the app are copied into this folder.
        return DropTarget(
          enable: pane.isOpen && core.work.active == null && core.work.section == Section.files,
          onDragEntered: (_) => setState(() => _over = true),
          onDragExited: (_) => setState(() => _over = false),
          onDragDone: (drop) {
            setState(() => _over = false);
            core.files.receive(pane, [for (final file in drop.files) file.path]);
          },
          child: _body(t),
        );
      },
    );
  }

  Widget _body(Tokens t) {
    return DragTarget<FilePane>(
      onWillAcceptWithDetails: (d) {
        final ok = d.data != pane && pane.isOpen;
        if (ok != _over) setState(() => _over = ok);
        return ok;
      },
      onLeave: (_) => setState(() => _over = false),
      onAcceptWithDetails: (d) {
        setState(() => _over = false);
        core.files.send(d.data, d.data.picked);
      },
      builder: (context, _, _) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: t.cardRim, width: .5),
        ),
        // Drawn over the pane, so showing it moves nothing.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _over ? t.accent : t.accent.withValues(alpha: 0), width: 1.5),
        ),
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _onKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(t),
              const Hairline(),
              Expanded(
                child: Swap(
                  duration: Motion.medium,
                  curve: Motion.smooth,
                  child: switch (pane.state) {
                    PaneState.picker => _Picker(key: const ValueKey('picker'), pane: pane),
                    PaneState.connecting => _Waiting(key: const ValueKey('wait'), text: 'Connecting to ${pane.label}'),
                    PaneState.open => KeyedSubtree(key: const ValueKey('files'), child: _files(t)),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(Tokens t) {
    final open = pane.isOpen;
    final title = switch (pane.state) {
      PaneState.picker => 'Choose a place',
      _ => pane.label,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Column(
        children: [
          Row(
            children: [
              Builder(
                builder: (anchor) => Pressable(
                  onTap: () => _sourceMenu(anchor),
                  label: 'Where this side looks',
                  builder: (context, s) => AnimatedContainer(
                    duration: Motion.fast,
                    curve: Motion.smooth,
                    height: 28,
                    padding: const EdgeInsets.only(left: 8, right: 6),
                    decoration: BoxDecoration(color: s.pressed ? t.f3 : (s.hovered ? t.f2 : t.f1), borderRadius: BorderRadius.circular(7)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          pane.isLocal
                              ? LucideIcons300.laptop
                              : (pane.state == PaneState.picker
                                    ? LucideIcons300.hardDrive
                                    : (core.library.host(pane.hostId)?.isFtp ?? false ? LucideIcons300.folderSync : LucideIcons300.server)),
                          size: 14,
                          color: t.t2,
                        ),
                        const SizedBox(width: 7),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: Text(title, style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 5),
                        Icon(LucideIcons300.chevronsUpDown, size: 12, color: t.t3),
                      ],
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (open) ...[
                WIconButton(icon: LucideIcons300.arrowUp, label: 'Up one folder', size: 28, iconSize: 15, onTap: pane.up),
                WIconButton(icon: LucideIcons300.house, label: 'Home folder', size: 28, iconSize: 15, onTap: pane.goHome),
                WIconButton(icon: LucideIcons300.refreshCw, label: 'Refresh', size: 28, iconSize: 14, onTap: pane.reload),
                WIconButton(icon: LucideIcons300.folderPlus, label: 'New folder', size: 28, iconSize: 15, onTap: _newFolder),
                WIconButton(
                  icon: pane.showHidden ? LucideIcons300.eye : LucideIcons300.eyeOff,
                  label: pane.showHidden ? 'Hide hidden files' : 'Show hidden files',
                  size: 28,
                  iconSize: 15,
                  active: pane.showHidden,
                  onTap: pane.toggleHidden,
                ),
              ],
            ],
          ),
          if (open) ...[
            const SizedBox(height: 7),
            WField(
              controller: _path,
              focusNode: _pathFocus,
              hint: 'Path',
              height: 28,
              radius: 7,
              fontSize: 12,
              mono: true,
              padding: const EdgeInsets.only(left: 9, right: 4),
              onSubmitted: (text) {
                pane.go(text);
                _focus.requestFocus();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _files(Tokens t) {
    if (pane.error != null && pane.entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                pane.error!,
                style: t.small.copyWith(color: t.bad),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              WButton(label: 'Try again', height: 28, onTap: pane.reload),
            ],
          ),
        ),
      );
    }
    final entries = pane.entries;
    final count = entries.length;
    final picked = pane.selected.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ColumnTitles(pane: pane),
        const Hairline(),
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              // Rows hear a press first. What they did not take is a press
              // on the empty space around them.
              if (e.pointer == _rowPointer) return;
              _focus.requestFocus();
              if (e.buttons & kSecondaryMouseButton != 0) {
                _spaceMenu(e.position);
              } else {
                pane.clearPicked();
              }
            },
            child: entries.isEmpty
                ? SizedBox.expand(
                    child: Center(child: Text(pane.loading ? 'Loading' : 'This folder is empty', style: t.small)),
                  )
                : SizedBox.expand(
                    child: ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(5, 4, 5, 6),
                      itemExtent: _rowH,
                      itemCount: count,
                      itemBuilder: (context, i) {
                        final e = entries[i];
                        return _FileRow(
                          key: ValueKey(e.path),
                          pane: pane,
                          entry: e,
                          selected: pane.selected.contains(e.path),
                          onDown: (event) => _rowDown(event, e),
                          onUp: () {
                            // A plain click on one row of a picked group picks just that row.
                            final keys = HardwareKeyboard.instance;
                            final toggle = os.isMac ? keys.isMetaPressed : keys.isControlPressed;
                            if (!toggle && !keys.isShiftPressed && pane.selected.length > 1 && pane.selected.contains(e.path)) pane.pick(e);
                          },
                        );
                      },
                    ),
                  ),
          ),
        ),
        const Hairline(),
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 6, 13, 7),
          child: Row(
            children: [
              Text(picked > 0 ? '$picked of $count picked' : (count == 1 ? '1 item' : '$count items'), style: t.caption),
              const Spacer(),
              AnimatedOpacity(
                duration: Motion.fast,
                curve: Motion.smooth,
                opacity: pane.loading ? 1 : 0,
                child: SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.4, color: t.t3)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColumnTitles extends StatelessWidget {
  const _ColumnTitles({required this.pane});
  final FilePane pane;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget title(String text, SortBy by, {double? width, bool right = false}) {
      final on = pane.sortBy == by;
      final child = Pressable(
        onTap: () => pane.sort(by),
        radius: 5,
        builder: (context, s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Text(text, style: t.caption.copyWith(color: on || s.hovered ? t.t2 : t.t3)),
              const SizedBox(width: 3),
              AnimatedOpacity(
                duration: Motion.fast,
                curve: Motion.smooth,
                opacity: on ? 1 : 0,
                child: AnimatedRotation(
                  duration: Motion.fast,
                  curve: Motion.smooth,
                  turns: pane.ascending ? 0 : .5,
                  child: Icon(LucideIcons300.chevronUp, size: 11, color: t.t3),
                ),
              ),
            ],
          ),
        ),
      );
      return width == null ? Expanded(child: child) : SizedBox(width: width, child: child);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(13 + 23, 0, 13, 0),
      child: Row(children: [title('Name', SortBy.name), title('Modified', SortBy.modified, width: 118), title('Size', SortBy.size, width: 70, right: true)]),
    );
  }
}

class _FileRow extends StatefulWidget {
  const _FileRow({super.key, required this.pane, required this.entry, required this.selected, required this.onDown, required this.onUp});
  final FilePane pane;
  final fs.FileEntry entry;
  final bool selected;
  final void Function(PointerDownEvent) onDown;
  final VoidCallback onUp;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final e = widget.entry;
    final on = widget.selected;
    final hidden = e.name.startsWith('.');
    final row = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerDown: widget.onDown,
        onPointerUp: (_) => widget.onUp(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          curve: Motion.smooth,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: on ? t.accent.withValues(alpha: t.dark ? .26 : .16) : (_hover ? t.f1 : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Icon(_iconFor(e), size: 15, color: e.isDir ? t.accentText : t.t2),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  e.name,
                  style: t.body.copyWith(fontSize: 12.5 * t.uiScale, height: 1.2, color: hidden ? t.t2 : t.tx),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(
                width: 118,
                child: Text(modifiedText(e.modifiedAt), style: t.caption, maxLines: 1, overflow: TextOverflow.clip, softWrap: false),
              ),
              SizedBox(
                width: 70,
                child: Text(e.isDir ? '' : sizeText(e.size), style: t.caption, textAlign: TextAlign.right, maxLines: 1),
              ),
            ],
          ),
        ),
      ),
    );
    return Draggable<FilePane>(
      data: widget.pane,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => widget.pane.include(e),
      feedback: _DragChip(pane: widget.pane, entry: e),
      child: row,
    );
  }
}

/// What follows the pointer while files are dragged.
class _DragChip extends StatelessWidget {
  const _DragChip({required this.pane, required this.entry});
  final FilePane pane;
  final fs.FileEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final count = pane.selected.contains(entry.path) ? pane.selected.length : 1;
    return Transform.translate(
      offset: const Offset(12, 10),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 6, 11, 6),
          decoration: BoxDecoration(
            color: t.pop,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: t.popRim, width: .5),
            boxShadow: t.popShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(count > 1 ? LucideIcons300.files : _iconFor(entry), size: 14, color: t.t2),
              const SizedBox(width: 7),
              Text(count > 1 ? '$count items' : entry.name, style: t.label),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown before a side looks anywhere: this computer, or a host.
class _Picker extends StatefulWidget {
  const _Picker({super.key, required this.pane});
  final FilePane pane;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final pane = widget.pane;
    final q = _search.text.trim().toLowerCase();
    final all = [...core.library.hosts]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    bool matches(data.HostDto h) =>
        q.isEmpty || h.label.toLowerCase().contains(q) || h.address.toLowerCase().contains(q) || h.tags.any((tag) => tag.toLowerCase().contains(q));
    final hosts = all.where(matches).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
      children: [
        if (pane.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(pane.error!, style: t.small.copyWith(color: t.bad)),
          ),
        if (all.length > 6) ...[
          WField(
            controller: _search,
            hint: 'Search hosts',
            height: 30,
            radius: 8,
            leading: Icon(LucideIcons300.search, size: 14, color: t.t3),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
        ],
        _PlaceRow(icon: LucideIcons300.laptop, title: 'This computer', text: 'Files on this computer', onTap: pane.openLocal),
        for (final h in hosts)
          _PlaceRow(
            key: ValueKey(h.id),
            icon: LucideIcons300.server,
            host: h,
            title: h.label,
            text: '${core.library.userOf(h) ?? ''}${core.library.userOf(h) == null ? '' : '@'}${h.address}',
            onTap: () => pane.openHost(h),
          ),
        if (all.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
            child: Text('Add a host on the Hosts page to see its files here.', style: t.small),
          ),
      ],
    );
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({super.key, required this.icon, required this.title, required this.text, required this.onTap, this.host});
  final IconData icon;

  /// Shows this host's logo in place of [icon].
  final data.HostDto? host;
  final String title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 9,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.smooth,
        padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
        decoration: BoxDecoration(color: s.pressed ? t.f2 : (s.hovered ? t.f1 : Colors.transparent), borderRadius: BorderRadius.circular(9)),
        child: Row(
          children: [
            host == null ? GlyphTile(icon: icon, size: 30, iconSize: 15) : HostTile(host!, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: t.body.copyWith(fontWeight: FontWeight.w500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(text, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            AnimatedOpacity(
              duration: Motion.fast,
              curve: Motion.smooth,
              opacity: s.hovered ? 1 : 0,
              child: Icon(LucideIcons300.chevronRight, size: 14, color: t.t3),
            ),
          ],
        ),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.6, color: t.t2)),
          const SizedBox(height: 12),
          ShimmerText(text, style: t.small),
        ],
      ),
    );
  }
}

/// What is being copied, under the two sides. Hidden when there is nothing.
class _Transfers extends StatelessWidget {
  const _Transfers(this.files);
  final FilesModel files;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: files,
      builder: (context, _) {
        final list = files.transfers;
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: Alignment.topCenter,
          child: list.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: WCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(13, 7, 7, 5),
                          child: Row(
                            children: [
                              Text('Copies', style: t.captionStrong.copyWith(color: t.t2)),
                              const Spacer(),
                              if (list.any((x) => !x.running)) WButton(label: 'Clear', height: 22, onTap: files.clearFinished),
                            ],
                          ),
                        ),
                        const Hairline(),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 112),
                          child: ListView.builder(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: list.length,
                            itemBuilder: (context, i) => _TransferRow(list[i]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow(this.job);
  final Transfer job;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (Widget mark, String text, Color color) = job.running
        ? (SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.4, color: t.t2)), 'Copying', t.t2)
        : job.error != null
        ? (Icon(LucideIcons300.circleAlert, size: 13, color: t.bad), job.error!, t.bad)
        : (Icon(LucideIcons300.check, size: 13, color: t.ok), job.files == 1 ? 'Done' : 'Done · ${job.files} files', t.t2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 4, 13, 4),
      child: Row(
        children: [
          SizedBox(width: 16, child: Center(child: mark)),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              job.name,
              style: t.body.copyWith(fontSize: 12.5 * t.uiScale),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 10),
          // Where it goes: the side and the folder there.
          Expanded(
            child: Text('${job.from}  →  ${job.to}: ${job.dir}', style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              text,
              style: t.caption.copyWith(color: color),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for one file name.
class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.title, required this.action, required this.hint, required this.onDone, this.initial = ''});
  final String title, action, hint, initial;

  /// Returns what went wrong, or null when it worked.
  final Future<String?> Function(String name) onDone;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> with SheetWork {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    // Picks the name without its ending, the part people change.
    final dot = widget.initial.lastIndexOf('.');
    _name.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : widget.initial.length);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    final name = _name.text.trim();
    if (!_validName(name)) throw StateError('Type a name without slashes.');
    final failed = await widget.onDone(name);
    if (failed != null) throw StateError(failed);
  });

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.title,
    action: widget.action,
    onAction: _go,
    busy: busy,
    error: error,
    children: [formField(_name, hint: widget.hint, autofocus: true, onSubmitted: (_) => _go())],
  );
}
