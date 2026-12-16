import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../src/rust/api/files.dart' as fs;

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

/// How long, like `12 s`, `3 min` or `1 h 5 min`.
String durationText(int seconds) {
  if (seconds < 60) return '$seconds s';
  if (seconds < 3600) return '${(seconds / 60).ceil()} min';
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

IconData iconFor(fs.FileEntry e) {
  if (e.isSymlink) return e.isDir ? LucideIcons300.folderSymlink : LucideIcons300.fileSymlink;
  if (e.isDir) return LucideIcons300.folder;
  return iconForName(e.name);
}

IconData iconForName(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'svg' || 'heic' || 'ico' => LucideIcons300.fileImage,
    'zip' || 'gz' || 'tgz' || 'bz2' || 'xz' || 'tar' || '7z' || 'rar' => LucideIcons300.fileArchive,
    'mp3' || 'wav' || 'flac' || 'm4a' || 'ogg' => LucideIcons300.fileMusic,
    'mp4' || 'mov' || 'mkv' || 'webm' || 'avi' => LucideIcons300.fileVideo,
    'rs' || 'dart' || 'js' || 'ts' || 'tsx' || 'jsx' || 'py' || 'go' || 'c' || 'h' || 'cpp' || 'java' || 'kt' || 'swift' || 'rb' || 'php' || 'html' || 'css' =>
      LucideIcons300.fileCode,
    'json' || 'yaml' || 'yml' || 'toml' || 'xml' || 'ini' || 'conf' || 'env' => LucideIcons300.fileBraces,
    'sh' || 'bash' || 'zsh' || 'fish' => LucideIcons300.fileTerminal,
    'md' || 'txt' || 'log' || 'pdf' || 'doc' || 'docx' => LucideIcons300.fileText,
    'key' || 'pem' || 'pub' || 'crt' => LucideIcons300.fileKey,
    _ => LucideIcons300.file,
  };
}
