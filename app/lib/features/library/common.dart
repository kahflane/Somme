import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/pressable.dart';
import '../../widgets/surfaces.dart';

/// A card of rows with thin lines between them, like a Mac settings group.
class RowCard extends StatelessWidget {
  const RowCard({super.key, required this.children, this.indent = 12});
  final List<Widget> children;
  final double indent;

  @override
  Widget build(BuildContext context) {
    return WCard(
      radius: 12,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[if (i > 0) Hairline(indent: indent), child],
        ],
      ),
    );
  }
}

/// One thing in a list: a glyph, two lines of text, and buttons that show
/// when the mouse is over it.
class ItemRow extends StatelessWidget {
  const ItemRow({super.key, required this.icon, required this.title, this.text, this.mono = false, this.actions = const [], this.trailing, this.onTap});
  final IconData icon;
  final String title;
  final String? text;

  /// The second line is fixed-width, for a fingerprint or an address.
  final bool mono;
  final List<Widget> actions;

  /// Always shown at the right, like a switch.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Pressable(
      onTap: onTap ?? () {},
      radius: 0,
      builder: (context, s) => AnimatedContainer(
        duration: Motion.fast,
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        color: s.hovered ? t.f1 : t.f1.withValues(alpha: 0),
        child: Row(
          children: [
            GlyphTile(icon: icon, size: 32, iconSize: 15),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500),
                  ),
                  if (text != null && text!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      text!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono ? t.code.copyWith(fontSize: 11 * t.uiScale, color: t.t2, height: 1.3) : t.caption,
                    ),
                  ],
                ],
              ),
            ),
            AnimatedOpacity(
              opacity: s.hovered ? 1 : 0,
              duration: Motion.fast,
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!, const SizedBox(width: 4)],
          ],
        ),
      ),
    );
  }
}

/// A small caption over a group of rows.
class GroupTitle extends StatelessWidget {
  const GroupTitle(this.text, {super.key, this.first = false});
  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(8, first ? 0 : 20, 8, 8),
    child: Text(text, style: context.tk.captionStrong),
  );
}

/// The inside of a sheet: a title, the form, and the buttons.
class SheetBody extends StatelessWidget {
  const SheetBody({
    super.key,
    required this.title,
    required this.children,
    required this.action,
    required this.onAction,
    this.error,
    this.busy = false,
    this.text,
  });
  final String title;
  final String? text;
  final List<Widget> children;
  final String action;
  final VoidCallback? onAction;
  final String? error;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: t.title),
          if (text != null) ...[const SizedBox(height: 4), Text(text!, style: t.small.copyWith(height: 1.45))],
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
          AnimatedSize(
            duration: Motion.medium,
            curve: Motion.easeOut,
            child: error == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(error!, style: t.small.copyWith(color: t.bad)),
                  ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              WButton(label: 'Cancel', height: 28, onTap: () => Navigator.of(context).pop()),
              const SizedBox(width: 8),
              WButton(label: action, height: 28, primary: true, onTap: busy ? null : onAction),
            ],
          ),
        ],
      ),
    );
  }
}

/// A form field at the size sheets and panels use.
WField formField(
  TextEditingController controller, {
  String? hint,
  bool obscure = false,
  bool autofocus = false,
  bool mono = false,
  int lines = 1,
  ValueChanged<String>? onSubmitted,
}) => WField(
  controller: controller,
  hint: hint,
  obscure: obscure,
  autofocus: autofocus,
  mono: mono,
  lines: lines,
  height: 30,
  radius: 8,
  padding: const EdgeInsets.symmetric(horizontal: 10),
  onSubmitted: onSubmitted,
);

/// Runs the work of a sheet: shows why it failed, or shuts the sheet.
mixin SheetWork<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = sayError(e);
        });
      }
    }
  }
}
