import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show EmptyState;
import '../../src/rust/api/devices.dart' as dv;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';
import '../library/common.dart';
import '../settings/parts.dart' show SetButton;
import '../settings/settings_page.dart' show SettingRow;
import 'devices_model.dart';

/// Your computers: everything about terminals between them, in one place.
/// This computer's switch, the others with a button to open a terminal on
/// each, and the ones that may come in without asking.
class ComputersPage extends StatelessWidget {
  const ComputersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.devices, core.account]),
      builder: (context, _) {
        final signedIn = core.account.value?.signedIn ?? false;
        final value = core.devices.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Your computers', style: t.largeTitle),
                  const SizedBox(height: 3),
                  Text(
                    'Open a terminal on any computer signed in to your Somme account, from here. They connect directly, or through public relays, encrypted end to end.',
                    style: t.small,
                  ),
                ],
              ),
            ),
            Expanded(
              child: !signedIn
                  ? EmptyState(
                      icon: LucideIcons.laptop,
                      title: 'Sign in to see your other computers',
                      text: 'Sign in with the same GitHub account and master password on each computer. Then they show here.',
                      actions: [WButton(label: 'Sign in with GitHub', primary: true, height: 28, onTap: () => core.openSettings('Account'))],
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
                      children: [
                        _Head('This computer'),
                        RowCard(
                          children: [
                            SettingRow(
                              title: 'Let my other computers open terminals here',
                              note:
                                  '${value?.thisName ?? 'This computer'} asks you the first time each one does. A terminal opened here can run any command, as you.',
                              control: WSwitch(
                                value: core.devices.allowed,
                                label: 'Let my other computers open terminals here',
                                onChanged: (v) => unawaited(core.devices.allow(v)),
                              ),
                            ),
                          ],
                        ).rise(),
                        const SizedBox(height: 18),
                        _Head('Other computers'),
                        if (core.devices.others.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
                            child: Text(
                              'None yet. Open Somme on another computer, sign in to the same account with the same master password, and it shows here.',
                              style: t.small,
                            ),
                          )
                        else
                          RowCard(children: [for (final d in core.devices.others) _Computer(d)]).rise(1),
                        if ((value?.approved ?? const []).isNotEmpty) ...[
                          const SizedBox(height: 18),
                          _Head('Come in without asking'),
                          RowCard(
                            children: [
                              for (final d in value!.approved)
                                SettingRow(
                                  title: d.name,
                                  note: 'Opens terminals here without asking you first.',
                                  control: SetButton('Forget', onTap: () => core.devices.forget(d.id)),
                                ),
                            ],
                          ).rise(2),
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

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    child: Text(text, style: context.tk.captionStrong),
  );
}

/// Another computer: its name, when Somme last ran there, and a button to
/// open a terminal on it. Clicking the row does the same.
class _Computer extends StatelessWidget {
  const _Computer(this.device);
  final dv.DeviceDto device;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    void open() => core.work.openDevice(device.id, device.name);
    return Pressable(
      onTap: open,
      label: 'Open a terminal on ${device.name}',
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0),
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        child: Row(
          children: [
            GlyphTile(icon: device.os == 'macos' ? LucideIcons.laptop : LucideIcons.monitor, size: 34, iconSize: 16),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(fontWeight: FontWeight.w500, height: 1.25),
                  ),
                  Text('${systemName(device.os)} · ${seenWhen(device.seen)}', style: t.caption),
                ],
              ),
            ),
            WButton(label: 'Open terminal', icon: LucideIcons.squareTerminal, primary: true, height: 28, onTap: open),
          ],
        ),
      ),
    );
  }
}
