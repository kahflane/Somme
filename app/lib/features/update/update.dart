import 'dart:io' show exit;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shell/app_shell.dart' show confirm;
import '../../src/rust/api/app.dart' as api;
import '../../src/rust/api/update.dart' as up;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import '../files/files_page.dart' show sizeText;
import '../settings/parts.dart' show Dim;

/// What is known about a newer Somme, and the few things to do with it.
class UpdateModel extends ChangeNotifier {
  /// The update to show. Null while there is none, it was put off with
  /// Later, or checks are off.
  up.UpdateDto? shown;

  /// Asks the core again. Called when it says something changed, and when
  /// settings do.
  void refresh() {
    up.UpdateDto? next;
    try {
      next = up.updateShown();
    } on Object {
      next = null;
    }
    if (next == shown) return;
    shown = next;
    notifyListeners();
  }

  bool get busy => switch (shown?.stage) {
    up.UpdateStage_Downloading() || up.UpdateStage_Checking() || up.UpdateStage_Restarting() => true,
    _ => false,
  };

  /// Hides the update until a newer one comes out.
  void later() {
    final version = shown?.version;
    if (version == null) return;
    core.settings.set({'updateLater': version});
    refresh();
  }

  /// Opens the release on github.com.
  void openPage() {
    final page = shown?.page;
    if (page != null) launchUrl(Uri.parse(page));
  }

  /// Downloads and checks the update, then quits so the new app can take
  /// this one's place. What goes wrong shows in the stage.
  Future<void> install() async {
    if (busy) return;
    try {
      if (!await up.updateInstall()) return;
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
      return;
    }
    // The script waits for Somme to be gone.
    try {
      await api.shutdown().timeout(const Duration(seconds: 3));
    } on Object {
      // Quitting ends them anyway.
    }
    exit(0);
  }
}

final updates = UpdateModel();

/// The row in the sidebar while an update is out. It opens what is new.
class UpdateRow extends StatelessWidget {
  const UpdateRow({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final shown = updates.shown;
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.easeOut,
          alignment: Alignment.bottomCenter,
          child: shown == null
              ? const SizedBox(width: double.infinity)
              : Pressable(
                  onTap: () => showUpdate(context),
                  radius: 8,
                  label: 'Update to ${shown.version}',
                  builder: (context, s) => AnimatedContainer(
                    duration: Motion.fast,
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0), borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      children: [
                        Icon(LucideIcons.circleArrowDown, size: 16, color: t.accentText),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text('Update to ${shown.version}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
                        ),
                        // A dot to catch the eye.
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 2),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// Shows what is new, and the way to get it.
Future<void> showUpdate(BuildContext context) => showSheet<void>(context, width: 380, builder: (_) => const _UpdateSheet());

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet();

  Future<void> _install(BuildContext context) async {
    if (core.work.tabs.any(core.work.hasChanges)) {
      final yes = await confirm(
        context,
        title: 'Update and lose unsaved changes?',
        text: "Some open files have changes that aren't saved. Somme closes to update, and the changes will be lost.",
        action: 'Update',
      );
      if (!yes) return;
    }
    await updates.install();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final shown = updates.shown;
        // Put off, or checks turned off, while this was open.
        if (shown == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.of(context).maybePop();
          });
          return const SizedBox(height: 80);
        }
        final busy = updates.busy;
        final small = t.caption.copyWith(height: 1.45);
        final Widget? status = switch (shown.stage) {
          up.UpdateStage_Downloading(:final done, :final total) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Bar(total == 0 ? 0 : (done / total).clamp(0, 1).toDouble()),
              const SizedBox(height: 6),
              Text('Downloading… ${sizeText(done)} of ${sizeText(total)}', style: small),
            ],
          ),
          up.UpdateStage_Checking() => Text('Checking the download…', style: small),
          up.UpdateStage_Restarting() => Text('Opening the new Somme…', style: small),
          up.UpdateStage_Failed(:final field0) => Text(field0, style: small.copyWith(color: t.bad)),
          up.UpdateStage_Idle() => shown.why == null ? null : Text(shown.why!, style: small),
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.circleArrowDown, size: 24, color: t.accentText),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Somme ${shown.version} is out', style: t.title),
                        const SizedBox(height: 1),
                        Text('You have ${shown.running}.', style: t.caption),
                      ],
                    ),
                  ),
                ],
              ),
              if (shown.notes.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text("What's new", style: t.captionStrong),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: Text(shown.notes, style: t.small.copyWith(height: 1.45, color: t.t2)),
                  ),
                ),
              ],
              if (status != null) ...[const SizedBox(height: 14), status],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Dim(
                    off: busy,
                    child: WButton(
                      label: 'Later',
                      height: 28,
                      onTap: () {
                        updates.later();
                        Navigator.of(context).maybePop();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (shown.installs)
                    Dim(
                      off: busy,
                      child: WButton(label: 'Update & relaunch', height: 28, primary: true, onTap: () => _install(context)),
                    )
                  else
                    WButton(
                      label: 'Open release page',
                      icon: LucideIcons.externalLink,
                      height: 28,
                      primary: true,
                      onTap: () {
                        updates.openPage();
                        Navigator.of(context).maybePop();
                      },
                    ),
                ],
              ),
              if (shown.installs && !busy) ...[
                const SizedBox(height: 10),
                Text(
                  'Somme closes and opens again. Open terminals will close.',
                  textAlign: TextAlign.end,
                  style: small.copyWith(color: t.t3),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// How much of the download is here.
class _Bar extends StatelessWidget {
  const _Bar(this.part);
  final double part;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Container(
        height: 5,
        color: t.f2,
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: Motion.fast,
          widthFactor: part,
          heightFactor: 1,
          child: ColoredBox(color: t.accent),
        ),
      ),
    );
  }
}
