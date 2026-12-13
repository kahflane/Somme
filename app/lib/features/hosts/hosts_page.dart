import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/host_icon.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import 'host_editor.dart';

/// Saved servers, by group. A click connects.
class HostsPage extends StatefulWidget {
  const HostsPage({super.key});

  @override
  State<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends State<HostsPage> {
  final _search = TextEditingController();

  /// The host being edited, or a new one. Null when the editor is shut.
  HostEdit? _edit;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(data.HostDto h, String q) {
    if (q.isEmpty) return true;
    final user = core.library.userOf(h) ?? '';
    return [h.label, h.address, user, ...h.tags].any((text) => text.toLowerCase().contains(q));
  }

  Future<void> _import() async {
    try {
      final n = await data.importSshConfig();
      core.notes.show(n == 0 ? 'Nothing new in your SSH config' : (n == 1 ? 'Added 1 host' : 'Added $n hosts'));
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _delete(data.HostDto h) async {
    final yes = await confirm(
      context,
      title: 'Delete "${h.label}"?',
      text: 'The host and its saved password are removed. This cannot be undone.',
      action: 'Delete',
    );
    if (!yes) return;
    try {
      await data.hostDelete(id: h.id);
      if (_edit?.host?.id == h.id) setState(() => _edit = null);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  void _menu(data.HostDto h, Offset at) => showPopMenu(
    context,
    at: at,
    items: [
      MenuEntry('Connect', icon: LucideIcons.play, onTap: () => core.work.openHost(h)),
      MenuEntry('Open files', icon: LucideIcons.folderTree, onTap: () => core.work.openFiles(h)),
      MenuEntry('Edit', icon: LucideIcons.pencil, onTap: () => setState(() => _edit = HostEdit(h))),
      MenuEntry('Duplicate', icon: LucideIcons.copy, onTap: () => setState(() => _edit = HostEdit.copyOf(h))),
      MenuEntry.divider,
      MenuEntry('Delete', icon: LucideIcons.trash2, danger: true, onTap: () => _delete(h)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        final q = _search.text.trim().toLowerCase();
        final shown = [
          for (final h in lib.hosts)
            if (_matches(h, q)) h,
        ];
        return Stack(
          fit: StackFit.expand,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Hosts',
                  actions: [
                    SizedBox(
                      width: 210,
                      child: WField(
                        controller: _search,
                        hint: 'Search',
                        height: 28,
                        radius: 8,
                        padding: const EdgeInsets.only(left: 9, right: 6),
                        leading: Icon(LucideIcons.search, size: 14, color: context.tk.t2),
                      ),
                    ),
                    WIconButton(icon: LucideIcons.fileInput, label: 'Add hosts from ~/.ssh/config', onTap: _import),
                    WButton(label: 'New host', icon: LucideIcons.plus, primary: true, height: 28, onTap: () => setState(() => _edit = HostEdit(null))),
                  ],
                ),
                Expanded(
                  child: !lib.loaded
                      ? const SizedBox.shrink()
                      : lib.hosts.isEmpty
                      ? EmptyState(
                          icon: LucideIcons.server,
                          title: 'No hosts yet',
                          text: 'Add a server to connect to it with SSH, or bring in the ones from your SSH config.',
                          actions: [
                            WButton(label: 'New host', primary: true, height: 28, onTap: () => setState(() => _edit = HostEdit(null))),
                            WButton(label: 'Add from SSH config', height: 28, onTap: _import),
                          ],
                        )
                      : shown.isEmpty
                      ? Center(child: Text('No host matches "${_search.text.trim()}".', style: context.tk.small))
                      : _HostList(hosts: shown, onEdit: (h) => setState(() => _edit = HostEdit(h)), onMenu: _menu),
                ),
              ],
            ),
            // The editor slides in from the right, over the list.
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: 356,
              child: IgnorePointer(
                ignoring: _edit == null,
                child: AnimatedSlide(
                  offset: _edit == null ? const Offset(1.06, 0) : Offset.zero,
                  duration: Motion.slide,
                  curve: Motion.glide,
                  child: AnimatedOpacity(
                    opacity: _edit == null ? 0 : 1,
                    duration: Motion.medium,
                    child: _edit == null
                        ? const SizedBox.shrink()
                        : HostEditor(
                            key: ValueKey(_edit),
                            edit: _edit!,
                            onClose: () => setState(() => _edit = null),
                            onDelete: _edit!.host == null ? null : () => _delete(_edit!.host!),
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HostList extends StatelessWidget {
  const _HostList({required this.hosts, required this.onEdit, required this.onMenu});
  final List<data.HostDto> hosts;
  final ValueChanged<data.HostDto> onEdit;
  final void Function(data.HostDto, Offset) onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final lib = core.library;
    // Hosts in no group come first, then each group by name.
    final groups = [...lib.groups]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final sections = <(String?, List<data.HostDto>)>[
      (
        null,
        [
          for (final h in hosts)
            if (h.groupId == null || !groups.any((g) => g.id == h.groupId)) h,
        ],
      ),
      for (final g in groups)
        (
          g.name,
          [
            for (final h in hosts)
              if (h.groupId == g.id) h,
          ],
        ),
    ].where((s) => s.$2.isNotEmpty).toList();

    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final room = box.maxWidth - 8;
        final columns = ((room + gap) / (248 + gap)).floor().clamp(1, 6);
        final width = (room - gap * (columns - 1)) / columns;
        var n = 0;
        return ListView(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
          children: [
            for (final (name, list) in sections) ...[
              if (name != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
                  child: Row(
                    children: [
                      Text(name, style: t.captionStrong),
                      const SizedBox(width: 6),
                      Text('${list.length}', style: t.caption.copyWith(color: t.t3)),
                    ],
                  ),
                ),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final h in list)
                    SizedBox(
                      key: ValueKey(h.id),
                      width: width,
                      child: _HostCard(host: h, onEdit: () => onEdit(h), onMenu: (at) => onMenu(h, at)).rise((n++).clamp(0, 14)),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _HostCard extends StatelessWidget {
  const _HostCard({required this.host, required this.onEdit, required this.onMenu});
  final data.HostDto host;
  final VoidCallback onEdit;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final user = core.library.userOf(host);
    final where = '${user == null ? '' : '$user@'}${host.address}${host.port == 22 ? '' : ':${host.port}'}';
    return Listener(
      onPointerDown: (e) {
        if (e.buttons & kSecondaryMouseButton != 0) onMenu(e.position);
      },
      child: Pressable(
        onTap: () => core.work.openHost(host),
        pressScale: .985,
        radius: 12,
        label: 'Connect to ${host.label}',
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          height: 60,
          padding: const EdgeInsets.only(left: 11, right: 8),
          decoration: BoxDecoration(
            color: s.hovered ? Color.alphaBlend(t.f1, t.card) : t.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: s.hovered ? t.line2 : t.cardRim, width: .5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: s.hovered ? (t.dark ? .28 : .1) : 0),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              HostTile(host, size: 36, strong: s.hovered),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      host.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                  ],
                ),
              ),
              AnimatedOpacity(
                opacity: s.hovered ? 1 : 0,
                duration: Motion.fast,
                child: WIconButton(icon: LucideIcons.pencil, label: 'Edit', size: 26, iconSize: 14, onTap: onEdit),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
