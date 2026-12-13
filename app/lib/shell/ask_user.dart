import 'package:flutter/material.dart';

import '../core/core.dart';
import '../features/library/common.dart';
import '../src/rust/api/data.dart' as data;
import '../widgets/controls.dart';
import '../widgets/menu.dart';

/// A host with no user name yet: asks for one and saves it on the host.
/// Gives the saved host, or null when the user backed out.
Future<data.HostDto?> askUserName(data.HostDto host) async {
  final context = navKey.currentContext;
  if (context == null || !context.mounted) return null;
  return showSheet<data.HostDto>(context, width: 400, builder: (context) => _AskUser(host: host));
}

class _AskUser extends StatefulWidget {
  const _AskUser({required this.host});
  final data.HostDto host;

  @override
  State<_AskUser> createState() => _AskUserState();
}

class _AskUserState extends State<_AskUser> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final h = widget.host;
    try {
      final saved = await data.hostSave(
        draft: data.HostDraft(
          id: h.id,
          label: h.label,
          address: h.address,
          port: h.port,
          groupId: h.groupId,
          identityId: h.identityId,
          username: name,
          password: const data.SecretChange.keep(),
          keyId: h.keyId,
          jumpHostId: h.jumpHostId,
          startupSnippetId: h.startupSnippetId,
          tags: h.tags,
          color: h.color,
        ),
      );
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not save user name: ${sayError(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      title: 'Connect to ${widget.host.label}',
      action: 'Connect',
      onAction: _go,
      busy: _busy,
      error: _error,
      children: [
        FieldLabel(
          'User name',
          child: formField(_name, hint: 'root', autofocus: true, onSubmitted: (_) => _go()),
        ),
      ],
    );
  }
}
