import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/terminal.dart' as rs;
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import 'common.dart';

/// Commands saved to run again.
class SnippetsPage extends StatelessWidget {
  const SnippetsPage({super.key});

  static Future<void> _delete(BuildContext context, data.SnippetDto s) async {
    if (!await confirm(context, title: 'Delete "${s.label}"?', text: 'Hosts that run it when they connect will stop doing so.', action: 'Delete')) return;
    try {
      await data.snippetDelete(id: s.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Runs the snippet in a terminal picked from a menu.
  static void _run(BuildContext context, data.SnippetDto s) {
    final work = core.work;
    showPopMenuBelow(
      context,
      alignRight: true,
      width: 220,
      items: [
        for (final tab in work.termTabs)
          MenuEntry(
            tab.title,
            icon: tab.pane.local ? LucideIcons.terminal : LucideIcons.server,
            onTap: () {
              rs.termRun(id: tab.pane.id, text: s.script);
              work.show(tab);
            },
          ),
        if (work.termTabs.isNotEmpty) MenuEntry.divider,
        MenuEntry(
          'New terminal',
          icon: LucideIcons.plus,
          onTap: () {
            final made = work.openLocal()?.pane;
            // Give the new shell a moment to reach its prompt.
            if (made != null) Future<void>.delayed(const Duration(milliseconds: 700), () => rs.termRun(id: made.id, text: s.script));
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    void edit(data.SnippetDto? s) => showSheet<void>(context, width: 520, builder: (_) => _SnippetSheet(s));
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Snippets',
              actions: [WButton(label: 'New snippet', icon: LucideIcons.plus, primary: true, height: 28, onTap: () => edit(null))],
            ),
            Expanded(
              child: !lib.loaded
                  ? const SizedBox.shrink()
                  : lib.snippets.isEmpty
                  ? EmptyState(
                      icon: LucideIcons.squareTerminal,
                      title: 'No snippets yet',
                      text: 'Save a command or a short script here. Run it in any terminal, or when a host connects.',
                      actions: [WButton(label: 'New snippet', primary: true, height: 28, onTap: () => edit(null))],
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      children: [
                        RowCard(
                          indent: 55,
                          children: [
                            for (final s in lib.snippets)
                              ItemRow(
                                key: ValueKey(s.id),
                                icon: LucideIcons.squareTerminal,
                                title: s.label,
                                text: s.script.trim().split('\n').first,
                                mono: true,
                                onTap: () => edit(s),
                                actions: [
                                  Builder(
                                    builder: (context) =>
                                        WIconButton(icon: LucideIcons.play, label: 'Run in a terminal', size: 26, iconSize: 14, onTap: () => _run(context, s)),
                                  ),
                                  WIconButton(
                                    icon: LucideIcons.copy,
                                    label: 'Copy',
                                    size: 26,
                                    iconSize: 14,
                                    onTap: () {
                                      Clipboard.setData(ClipboardData(text: s.script));
                                      core.notes.show('Snippet copied');
                                    },
                                  ),
                                  WIconButton(icon: LucideIcons.trash2, label: 'Delete', size: 26, iconSize: 14, onTap: () => _delete(context, s)),
                                ],
                              ),
                          ],
                        ).rise(),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _SnippetSheet extends StatefulWidget {
  const _SnippetSheet(this.snippet);
  final data.SnippetDto? snippet;

  @override
  State<_SnippetSheet> createState() => _SnippetSheetState();
}

class _SnippetSheetState extends State<_SnippetSheet> with SheetWork {
  late final _label = TextEditingController(text: widget.snippet?.label ?? '');
  late final _script = TextEditingController(text: widget.snippet?.script ?? '');

  @override
  void dispose() {
    _label.dispose();
    _script.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    if (_script.text.trim().isEmpty) throw StateError('Type the command to save.');
    final label = _label.text.trim();
    await data.snippetSave(id: widget.snippet?.id, label: label.isEmpty ? _script.text.trim().split('\n').first : label, script: _script.text);
  });

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.snippet == null ? 'New snippet' : 'Edit snippet',
    action: busy ? 'Saving' : 'Save',
    onAction: _go,
    busy: busy,
    error: error,
    children: [
      FieldLabel('Name', child: formField(_label, hint: 'Restart nginx', autofocus: true)),
      const SizedBox(height: 12),
      FieldLabel('Commands', child: formField(_script, hint: 'sudo systemctl restart nginx', mono: true, lines: 9)),
    ],
  );
}
