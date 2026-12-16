import 'package:flutter/material.dart';

import '../../src/rust/api/files.dart' as fs;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import 'file_text.dart';
import 'files_model.dart';

/// What to do with a file that is there already.
enum Conflict { replace, replaceIfNewer, keepBoth, skip }

/// Asks what to do about [name], which [where] has already. The second value
/// is whether the answer counts for the rest of the files sent with it.
Future<(Conflict, bool)> askConflict(
  BuildContext context, {
  required String name,
  required String where,
  required Transfer mine,
  required fs.FileEntry theirs,
  required bool more,
}) async {
  var all = false;
  final answer = await showSheet<Conflict>(
    context,
    width: 440,
    builder: (context) {
      final t = context.tk;
      Widget side(String title, int size, int? modified) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.captionStrong.copyWith(color: t.t2)),
            const SizedBox(height: 2),
            Text(sizeText(size), style: t.small),
            Text(modified == null ? 'Date not known' : modifiedText(modified), style: t.small),
          ],
        ),
      );
      return StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('“$name” is already in this folder', style: t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 5),
              Text('On ${where == 'This computer' ? 'this computer' : where}. Replace it with the one you are copying?', style: t.small.copyWith(height: 1.45)),
              const SizedBox(height: 12),
              Row(children: [side('Copying', mine.size, mine.modifiedAt), const SizedBox(width: 12), side('There now', theirs.size, theirs.modifiedAt)]),
              if (more) ...[
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: WCheck(value: all, label: 'Do the same for the rest', onChanged: (v) => setState(() => all = v)),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  WButton(label: 'Skip', height: 28, onTap: () => Navigator.of(context).pop(Conflict.skip)),
                  const Spacer(),
                  WButton(label: 'Keep Both', height: 28, onTap: () => Navigator.of(context).pop(Conflict.keepBoth)),
                  const SizedBox(width: 8),
                  WButton(label: 'Replace if Newer', height: 28, onTap: () => Navigator.of(context).pop(Conflict.replaceIfNewer)),
                  const SizedBox(width: 8),
                  WButton(label: 'Replace', height: 28, primary: true, onTap: () => Navigator.of(context).pop(Conflict.replace)),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return (answer ?? Conflict.skip, answer != null && all);
}
