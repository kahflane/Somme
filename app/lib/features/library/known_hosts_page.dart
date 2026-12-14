import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import 'common.dart';

/// Servers whose keys Somme trusts.
class KnownHostsPage extends StatefulWidget {
  const KnownHostsPage({super.key});

  @override
  State<KnownHostsPage> createState() => _KnownHostsPageState();
}

class _KnownHostsPageState extends State<KnownHostsPage> {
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

  /// The server's address, with its port when that is not 22.
  static String _address(data.KnownHostDto k) => k.port == 22 ? k.host : '${k.host}:${k.port}';

  static Future<void> _delete(BuildContext context, data.KnownHostDto k) async {
    if (!await confirm(
      context,
      title: 'Forget ${_address(k)}?',
      text: 'Somme will ask you to check this server\'s key the next time you connect.',
      action: 'Forget',
    )) {
      return;
    }
    try {
      await data.knownHostDelete(id: k.id);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: core.library,
      builder: (context, _) {
        final lib = core.library;
        final q = _search.text.trim().toLowerCase();
        bool has(String text) => text.toLowerCase().contains(q);
        final shown = [
          for (final k in lib.knownHosts)
            if (q.isEmpty || has(_address(k)) || has(k.keyType) || has(k.fingerprint)) k,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Known Hosts',
              actions: [PageSearch(controller: _search, hint: 'Search known hosts')],
            ),
            Expanded(
              child: !lib.loaded
                  ? const SizedBox.shrink()
                  : lib.knownHosts.isEmpty
                  ? const EmptyState(
                      icon: LucideIcons300.fingerprint,
                      title: 'No known hosts yet',
                      text: 'The first time you connect to a server, Somme shows its key and asks if you trust it. Trusted servers are listed here.',
                    )
                  : shown.isEmpty
                  ? const EmptyState(icon: LucideIcons300.search, title: 'Nothing matches', text: 'Try a different search.')
                  : ColumnList(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                      children: [
                        RowCard(
                          indent: 55,
                          children: [
                            for (final k in shown)
                              ItemRow(
                                key: ValueKey(k.id),
                                icon: LucideIcons300.fingerprint,
                                title: _address(k),
                                text: '${k.keyType}  ${k.fingerprint}',
                                mono: true,
                                trailing: Text('added ${agoText(k.createdAt)}', style: context.tk.caption),
                                actions: [
                                  WIconButton(
                                    icon: LucideIcons300.copy,
                                    label: 'Copy fingerprint',
                                    size: 26,
                                    iconSize: 14,
                                    onTap: () {
                                      Clipboard.setData(ClipboardData(text: k.fingerprint));
                                      core.notes.show('Fingerprint copied');
                                    },
                                  ),
                                  WIconButton(icon: LucideIcons300.trash2, label: 'Forget', size: 26, iconSize: 14, onTap: () => _delete(context, k)),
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
