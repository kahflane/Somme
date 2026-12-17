import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/secrets.dart' as rs;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../library/common.dart';
import '../notes/notes_model.dart' show homeDir;
import '../notes/note_text.dart' show homeFolder;
import 'secrets_model.dart';
import 'secrets_page.dart' show SecretsPageState;

/// A label at the left, right-aligned, and its field: a Mac form row.
class FormRow extends StatelessWidget {
  const FormRow(this.label, {super.key, required this.child, this.note});
  final String label;
  final Widget child;
  final String? note;

  static const labelWidth = 96.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: labelWidth,
            height: 30,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(label, style: t.body.copyWith(color: t.t2)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                child,
                if (note != null) ...[const SizedBox(height: 4), Text(note!, style: t.caption)],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Words that work like a web link: blue, with no box.
class LinkText extends StatelessWidget {
  const LinkText(this.text, {super.key, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap,
      radius: 4,
      label: text,
      builder: (context, s) => Text(
        text,
        style: t.small.copyWith(color: s.hovered ? t.accentText.withValues(alpha: .8) : t.accentText),
      ),
    );
  }
}

/// Environment checkboxes, in a row.
class EnvChecks extends StatelessWidget {
  const EnvChecks({super.key, required this.on, required this.onChanged});
  final Set<String> on;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: Row(
      children: [
        for (final env in environments) ...[
          WCheck(
            value: on.contains(env),
            label: envLabel(env),
            onChanged: (v) => onChanged(v ? {...on, env} : ({...on}..remove(env))),
          ),
          const SizedBox(width: 16),
        ],
      ],
    ),
  );
}

/// What to say under the checkboxes when some environments are left out.
String? _otherEnvs(Set<String> on) {
  final off = [for (final env in environments) if (!on.contains(env)) envLabel(env)];
  if (off.isEmpty || off.length == environments.length) return null;
  return off.length == 1 ? '${off.first} can hold a different value. Add it there.' : '${off.join(' and ')} can hold different values.';
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final year = d.year == DateTime.now().year ? '' : ' ${d.year}';
  return '${d.day} ${months[d.month - 1]}$year';
}

String secretDate(int ms) => _date(ms);

/// Adds a secret, or changes one. A value left empty when changing keeps the
/// one it has.
class SecretSheet extends StatefulWidget {
  const SecretSheet({super.key, this.secret, this.project, this.env, this.name = '', this.value = ''});
  final rs.SecretDto? secret;

  /// The project it goes in; none for Everywhere.
  final String? project;

  /// The environment in sight, checked first.
  final String? env;
  final String name, value;

  @override
  State<SecretSheet> createState() => _SecretSheetState();
}

class _SecretSheetState extends State<SecretSheet> with SheetWork {
  late final _name = TextEditingController(text: widget.secret?.name ?? widget.name);
  late final _value = TextEditingController(text: widget.value);
  late final _note = TextEditingController(text: widget.secret?.note ?? '');
  bool _show = false;
  late Set<String> _envs = widget.secret != null ? {...widget.secret!.envs} : {if (widget.env != null) widget.env!} ;
  late bool _agents = widget.secret?.agents ?? false;

  /// Days from now to be reminded; 0 is never, -1 keeps the date it has.
  late int _remind = widget.secret?.remindAt != null ? -1 : 0;

