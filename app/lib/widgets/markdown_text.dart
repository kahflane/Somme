import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/tokens.dart';
import 'picture.dart';

/// Pictures in comments come only from GitHub's own hosts, so reading a
/// comment tells no other site that it was read.
bool _githubPicture(Uri uri) {
  if (uri.scheme != 'https') return false;
  final host = uri.host;
  return host == 'github.com' || host.endsWith('.githubusercontent.com') || host.endsWith('.github.com');
}

void _openLink(String? href) {
  final uri = href == null ? null : Uri.tryParse(href);
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) launchUrl(uri);
}

/// Markdown as GitHub shows it, in comments and in files.
class MarkdownText extends StatelessWidget {
  const MarkdownText(this.text, {super.key, this.center = false, this.picture, this.size = 12.5});
  final String text;

  /// How big the plain words are.
  final double size;

  /// Whether the text sits in the middle, as some READMEs ask.
  final bool center;

  /// Draws a picture. Without it only pictures kept by GitHub are shown.
  final Widget Function(Uri uri, String? alt)? picture;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final body = t.body.copyWith(fontSize: size * t.uiScale, height: 1.5);
    final code = t.code.copyWith(fontSize: (size - 1) * t.uiScale, height: 1.45, backgroundColor: t.f2);
    TextStyle head(double by) => t.body.copyWith(fontSize: (size + by) * t.uiScale, fontWeight: FontWeight.w600, height: 1.3);
    final align = center ? WrapAlignment.center : WrapAlignment.start;
    return MarkdownBody(
      data: text,
      softLineBreak: true,
      fitContent: !center,
      onTapLink: (_, href, _) => _openLink(href),
      imageBuilder: (uri, _, alt) {
        if (picture case final draw?) return draw(uri, alt);
        if (!_githubPicture(uri)) {
          return Text(alt != null && alt.isNotEmpty ? '[picture: $alt]' : '[picture]', style: t.small);
        }
        return WebPicture(uri, alt: alt != null && alt.isNotEmpty ? alt : '[picture]');
      },
      styleSheet: MarkdownStyleSheet(
        textAlign: align,
        h1Align: align,
        h2Align: align,
        h3Align: align,
        h4Align: align,
        h5Align: align,
        h6Align: align,
        p: body,
        a: body.copyWith(color: t.accentText),
        code: code,
        h1: head(4.5),
        h2: head(3),
        h3: head(1.5),
        h4: head(.5),
        h5: head(0),
        h6: head(0),
        em: const TextStyle(fontStyle: FontStyle.italic),
        strong: const TextStyle(fontWeight: FontWeight.w600),
        del: const TextStyle(decoration: TextDecoration.lineThrough),
        blockquote: body.copyWith(color: t.t2),
        listBullet: body.copyWith(color: t.t2),
        tableHead: body.copyWith(fontWeight: FontWeight.w600),
        tableBody: body,
        checkbox: body.copyWith(color: t.accentText),
        blockSpacing: 9,
        listIndent: 20,
        blockquotePadding: const EdgeInsets.only(left: 11, top: 2, bottom: 2),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: t.line2, width: 3)),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(7)),
        tableBorder: TableBorder.all(color: t.line, width: .5),
        tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: t.line)),
        ),
      ),
    );
  }
}
