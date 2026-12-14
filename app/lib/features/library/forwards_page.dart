import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/motion.dart';
import 'common.dart';

/// Tunnels through a host: a port here that leads to a port there.
class ForwardsPage extends StatefulWidget {
  const ForwardsPage({super.key});

  @override
  State<ForwardsPage> createState() => _ForwardsPageState();
}

class _ForwardsPageState extends State<ForwardsPage> {
  /// Rules being started or stopped now.
  final _busy = <String>{};

  Future<void> _toggle(data.ForwardDto f, bool on) async {
    setState(() => _busy.add(f.id));
    try {
      if (on) {
        await data.forwardStart(id: f.id);
      } else {
        await data.forwardStop(id: f.id);
      }
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    await core.library.reload();
    if (mounted) setState(() => _busy.remove(f.id));
  }

  Future<void> _delete(data.ForwardDto f) async {
    if (!await confirm(context, title: 'Delete "${f.label}"?', text: 'The port forward is stopped and removed.', action: 'Delete')) return;
    try {
      await data.forwardDelete(id: f.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  static String _route(data.ForwardDto f) {
    final here = '${f.bindAddress}:${f.bindPort}';
    final there = '${f.targetHost ?? ''}:${f.targetPort ?? ''}';
    return switch (f.kind) {
      'remote' => 'server $here  →  $there',
      'dynamic' => 'SOCKS proxy on $here',
      _ => '$here  →  $there',
    };
  }

  @override
  Widget build(BuildContext context) {
    void edit(data.ForwardDto? f) => showSheet<void>(context, width: 440, builder: (_) => _ForwardSheet(f));
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        final running = lib.forwards.where((f) => f.active).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Port Forwarding',
              // How many are running now.
              note: running > 0 ? '$running on' : null,
              actions: [
                WButton(label: 'New forward', icon: LucideIcons300.plus, primary: true, height: 28, onTap: lib.sshHosts.isEmpty ? null : () => edit(null)),
              ],
            ),
            Expanded(
              child: !lib.loaded
                  ? const SizedBox.shrink()
                  : lib.forwards.isEmpty
                  ? EmptyState(
                      icon: LucideIcons300.arrowLeftRight,
                      title: 'No port forwards yet',
                      text: lib.sshHosts.isEmpty
                          ? 'Add a host first. Then open a port on this computer that leads to a port on the server\'s side.'
                          : 'Open a port on this computer that leads to a port on the server\'s side, like a database only the server can reach.',
                      actions: [if (lib.sshHosts.isNotEmpty) WButton(label: 'New forward', primary: true, height: 28, onTap: () => edit(null))],
                    )
                  : ColumnList(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      children: [
                        RowCard(
                          indent: 55,
                          children: [
                            for (final f in lib.forwards)
                              ItemRow(
                                key: ValueKey(f.id),
                                icon: LucideIcons300.arrowLeftRight,
                                title: '${f.label}  ·  ${lib.host(f.hostId)?.label ?? 'a removed host'}',
                                text: _route(f),
                                mono: true,
                                onTap: () => edit(f),
                                actions: [
                                  WIconButton(icon: LucideIcons300.pencil, label: 'Edit', size: 26, iconSize: 14, onTap: () => edit(f)),
                                  WIconButton(icon: LucideIcons300.trash2, label: 'Delete', size: 26, iconSize: 14, onTap: () => _delete(f)),
                                ],
                                trailing: Opacity(
                                  opacity: _busy.contains(f.id) ? .5 : 1,
                                  child: WSwitch(
                                    value: f.active,
                                    label: f.active ? 'Stop' : 'Start',
                                    onChanged: (on) {
                                      if (!_busy.contains(f.id)) _toggle(f, on);
                                    },
                                  ),
                                ),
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

class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet(this.forward);
  final data.ForwardDto? forward;

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> with SheetWork {
  static const _kinds = ['local', 'remote', 'dynamic'];
  late final _label = TextEditingController(text: widget.forward?.label ?? '');
  late final _bindAddress = TextEditingController(text: widget.forward?.bindAddress ?? '127.0.0.1');
  late final _bindPort = TextEditingController(text: '${widget.forward?.bindPort ?? ''}');
  late final _targetHost = TextEditingController(text: widget.forward?.targetHost ?? 'localhost');
  late final _targetPort = TextEditingController(text: '${widget.forward?.targetPort ?? ''}');
  late String? _hostId = widget.forward?.hostId ?? core.library.sshHosts.firstOrNull?.id;
  late int _kind = _kinds.indexOf(widget.forward?.kind ?? 'local').clamp(0, 2);

  @override
  void dispose() {
    for (final c in [_label, _bindAddress, _bindPort, _targetHost, _targetPort]) {
      c.dispose();
    }
    super.dispose();
  }

  void _go() => run(() async {
    final host = _hostId;
    if (host == null) throw StateError('Pick the host to go through.');
    final bindPort = int.tryParse(_bindPort.text.trim());
    if (bindPort == null || bindPort < 1 || bindPort > 65535) throw StateError('The port to open is a number from 1 to 65535.');
    final dynamic_ = _kinds[_kind] == 'dynamic';
    final targetPort = int.tryParse(_targetPort.text.trim());
    if (!dynamic_ && (targetPort == null || targetPort < 1 || targetPort > 65535)) throw StateError('The port to reach is a number from 1 to 65535.');
    final label = _label.text.trim();
    await data.forwardSave(
      draft: data.ForwardDraft(
        id: widget.forward?.id,
        label: label.isEmpty ? (dynamic_ ? 'SOCKS $bindPort' : 'Port $bindPort') : label,
        hostId: host,
        kind: _kinds[_kind],
        bindAddress: _bindAddress.text.trim().isEmpty ? '127.0.0.1' : _bindAddress.text.trim(),
        bindPort: bindPort,
        targetHost: dynamic_ ? null : _targetHost.text.trim(),
        targetPort: dynamic_ ? null : targetPort,
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final kind = _kinds[_kind];
    final digits = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)];
    Widget port(TextEditingController c) => SizedBox(
      width: 84,
      child: WField(
        controller: c,
        height: 30,
        radius: 8,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        formatters: digits,
        hint: '5432',
        onSubmitted: (_) => _go(),
      ),
    );
    return SheetBody(
      title: widget.forward == null ? 'New port forward' : 'Edit port forward',
      text: switch (kind) {
        'remote' => 'A port on the server leads back to a port this computer can reach.',
        'dynamic' => 'A SOCKS proxy on this computer. Apps that use it reach the network from the server\'s side.',
        _ => 'A port on this computer leads to a port the server can reach.',
      },
      action: busy ? 'Saving' : 'Save',
      onAction: _go,
      busy: busy,
      error: error,
      children: [
        Segmented(items: const ['Local', 'Remote', 'Dynamic'], index: _kind, onChanged: (i) => setState(() => _kind = i)),
        const SizedBox(height: 14),
        FieldLabel('Name', child: formField(_label, hint: 'Database', autofocus: true)),
        const SizedBox(height: 12),
        FieldLabel(
          'Through',
          child: WSelect<String?>(
            value: _hostId,
            hint: 'Pick a host',
            choices: [for (final h in core.library.sshHosts) Choice(h.id, h.label)],
            onChanged: (v) => setState(() => _hostId = v),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: FieldLabel(kind == 'remote' ? 'Open on the server' : 'Open on this computer', child: formField(_bindAddress, hint: '127.0.0.1')),
            ),
            const SizedBox(width: 8),
            FieldLabel('Port', child: port(_bindPort)),
          ],
        ),
        AnimatedSize(
          duration: Motion.medium,
          curve: Motion.smooth,
          alignment: Alignment.topCenter,
          child: kind == 'dynamic'
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: FieldLabel('Leads to', child: formField(_targetHost, hint: 'localhost')),
                      ),
                      const SizedBox(width: 8),
                      FieldLabel('Port', child: port(_targetPort)),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