  String? get _project => widget.secret?.project ?? widget.project;
  bool get _editing => widget.secret != null;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() => run(() async {
    final name = _name.text.trim();
    if (name.isEmpty) throw StateError('Give it a name.');
    if (!_editing && _value.text.isEmpty) throw StateError('Type or paste its value.');
    final remindAt = switch (_remind) {
      -1 => widget.secret?.remindAt,
      0 => null,
      final days => DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    await rs.secretSave(
      secret: rs.SecretDto(
        id: widget.secret?.id ?? '',
        name: name,
        project: _project,
        envs: _project == null ? const [] : [for (final env in environments) if (_envs.contains(env)) env],
        note: _note.text.trim(),
        remindAt: remindAt,
        agents: _agents,
        createdAt: widget.secret?.createdAt ?? now,
        updatedAt: now,
      ),
      value: _value.text.isEmpty ? null : _value.text,
    );
    core.notes.show(_editing ? 'Saved $name' : 'Added $name');
  });

  @override
  Widget build(BuildContext context) {
    final where = _project == null ? 'Everywhere' : secretStore.project(_project)?.name ?? 'the project';
    return SheetBody(
      title: _editing ? 'Change ${widget.secret!.name}' : 'New Secret in $where',
      action: _editing ? 'Save' : 'Add Secret',
      onAction: _save,
      busy: busy,
      error: error,
      leading: _editing
          ? null
          : LinkText(
              'Paste a whole .env instead…',
              onTap: () {
                Navigator.of(context).pop();
                showSheet<void>(context, width: 520, builder: (_) => EnvPasteSheet(project: _project, env: widget.env));
              },
            ),
      children: [
        FormRow(
          'Name',
          note: 'The variable’s name in terminals.',
          child: formField(_name, hint: 'OPENAI_API_KEY', mono: true, autofocus: !_editing && widget.name.isEmpty),
        ),
        FormRow(
          'Value',
          note: _editing ? 'Leave it empty to keep the value it has.' : null,
          child: WField(
            controller: _value,
            hint: _editing ? 'Unchanged' : null,
            obscure: !_show,
            mono: true,
            autofocus: !_editing && widget.name.isNotEmpty && widget.value.isEmpty,
            height: 30,
            radius: 8,
            padding: const EdgeInsets.only(left: 10, right: 2),
            trailing: [
              WIconButton(
                icon: _show ? LucideIcons300.eyeOff : LucideIcons300.eye,
                label: _show ? 'Hide value' : 'Show value',
                size: 24,
                iconSize: 13,
                onTap: () => setState(() => _show = !_show),
              ),
            ],
          ),
        ),
        if (_project != null)
          FormRow(
            'Used in',
            note: _otherEnvs(_envs),
            child: EnvChecks(on: _envs, onChanged: (v) => setState(() => _envs = v)),
          ),
        FormRow('Note', child: formField(_note, hint: 'Optional')),
        FormRow(
          'Remind me',
          child: Row(
            children: [
              SizedBox(
                width: 160,
                child: WSelect<int>(
                  value: _remind,
                  choices: [
                    if (widget.secret?.remindAt != null) Choice(-1, 'On ${_date(widget.secret!.remindAt!)}'),
                    const Choice(0, 'Never'),
                    const Choice(30, 'In 30 days'),
                    const Choice(90, 'In 90 days'),
                    const Choice(365, 'In a year'),
                  ],
                  onChanged: (v) => setState(() => _remind = v),
                ),
              ),
              const SizedBox(width: 8),
              Text('to change it', style: context.tk.caption),
            ],
          ),
        ),
        FormRow(
          'Agents',
          note: 'Off: agents never see it. On: you say Allow or Deny each time.',
          child: SizedBox(
            height: 30,
            child: Row(
              children: [
                WSwitch(value: _agents, label: 'Agents may ask for it', onChanged: (v) => setState(() => _agents = v)),
                const SizedBox(width: 10),
                Text('Agents may ask for it', style: context.tk.body),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Adds every line of a pasted `.env`.
class EnvPasteSheet extends StatefulWidget {
  const EnvPasteSheet({super.key, this.project, this.env});
  final String? project;
  final String? env;

  @override
  State<EnvPasteSheet> createState() => _EnvPasteSheetState();
}

class _EnvPasteSheetState extends State<EnvPasteSheet> with SheetWork {
  final _text = TextEditingController();
  late Set<String> _envs = {if (widget.env != null) widget.env!};

  @override
  void dispose() {
    _text.clear();
    _text.dispose();
    super.dispose();
  }

  void _import() => run(() async {
    if (_text.text.trim().isEmpty) throw StateError('Paste the lines of a .env file.');
    if (widget.project != null && _envs.isEmpty) throw StateError('Pick at least one environment.');
    final kept = await rs.secretsImportEnvText(
      project: widget.project,
      envs: widget.project == null ? const [] : [for (final env in environments) if (_envs.contains(env)) env],
      text: _text.text,
    );
    _text.clear();
    core.notes.show('Kept $kept ${kept == 1 ? 'secret' : 'secrets'}');
  });

  @override
  Widget build(BuildContext context) {
    final where = widget.project == null ? 'Everywhere' : secretStore.project(widget.project)?.name ?? 'the project';
    return SheetBody(
      title: 'Paste a .env into $where',
      text: 'One NAME=value on each line. Lines starting with # are left out. A name kept already gets the new value.',
      action: 'Add Secrets',
      onAction: _import,
      busy: busy,
      error: error,
      children: [
        formField(_text, hint: 'DATABASE_URL=postgres://…', mono: true, lines: 9, autofocus: true),
        if (widget.project != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Text('Used in', style: context.tk.body.copyWith(color: context.tk.t2)),
              const SizedBox(width: 12),
              Expanded(child: EnvChecks(on: _envs, onChanged: (v) => setState(() => _envs = v))),
            ],
          ),
        ],
      ],
    );
  }
}

/// Adds a project, or changes one: its name, folder, and what loads by
/// itself there.
class ProjectSheet extends StatefulWidget {
  const ProjectSheet({super.key, this.project});
  final rs.SecretProjectDto? project;

  @override
  State<ProjectSheet> createState() => _ProjectSheetState();
}

class _ProjectSheetState extends State<ProjectSheet> with SheetWork {
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late final _folder = TextEditingController(text: widget.project?.folder ?? '');
  late String? _auto = widget.project?.auto;

  @override
  void dispose() {
    _name.dispose();
    _folder.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final picked = await picker.getDirectoryPath(confirmButtonText: 'Choose');
    if (picked == null || !mounted) return;
    setState(() => _folder.text = homeFolder(picked, homeDir));
    if (_name.text.trim().isEmpty) _name.text = picked.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).lastOrNull ?? '';
  }

  void _save() => run(() async {
    final name = _name.text.trim();
    if (name.isEmpty) throw StateError('Give it a name.');
    final folder = _folder.text.trim();
    final saved = await rs.secretProjectSave(
      project: rs.SecretProjectDto(
        id: widget.project?.id ?? '',
        name: name,
        folder: folder.isEmpty ? null : homeFolder(folder, homeDir),
        auto: folder.isEmpty ? null : _auto,
      ),
    );
    await secretStore.reload();
    SecretsPageState.shown?.showProject(saved.id);
  });

  @override
  Widget build(BuildContext context) {
    final editing = widget.project != null;
    return SheetBody(
      title: editing ? 'Change ${widget.project!.name}' : 'New Project',
      text: editing ? null : 'Keep the secrets of one app together, with a value for each environment.',
      action: editing ? 'Save' : 'Add Project',
      onAction: _save,
      busy: busy,
      error: error,
      children: [
        FormRow('Name', child: formField(_name, hint: 'wren', autofocus: !editing)),
        FormRow(
          'Folder',
          note: 'Terminals in this folder can load its secrets with one click.',
          child: Row(
            children: [
              Expanded(child: formField(_folder, hint: '~/work/wren', mono: true)),
              const SizedBox(width: 8),
              WButton(label: 'Choose…', height: 30, onTap: _choose),
            ],
          ),
        ),
        FormRow(
          'Load by itself',
          note: 'When a terminal on this computer goes into the folder.',
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 160,
              child: WSelect<String?>(
                value: _auto,
                choices: [const Choice(null, 'Never'), for (final env in environments) Choice(env, envLabel(env))],
                onChanged: (v) => setState(() => _auto = v),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Imports a `.env` file into a project's environment, or Everywhere.
Future<void> importEnvFile(String? project, String? env) async {
  final file = await picker.openFile(confirmButtonText: 'Import');
  if (file == null) return;
  try {
    final kept = await rs.secretsImportEnv(project: project, envs: [if (project != null && env != null) env], path: file.path);
    core.notes.show('Kept $kept ${kept == 1 ? 'secret' : 'secrets'} in ${secretStore.labelFor(project, env)}');
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}

/// Writes a project's environment, or Everywhere, to a `.env` file only
/// the user can read.
Future<void> exportEnvFile(String? project, String? env) async {
  final name = project == null || env == null ? '.env' : '.env.$env';
  final where = await picker.getSaveLocation(suggestedName: name, confirmButtonText: 'Export');
  if (where == null) return;
  try {
    await rs.secretsExportEnv(project: project, env: env, path: where.path);
    core.notes.show('Exported ${secretStore.labelFor(project, env)}');
  } on Object catch (e) {
    core.notes.show(sayError(e), bad: true);
  }
}
