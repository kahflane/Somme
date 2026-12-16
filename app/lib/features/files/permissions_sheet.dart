import 'package:flutter/material.dart';

import '../../src/rust/api/files.dart' as fs;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../library/common.dart';
import 'files_model.dart';

/// Sets the permissions of the picked files, as FileZilla's File
/// permissions box does: boxes for each who and what, and the number.
class PermissionsSheet extends StatefulWidget {
  const PermissionsSheet({super.key, required this.pane, required this.entries});
  final FilePane pane;
  final List<fs.FileEntry> entries;

  @override
  State<PermissionsSheet> createState() => _PermissionsSheetState();
}

class _PermissionsSheetState extends State<PermissionsSheet> with SheetWork {
  /// Bits nobody knows yet, when the picked files differ.
  int _mode = 0, _mixed = 0;
  bool _recursive = false;
  final _number = TextEditingController();

  @override
  void initState() {
    super.initState();
    final modes = [for (final e in widget.entries) modeOf(e.permissions)];
    final known = modes.whereType<int>().toList();
    if (known.isEmpty) {
      _mode = widget.entries.every((e) => e.isDir) ? 0x1ed : 0x1a4;
    } else {
      _mode = known.first;
      for (final m in known.skip(1)) {
        _mixed |= m ^ _mode;
      }
      _mode &= ~_mixed;
    }
    _number.text = _mixed == 0 ? _mode.toRadixString(8).padLeft(3, '0') : '';
  }

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _flip(int bit, bool on) => setState(() {
    _mixed &= ~bit;
    _mode = on ? _mode | bit : _mode & ~bit;
    _number.text = _mixed == 0 ? _mode.toRadixString(8).padLeft(3, '0') : '';
  });

  void _typed(String text) {
    final value = int.tryParse(text.trim(), radix: 8);
    if (value == null || text.trim().length > 4) return;
    setState(() {
      _mode = value & 0x1ff;
      _mixed = 0;
    });
  }

  void _go() => run(() async {
    if (_mixed != 0) throw StateError('Pick on or off for every box first, or type the number.');
    final failed = await widget.pane.chmod(widget.entries, _mode, recursive: _recursive);
    if (failed != null) throw StateError(failed);
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final entries = widget.entries;
    final folders = entries.any((e) => e.isDir && !e.isSymlink);
    Widget group(String who, int shift) {
      Widget box(String what, int bit) {
        final b = bit << shift;
        return Padding(
          padding: const EdgeInsets.only(right: 16),
          child: WCheck(value: _mode & b != 0, mixed: _mixed & b != 0, label: what, onChanged: (v) => _flip(b, v)),
        );
      }

      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            SizedBox(width: 62, child: Text(who, style: t.small.copyWith(color: t.t2))),
            box('Read', 4),
            box('Write', 2),
            box('Run', 1),
          ],
        ),
      );
    }

    return SheetBody(
      title: entries.length == 1 ? 'Permissions of “${entries.single.name}”' : 'Permissions of ${entries.length} items',
      text: 'Who may read, change and run it. Folders need Run to be opened.',
      action: 'Change',
      onAction: _go,
      busy: busy,
      error: error,
      children: [
        group('Owner', 6),
        group('Group', 3),
        group('Everyone', 0),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(width: 62, child: Text('Number', style: t.small.copyWith(color: t.t2))),
            SizedBox(
              width: 80,
              child: WField(controller: _number, hint: 'mixed', height: 28, radius: 7, mono: true, padding: const EdgeInsets.symmetric(horizontal: 9), onChanged: _typed),
            ),
          ],
        ),
        if (folders) ...[
          const SizedBox(height: 14),
          WCheck(value: _recursive, label: 'Also everything inside the folders', onChanged: (v) => setState(() => _recursive = v)),
        ],
        if (entries.length == 1 && entries.single.owner != null) ...[
          const SizedBox(height: 12),
          Text('Owner and group: ${entries.single.owner}', style: t.caption),
        ],
      ],
    );
  }
}

/// Opens the permissions sheet for [entries] of [pane].
Future<void> showPermissions(BuildContext context, FilePane pane, List<fs.FileEntry> entries) async {
  if (entries.isEmpty) return;
  await showSheet<void>(context, width: 400, builder: (_) => PermissionsSheet(pane: pane, entries: entries));
}
