/// How a note's text reads. It is plain text with a few marks:
///
/// - `- [ ] task` and `- [x] task` are a checklist.
/// - A line in backticks, `` `uptime` ``, or starting `$ `, is a command
///   with a Run button.
/// - Lines between ``` fences are kept as they are, in a fixed-width font.
///   One such line alone is a command too. Lines between ~~~ fences, as
///   text from a terminal is kept, are never a command.
/// - `- `, `* ` and `• ` start a bullet.
library;

enum NoteBlockKind { text, bullet, check, command, code, gap }

class NoteBlock {
  const NoteBlock(this.kind, this.text, {this.done = false, this.line = -1});
  final NoteBlockKind kind;
  final String text;

  /// For a checklist line: ticked.
  final bool done;

  /// For a checklist line: its line in the note, to tick it.
  final int line;

  @override
  bool operator ==(Object other) => other is NoteBlock && other.kind == kind && other.text == text && other.done == done && other.line == line;

  @override
  int get hashCode => Object.hash(kind, text, done, line);

  @override
  String toString() => 'NoteBlock($kind, "$text"${kind == NoteBlockKind.check ? ', done: $done, line: $line' : ''})';
}

final _check = RegExp(r'^\s*[-*] \[( |x|X)\]\s?(.*)$');
final _bullet = RegExp(r'^\s*[-*•] (.*)$');
final _ticked = RegExp(r'^(\s*[-*] \[)( |x|X)(\].*)$');

/// The note's text, in the blocks it is drawn as.
List<NoteBlock> parseNote(String body) {
  final lines = body.replaceAll('\r\n', '\n').split('\n');
  final blocks = <NoteBlock>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    final open = _fenceOf(trimmed);
    if (open != null) {
      // Shut only by the same mark, at least as long, alone on its line.
      final (mark, length) = open;
      final inside = <String>[];
      var j = i + 1;
      while (j < lines.length && !_shuts(lines[j].trim(), mark, length)) {
        inside.add(lines[j]);
        j++;
      }
      // Lines kept as they are, or one command.
      final kept = inside.where((l) => l.trim().isNotEmpty).toList();
      if (kept.length == 1 && mark == '`') {
        blocks.add(NoteBlock(NoteBlockKind.command, kept.single.trim()));
      } else if (kept.isNotEmpty) {
        blocks.add(NoteBlock(NoteBlockKind.code, _trimBlock(inside)));
      }
      i = j;
      continue;
    }
    if (trimmed.isEmpty) {
      if (blocks.isNotEmpty && blocks.last.kind != NoteBlockKind.gap) blocks.add(const NoteBlock(NoteBlockKind.gap, ''));
      continue;
    }
    final check = _check.firstMatch(line);
    if (check != null) {
      blocks.add(NoteBlock(NoteBlockKind.check, check.group(2)!.trim(), done: check.group(1) != ' ', line: i));
      continue;
    }
    if (trimmed.length > 2 && trimmed.startsWith('`') && trimmed.endsWith('`') && !trimmed.substring(1, trimmed.length - 1).contains('`')) {
      blocks.add(NoteBlock(NoteBlockKind.command, trimmed.substring(1, trimmed.length - 1).trim()));
      continue;
    }
    if (trimmed.startsWith(r'$ ') && trimmed.length > 2) {
      blocks.add(NoteBlock(NoteBlockKind.command, trimmed.substring(2).trim()));
      continue;
    }
    final bullet = _bullet.firstMatch(line);
    if (bullet != null) {
      blocks.add(NoteBlock(NoteBlockKind.bullet, bullet.group(1)!.trim()));
      continue;
    }
    blocks.add(NoteBlock(NoteBlockKind.text, trimmed));
  }
  while (blocks.isNotEmpty && blocks.last.kind == NoteBlockKind.gap) {
    blocks.removeLast();
  }
  return blocks;
}

/// The fence a line opens with: its mark and how many, or null.
(String, int)? _fenceOf(String trimmed) {
  for (final mark in const ['`', '~']) {
    final run = _run(trimmed, mark);
    if (run >= 3) return (mark, run);
  }
  return null;
}

/// How many [mark]s [text] starts with.
int _run(String text, String mark) {
  var n = 0;
  while (n < text.length && text[n] == mark) {
    n++;
  }
  return n;
}

bool _shuts(String trimmed, String mark, int length) => _run(trimmed, mark) >= length && trimmed.replaceAll(mark, '').trim().isEmpty;

/// Lines of a fenced block without the blank ones at either end.
String _trimBlock(List<String> lines) {
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  return lines.sublist(start, end).join('\n');
}

/// The note's text with the checklist item on [line] ticked or unticked.
String toggleCheck(String body, int line) {
  final lines = body.split('\n');
  if (line < 0 || line >= lines.length) return body;
  final m = _ticked.firstMatch(lines[line]);
  if (m == null) return body;
  lines[line] = '${m.group(1)}${m.group(2) == ' ' ? 'x' : ' '}${m.group(3)}';
  return lines.join('\n');
}

/// How many checklist items are ticked, and how many there are.
(int done, int all) checkCount(String body) {
  var done = 0;
  var all = 0;
  for (final b in parseNote(body)) {
    if (b.kind != NoteBlockKind.check) continue;
    all++;
    if (b.done) done++;
  }
  return (done, all);
}

/// [text] added to the end of a note's text as a block kept as it is,
/// never run: what a terminal printed is not a command. Its ~ fence is
/// longer than any run of ~ the text starts a line with, so nothing in it
/// can shut the block early.
String withQuote(String body, String text) {
  final quote = text.trimRight();
  if (quote.isEmpty) return body;
  var longest = 2;
  for (final line in quote.split('\n')) {
    final run = _run(line.trim(), '~');
    if (run > longest) longest = run;
  }
  final fence = '~' * (longest + 1);
  final block = '$fence\n$quote\n$fence';
  final head = body.trimRight();
  return head.isEmpty ? block : '$head\n\n$block';
}

/// A folder written from the home folder, like `~/work/app`, so a note
/// shows in the same folder on each computer.
String homeFolder(String path, String? home) {
  var p = path.trim();
  // macOS shows some folders under /private as well.
  if (p.startsWith('/private/var/') || p.startsWith('/private/tmp/')) p = p.substring('/private'.length);
  if (p.length > 1) p = p.replaceFirst(RegExp(r'[/\\]+$'), '');
  if (home != null && home.isNotEmpty) {
    final h = home.replaceFirst(RegExp(r'[/\\]+$'), '');
    if (p == h) return '~';
    if (p.startsWith('$h/') || p.startsWith('$h\\')) return '~${p.substring(h.length)}';
  }
  return p;
}

/// Whether [folder] is a note's folder or inside it. Both are written as
/// [homeFolder] writes them.
bool inFolder(String folder, String noteFolder) {
  if (noteFolder.isEmpty) return false;
  if (folder == noteFolder) return true;
  final base = noteFolder.endsWith('/') || noteFolder.endsWith('\\') ? noteFolder : '$noteFolder/';
  return folder.startsWith(base) || folder.startsWith(base.replaceAll('/', '\\'));
}

/// The first words of a note, for where only a line fits.
String noteLine(String title, String body) {
  if (title.trim().isNotEmpty) return title.trim();
  for (final b in parseNote(body)) {
    if (b.text.isNotEmpty) return b.text.split('\n').first;
  }
  return 'Note';
}
