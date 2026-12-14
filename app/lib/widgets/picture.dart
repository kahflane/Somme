import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../src/rust/api/editor.dart' as ed;
import '../theme/tokens.dart';

final Map<Uri, Future<Uint8List?>> _pictures = {};

/// Stands in for the web in a test, which asks nothing outside.
@visibleForTesting
Future<Uint8List?> Function(Uri uri)? pictureSource;

/// The core fetches it. Any document can name a picture, so the core asks
/// only secure addresses on the open internet, never this computer or the
/// local network, and reads only so much.
Future<Uint8List?> _fetch(Uri uri) async {
  if (pictureSource case final source?) return source(uri);
  if (uri.scheme != 'https') return null;
  try {
    return await ed.editorWebPicture(url: '$uri');
  } on Object {
    return null;
  }
}

/// A picture's bytes from the web, over a secure line only. Asked once, then
/// kept. Null when it can't be read.
Future<Uint8List?> fetchPicture(Uri uri) {
  // Kept up to 300 pictures, or about 150 MB of them.
  if (_pictures.length > 300 || _pictureBytes > 150 << 20) {
    _pictures.clear();
    _pictureBytes = 0;
  }
  return _pictures[uri] ??= _fetch(uri).then((bytes) {
    _pictureBytes += bytes?.length ?? 0;
    return bytes;
  });
}

int _pictureBytes = 0;

/// Whether bytes are a picture drawn with lines and shapes (SVG).
bool looksDrawn(Uint8List bytes) {
  final start = String.fromCharCodes(bytes.take(512)).trimLeft().toLowerCase();
  return start.startsWith('<svg') || start.startsWith('<?xml') || start.startsWith('<!doctype svg') || start.contains('<svg');
}

/// A picture whose bytes come later, drawn or bitmap. It shows its words
/// when it can't be read.
class BytesPicture extends StatelessWidget {
  const BytesPicture(this.bytes, {super.key, this.alt, this.drawn, this.maxHeight = 420});
  final Future<Uint8List?> bytes;
  final String? alt;

  /// Whether it is an SVG. Null finds out from the bytes.
  final bool? drawn;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final words = Text(alt != null && alt!.isNotEmpty ? alt! : '', style: t.small);
    return FutureBuilder(
      future: bytes,
      builder: (context, read) {
        final found = read.data;
        if (found == null) return read.connectionState == ConnectionState.done ? words : const SizedBox(width: 20, height: 20);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: drawn ?? looksDrawn(found)
              ? SvgPicture.memory(found, fit: BoxFit.contain, placeholderBuilder: (_) => words, errorBuilder: (_, _, _) => words)
              : Image.memory(found, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => words),
        );
      },
    );
  }
}

/// A picture from the web.
class WebPicture extends StatelessWidget {
  const WebPicture(this.uri, {super.key, this.alt});
  final Uri uri;
  final String? alt;

  @override
  Widget build(BuildContext context) => BytesPicture(fetchPicture(uri), alt: alt);
}
