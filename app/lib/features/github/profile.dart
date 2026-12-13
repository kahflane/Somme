import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../src/rust/api/github.dart' as gh;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/picture.dart';
import '../../widgets/pressable.dart';
import 'github_widgets.dart';

/// How long a profile is kept before GitHub is asked again.
const _keep = Duration(minutes: 10);

final Map<String, (gh.GhProfile, DateTime)> _profiles = {};

/// One top-level piece of a README, and whether GitHub centers it.
class ReadmeBlock {
  const ReadmeBlock(this.text, {this.center = false});
  final String text;
  final bool center;
}

final _centered = RegExp(r'''<(div|p|h[1-6])\b[^>]*\balign\s*=\s*["']?center["']?[^>]*>([\s\S]*?)</\1\s*>''', caseSensitive: false);

/// The README's blocks. Profile READMEs center things with
/// `<div align="center">`, often with Markdown between the tags.
List<ReadmeBlock> readmeBlocks(String text) {
  final out = <ReadmeBlock>[];
  void add(String part, bool center) {
    final plain = htmlToMarkdown(part).trim();
    if (plain.isNotEmpty) out.add(ReadmeBlock(plain, center: center));
  }

  var at = 0;
  for (final match in _centered.allMatches(text)) {
    add(text.substring(at, match.start), false);
    final tag = match.group(1)!.toLowerCase();
    final inside = match.group(2)!;
    // A centered heading is still a heading.
    add(tag.startsWith('h') ? '${'#' * int.parse(tag.substring(1))} ${inside.trim()}' : inside, true);
    at = match.end;
  }
  add(text.substring(at), false);
  return out;
}

String? _attr(String tag, String name) =>
    RegExp('\\b$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))', caseSensitive: false).firstMatch(tag)?.groups([1, 2, 3]).whereType<String>().firstOrNull;

/// Turns the HTML that READMEs mix into their Markdown into Markdown, as
/// far as it has a like: pictures, links, headings, bold and line breaks.
/// Other tags go, and what is between them stays.
String htmlToMarkdown(String text) {
  // Code is left as it is.
  final parts = text.split('```');
  for (var i = 0; i < parts.length; i += 2) {
    var part = parts[i];
    part = part.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    part = part.replaceAllMapped(RegExp(r'<img\b[^>]*>', caseSensitive: false), (m) {
      final src = _attr(m[0]!, 'src');
      if (src == null || src.isEmpty) return '';
      final alt = (_attr(m[0]!, 'alt') ?? '').replaceAll(RegExp(r'[\[\]]'), '');
      return '![$alt]($src)';
    });
    part = part.replaceAll(RegExp(r'<source\b[^>]*>', caseSensitive: false), '');
    part = part.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '  \n');
    part = part.replaceAllMapped(
      RegExp(r'<h([1-6])\b[^>]*>([\s\S]*?)</h\1\s*>', caseSensitive: false),
      (m) => '\n\n${'#' * int.parse(m[1]!)} ${m[2]!.trim()}\n\n',
    );
    part = part.replaceAllMapped(RegExp(r'<a\b[^>]*>([\s\S]*?)</a\s*>', caseSensitive: false), (m) {
      final href = _attr(m[0]!.substring(0, m[0]!.indexOf('>') + 1), 'href');
      final inner = m[1]!.trim();
      return href == null || href.isEmpty || inner.isEmpty ? inner : '[$inner]($href)';
    });
    part = part.replaceAllMapped(RegExp(r'<(b|strong)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) => '**${m[2]!.trim()}**');
    part = part.replaceAllMapped(RegExp(r'<(i|em)\b[^>]*>([\s\S]*?)</\1\s*>', caseSensitive: false), (m) => '*${m[2]!.trim()}*');
    part = part.replaceAllMapped(RegExp(r'<code\b[^>]*>([\s\S]*?)</code\s*>', caseSensitive: false), (m) => '`${m[1]}`');
    // Tags that start a new block leave a gap, the others leave nothing.
    part = part.replaceAll(RegExp(r'</?(div|p|picture|details|summary|table|tr|ul|ol|li|section|center)\b[^>]*>', caseSensitive: false), '\n\n');
    part = part.replaceAll(RegExp(r'</?[a-zA-Z][a-zA-Z0-9-]*\b[^>]*>'), '');
    parts[i] = part.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }
  return parts.join('```');
}

/// Where a picture of `login`'s README comes from. GitHub shows pictures
/// from the web and from the repository, and never `data:` ones.
Uri? readmePicture(String url, String login) {
  final lower = url.toLowerCase();
  if (lower.startsWith('https://')) return Uri.tryParse(url);
  // These go over a secure line or not at all.
  if (lower.startsWith('http://')) return Uri.tryParse('https://${url.substring(7)}');
  if (url.contains(':') || url.startsWith('//') || url.startsWith(r'\')) return null;
  final path = url.replaceFirst(RegExp(r'^(\./)+'), '').replaceFirst(RegExp(r'^/+'), '');
  return Uri.tryParse('https://raw.githubusercontent.com/$login/$login/HEAD/$path');
}

/// A link a user put on their profile, which may leave out `https://`.
Uri? webLink(String link) {
  link = link.trim();
  final lower = link.toLowerCase();
  if (lower.startsWith('https://') || lower.startsWith('http://')) return Uri.tryParse(link);
  if (link.isNotEmpty && !link.contains(':')) return Uri.tryParse('https://$link');
  return null;
}

/// The profile's picture, big. Only GitHub's picture host is asked.
class _Face extends StatelessWidget {
  const _Face(this.url);
  final String? url;

  static const double _size = 132;

  @override
  Widget build(BuildContext context) {
    final small = GhAvatar(url, size: _size);
    final from = Uri.tryParse(url ?? '');
    if (from == null || from.scheme != 'https' || from.host != 'avatars.githubusercontent.com') return small;
    final big = from.replace(queryParameters: {...from.queryParameters, 's': '464'});
    return FutureBuilder(
      future: fetchPicture(big),
      builder: (context, read) {
        final bytes = read.data;
        if (bytes == null) return small;
        return ClipOval(
          child: Image.memory(bytes, width: _size, height: _size, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => small),
        );
      },
    );
  }
}

/// Shows `login`'s GitHub profile over the window.
Future<void> showProfile(BuildContext context, String login) {
  final width = (MediaQuery.sizeOf(context).width - 64).clamp(360.0, 920.0);
  return showSheet<void>(
    context,
    width: width,
    builder: (_) => ProfileView(login: login),
  );
}

class ProfileView extends StatefulWidget {
  const ProfileView({super.key, required this.login});
  final String login;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  gh.GhProfile? _profile;
  String? _error;

  String get _page => 'https://github.com/${widget.login}';

  @override
  void initState() {
    super.initState();
    final kept = _profiles[widget.login];
    _profile = kept?.$1;
    if (kept == null || DateTime.now().difference(kept.$2) > _keep) _load();
  }

  Future<void> _load() async {
    try {
      final found = await gh.githubProfile(login: widget.login);
      _profiles[widget.login] = (found, DateTime.now());
      if (mounted) setState(() => _profile = found);
    } on Object catch (e) {
      // Say, too many asks this hour: what GitHub sent before beats nothing.
      if (mounted && _profile == null) setState(() => _error = sayError(e));
    }
  }

  void _account() {
    Navigator.of(context).pop();
    core.work.go(Section.settings);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final profile = _profile;
    if (profile == null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error case final error?) ...[
              ErrorLine(error),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  WButton(label: 'Somme account and sync', onTap: _account),
                  const SizedBox(width: 8),
                  WButton(label: 'Open on GitHub', onTap: () => launchUrl(Uri.parse(_page))),
                ],
              ),
            ] else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Busy(),
                  const SizedBox(width: 9),
                  Text('Loading ${widget.login}…', style: t.small),
                ],
              ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 640;
        final details = _details(t, profile);
        final readme = _readme(t, profile);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: narrow
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [details, const SizedBox(height: 18), readme])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 232, child: details),
                    const SizedBox(width: 22),
                    Expanded(child: readme),
                  ],
                ),
        );
      },
    );
  }

  Widget _details(Tokens t, gh.GhProfile profile) {
    Widget line(IconData icon, String text, [Uri? link]) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Pressable(
        onTap: link == null ? null : () => launchUrl(link),
        radius: 5,
        builder: (context, s) => Row(
          children: [
            Icon(icon, size: 13, color: t.t3),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.small.copyWith(color: link != null && s.hovered ? t.accentText : t.tx),
              ),
            ),
          ],
        ),
      ),
    );
    final name = profile.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Face(profile.avatarUrl),
        const SizedBox(height: 14),
        if (name != null && name.isNotEmpty) SelectableText(name, style: t.largeTitle.copyWith(fontSize: 20 * t.uiScale)),
        SelectableText(
          profile.login,
          style: t.body.copyWith(fontSize: 15 * t.uiScale, color: t.t2),
        ),
        if (profile.bio case final bio? when bio.trim().isNotEmpty) ...[const SizedBox(height: 10), SelectableText(bio.trim(), style: t.body)],
        const SizedBox(height: 12),
        WButton(label: 'View on GitHub', icon: LucideIcons.externalLink, expand: true, height: 28, onTap: () => launchUrl(Uri.parse(_page))),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(LucideIcons.users, size: 13, color: t.t3),
            const SizedBox(width: 8),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${profile.followers}',
                    style: TextStyle(color: t.tx, fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: profile.followers == 1 ? ' follower · ' : ' followers · '),
                  TextSpan(
                    text: '${profile.following}',
                    style: TextStyle(color: t.tx, fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: ' following'),
                ],
              ),
              style: t.small,
            ),
          ],
        ),
        if (profile.company case final company? when company.trim().isNotEmpty) line(LucideIcons.building2, company.trim()),
        if (profile.location case final location? when location.trim().isNotEmpty) line(LucideIcons.mapPin, location.trim()),
        if (profile.blog case final blog? when blog.trim().isNotEmpty) line(LucideIcons.link, blog.trim(), webLink(blog)),
        if (profile.twitter case final handle? when handle.trim().isNotEmpty)
          line(LucideIcons.atSign, handle.trim(), RegExp(r'^[A-Za-z0-9_]{1,15}$').hasMatch(handle.trim()) ? Uri.parse('https://x.com/${handle.trim()}') : null),
        const SizedBox(height: 16),
        WButton(label: 'Somme account and sync', icon: LucideIcons.settings, outlined: true, expand: true, height: 28, onTap: _account),
      ],
    );
  }

  Widget _readme(Tokens t, gh.GhProfile profile) {
    final text = profile.readme;
    final login = profile.login.isEmpty ? widget.login : profile.login;
    return Container(
      decoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(11)),
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$login / README.md', style: t.caption.copyWith(color: t.t3)),
          const SizedBox(height: 10),
          if (text == null || text.trim().isEmpty)
            Text('$login has no profile README.', style: t.small)
          else
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final block in readmeBlocks(text))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: MarkdownText(
                        block.text,
                        center: block.center,
                        picture: (uri, alt) {
                          final from = readmePicture('$uri', login);
                          return from == null ? Text(alt ?? '', style: t.small) : WebPicture(from, alt: alt);
                        },
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
