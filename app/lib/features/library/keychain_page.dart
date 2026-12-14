import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import 'common.dart';

/// SSH keys, and identities: a user, password and key saved once and used
/// by many hosts.
class KeychainPage extends StatefulWidget {
  const KeychainPage({super.key});

  @override
  State<KeychainPage> createState() => _KeychainPageState();
}

class _KeychainPageState extends State<KeychainPage> {
  final _search = TextEditingController();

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

  static Future<void> _deleteKey(BuildContext context, data.KeyDto k) async {
    if (!await confirm(
      context,
      title: 'Delete the key "${k.label}"?',
      text: 'Hosts that use it will ask for a password. The private key cannot be brought back.',
      action: 'Delete',
    )) {
      return;
    }
    try {
      await data.keyDelete(id: k.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  static Future<void> _deleteIdentity(BuildContext context, data.IdentityDto i) async {
    if (!await confirm(context, title: 'Delete the identity "${i.label}"?', text: 'Hosts that use it keep their own user and key.', action: 'Delete')) return;
    try {
      await data.identityDelete(id: i.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  static void _copyPublic(data.KeyDto k) {
    Clipboard.setData(ClipboardData(text: k.publicKey));
    core.notes.show('Public key copied');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        final empty = lib.keys.isEmpty && lib.identities.isEmpty;
        final q = _search.text.trim().toLowerCase();
        bool has(String text) => text.toLowerCase().contains(q);
        final keys = [
          for (final k in lib.keys)
            if (q.isEmpty || has(k.label) || has(k.algorithm) || has(k.fingerprint)) k,
        ];
        final identities = [
          for (final i in lib.identities)
            if (q.isEmpty || has(i.label) || has(i.username)) i,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Keychain',
              actions: [
                WButton(
                  label: 'New identity',
                  height: 28,
                  onTap: () => showSheet<void>(context, builder: (_) => const _IdentitySheet(null)),
                ),
                WButton(
                  label: 'Import key',
                  height: 28,
                  onTap: () => showSheet<void>(context, width: 460, builder: (_) => const _ImportKeySheet()),
                ),
                WButton(
                  label: 'New key',
                  icon: LucideIcons300.plus,
                  primary: true,
                  height: 28,
                  onTap: () => showSheet<void>(context, builder: (_) => const _NewKeySheet()),
                ),
                // The search field last, at the far right, as on every page.
                PageSearch(controller: _search, hint: 'Search keys and identities'),
              ],
            ),
            Expanded(
              child: !lib.loaded
                  ? const SizedBox.shrink()
                  : empty
                  ? EmptyState(
                      icon: LucideIcons300.keyRound,
                      title: 'No keys yet',
                      text: 'Make a new SSH key here, or bring in one you already use. Keys are locked with your master password.',
                      actions: [
                        WButton(
                          label: 'New key',
                          primary: true,
                          height: 28,
                          onTap: () => showSheet<void>(context, builder: (_) => const _NewKeySheet()),
                        ),
                        WButton(
                          label: 'Import key',
                          height: 28,
                          onTap: () => showSheet<void>(context, width: 460, builder: (_) => const _ImportKeySheet()),
                        ),
                      ],
                    )
                  : keys.isEmpty && identities.isEmpty
                  ? const Align(alignment: Alignment.topLeft, child: NoMatch('No keys or identities match.'))
                  : ColumnList(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      children: [
                        if (keys.isNotEmpty) ...[
                          const GroupTitle('Keys', first: true),
                          RowCard(
                            indent: 55,
                            children: [
                              for (final k in keys)
                                ItemRow(
                                  key: ValueKey(k.id),
                                  icon: LucideIcons300.keyRound,
                                  title: k.label,
                                  text: '${k.algorithm}  ${k.fingerprint}',
                                  mono: true,
                                  onTap: () => _copyPublic(k),
                                  actions: [
                                    WIconButton(icon: LucideIcons300.copy, label: 'Copy public key', size: 26, iconSize: 14, onTap: () => _copyPublic(k)),
                                    WIconButton(
                                      icon: LucideIcons300.pencil,
                                      label: 'Rename',
                                      size: 26,
                                      iconSize: 14,
                                      onTap: () => showSheet<void>(context, builder: (_) => _RenameKeySheet(k)),
                                    ),
                                    WIconButton(icon: LucideIcons300.trash2, label: 'Delete', size: 26, iconSize: 14, onTap: () => _deleteKey(context, k)),
                                  ],
                                ),
                            ],
                          ).rise(),
                        ],
                        if (identities.isNotEmpty) ...[
                          GroupTitle('Identities', first: keys.isEmpty),
                          RowCard(
                            indent: 55,
                            children: [
                              for (final i in identities)
                                ItemRow(
                                  key: ValueKey(i.id),
                                  icon: LucideIcons300.circleUser,
                                  title: i.label,
                                  text: [
                                    i.username,
                                    if (i.hasPassword) 'password',
                                    if (lib.key(i.keyId) != null) 'key ${lib.key(i.keyId)!.label}',
                                  ].join('  ·  '),
                                  onTap: () => showSheet<void>(context, builder: (_) => _IdentitySheet(i)),
                                  actions: [
                                    WIconButton(
                                      icon: LucideIcons300.pencil,
                                      label: 'Edit',
                                      size: 26,
                                      iconSize: 14,
                                      onTap: () => showSheet<void>(context, builder: (_) => _IdentitySheet(i)),
                                    ),
                                    WIconButton(icon: LucideIcons300.trash2, label: 'Delete', size: 26, iconSize: 14, onTap: () => _deleteIdentity(context, i)),
                                  ],
                                ),
                            ],
                          ).rise(1),
                        ],
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _NewKeySheet extends StatefulWidget {
  const _NewKeySheet();

  @override
  State<_NewKeySheet> createState() => _NewKeySheetState();
}

class _NewKeySheetState extends State<_NewKeySheet> with SheetWork {
  final _label = TextEditingController();
  int _kind = 0;
  static const _kinds = ['ed25519', 'rsa', 'ecdsa'];

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    final label = _label.text.trim();
    await data.keyGenerate(label: label.isEmpty ? 'My key' : label, algorithm: _kinds[_kind]);
  });

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      title: 'New key',
      text: 'Ed25519 is small, fast and works on any server from the last ten years.',
      action: busy ? 'Making' : 'Make key',
      onAction: _go,
      busy: busy,
      error: error,
      children: [
        FieldLabel(
          'Name',
          child: formField(_label, hint: 'My key', autofocus: true, onSubmitted: (_) => _go()),
        ),
        const SizedBox(height: 12),
        FieldLabel(
          'Kind',
          child: Segmented(items: const ['Ed25519', 'RSA', 'ECDSA'], index: _kind, onChanged: (i) => setState(() => _kind = i)),
        ),
      ],
    );
  }
}

class _ImportKeySheet extends StatefulWidget {
  const _ImportKeySheet();

  @override
  State<_ImportKeySheet> createState() => _ImportKeySheetState();
}

class _ImportKeySheetState extends State<_ImportKeySheet> with SheetWork {
  static const _maxKeyFile = 64 * 1024;

  final _label = TextEditingController();
  final _key = TextEditingController();
  final _passphrase = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    _key.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final home = core.info.home;
    final file = await openFile(initialDirectory: home == null ? null : '$home/.ssh');
    if (file == null) return;
    try {
      final picked = File(file.path);
      // A private key is a few KB at most. Anything bigger is the wrong file.
      if (await picked.length() > _maxKeyFile) {
        if (mounted) setState(() => error = 'This file is too big to be an SSH key.');
        return;
      }
      final text = await picked.readAsString();
      if (!mounted) return;
      setState(() {
        error = null;
        _key.text = text;
        if (_label.text.trim().isEmpty) _label.text = file.name;
      });
    } on Object {
      if (mounted) setState(() => error = 'This file is not a text key file.');
    }
  }

  void _go() => run(() async {
    if (_key.text.trim().isEmpty) throw StateError('Paste a private key, or choose its file.');
    final label = _label.text.trim();
    await data.keyImport(label: label.isEmpty ? 'Imported key' : label, privateKey: _key.text, passphrase: _passphrase.text);
  });

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      title: 'Import key',
      action: busy ? 'Importing' : 'Import',
      onAction: _go,
      busy: busy,
      error: error,
      children: [
        FieldLabel('Name', child: formField(_label, hint: 'id_ed25519', autofocus: true)),
        const SizedBox(height: 12),
        FieldLabel('Private key', child: formField(_key, hint: '-----BEGIN OPENSSH PRIVATE KEY-----', mono: true, lines: 6)),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: WButton(label: 'Choose file…', icon: LucideIcons300.folderOpen, onTap: _pick),
        ),
        const SizedBox(height: 12),
        FieldLabel(
          'Passphrase',
          note: 'Only if the key has one.',
          child: formField(_passphrase, obscure: true, onSubmitted: (_) => _go()),
        ),
      ],
    );
  }
}

class _RenameKeySheet extends StatefulWidget {
  const _RenameKeySheet(this.keyDto);
  final data.KeyDto keyDto;

  @override
  State<_RenameKeySheet> createState() => _RenameKeySheetState();
}

class _RenameKeySheetState extends State<_RenameKeySheet> with SheetWork {
  late final _label = TextEditingController(text: widget.keyDto.label);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _go() => run(() => data.keyRename(id: widget.keyDto.id, label: _label.text.trim()));

  @override
  Widget build(BuildContext context) => SheetBody(
    title: 'Rename key',
    action: 'Rename',
    onAction: _go,
    busy: busy,
    error: error,
    children: [formField(_label, autofocus: true, onSubmitted: (_) => _go())],
  );
}

class _IdentitySheet extends StatefulWidget {
  const _IdentitySheet(this.identity);
  final data.IdentityDto? identity;

  @override
  State<_IdentitySheet> createState() => _IdentitySheetState();
}

class _IdentitySheetState extends State<_IdentitySheet> with SheetWork {
  late final _label = TextEditingController(text: widget.identity?.label ?? '');
  late final _user = TextEditingController(text: widget.identity?.username ?? '');
  final _password = TextEditingController();
  late String? _keyId = widget.identity?.keyId;
  bool _clear = false;

  bool get _saved => (widget.identity?.hasPassword ?? false) && !_clear;

  @override
  void dispose() {
    _label.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  void _go() => run(() async {
    final user = _user.text.trim();
    if (user.isEmpty) throw StateError('Type the user name.');
    final label = _label.text.trim();
    await data.identitySave(
      id: widget.identity?.id,
      label: label.isEmpty ? user : label,
      username: user,
      password: _password.text.isNotEmpty
          ? data.SecretChange.set_(value: _password.text)
          : (_clear ? const data.SecretChange.clear() : const data.SecretChange.keep()),
      keyId: _keyId,
    );
  });

  @override
  Widget build(BuildContext context) {
    final keys = core.library.keys;
    return SheetBody(
      title: widget.identity == null ? 'New identity' : 'Edit identity',
      text: 'A user, password and key saved once. Pick it on any host that signs in the same way.',
      action: busy ? 'Saving' : 'Save',
      onAction: _go,
      busy: busy,
      error: error,
      children: [
        FieldLabel('Name', child: formField(_label, hint: 'Work admin', autofocus: true)),
        const SizedBox(height: 12),
        FieldLabel('User', child: formField(_user, hint: 'root')),
        const SizedBox(height: 12),
        FieldLabel(
          'Password',
          child: Row(
            children: [
              Expanded(
                child: formField(_password, obscure: true, hint: _saved ? 'Saved' : 'None', onSubmitted: (_) => _go()),
              ),
              if (_saved) ...[const SizedBox(width: 6), WButton(label: 'Remove', height: 30, radius: 8, onTap: () => setState(() => _clear = true))],
            ],
          ),
        ),
        const SizedBox(height: 12),
        FieldLabel(
          'Key',
          child: WSelect<String?>(
            value: _keyId,
            choices: [const Choice(null, 'None'), for (final k in keys) Choice(k.id, '${k.label} (${k.algorithm})')],
            onChanged: (v) => setState(() => _keyId = v),
          ),
        ),
      ],
    );
  }
}
