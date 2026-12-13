import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../github/github_widgets.dart' show Busy;
import '../library/common.dart';

// Parts the settings pages share: titled cards, small forms and their buttons.

/// How the last thing went: good or bad, and what to say.
typedef Said = (bool ok, String text);

/// A titled card of rows, with a few words under the title.
class SettingGroup extends StatelessWidget {
  const SettingGroup(this.title, {super.key, required this.children, this.note, this.first = false});
  final String title;
  final String? note;
  final List<Widget> children;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupTitle(title, first: first),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 9),
            child: Text(note!, style: t.caption.copyWith(height: 1.45)),
          ),
        RowCard(children: children),
      ],
    );
  }
}

/// Fades its child and keeps clicks from it while [off].
class Dim extends StatelessWidget {
  const Dim({super.key, required this.off, required this.child});
  final bool off;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: off,
    child: ExcludeFocus(
      excluding: off,
      child: AnimatedOpacity(opacity: off ? .45 : 1, duration: Motion.fast, child: child),
    ),
  );
}

/// A button that looks off when it has nothing to do.
class SetButton extends StatelessWidget {
  const SetButton(this.label, {super.key, this.onTap, this.primary = false, this.icon, this.quiet = false, this.danger = false});
  final String label;
  final VoidCallback? onTap;
  final bool primary, quiet, danger;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: onTap == null ? .45 : 1,
    duration: Motion.fast,
    child: WButton(label: label, icon: icon, onTap: onTap, primary: primary, outlined: quiet, danger: danger, height: 28),
  );
}

/// A small text link, for a second way to do the thing over it.
class TextLink extends StatelessWidget {
  const TextLink(this.label, this.onTap, {super.key});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, left: 2),
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Text(label, style: t.caption.copyWith(color: t.accentText)),
          ),
        ),
      ),
    );
  }
}

/// The buttons of a form, a turning ring while it works, and how it went.
class FormFoot extends StatelessWidget {
  const FormFoot({super.key, required this.buttons, this.busy = false, this.said});
  final List<Widget> buttons;
  final bool busy;
  final Said? said;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...buttons,
            if (busy) const Padding(padding: EdgeInsets.only(left: 2), child: Busy()),
          ],
        ),
        AnimatedSize(
          duration: Motion.fast,
          curve: Motion.easeOut,
          alignment: Alignment.topLeft,
          child: said == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 9, left: 2),
                  child: Text(said!.$2, style: t.caption.copyWith(height: 1.45, color: said!.$1 ? t.ok : t.bad)),
                ),
        ),
      ],
    );
  }
}

Widget setField(TextEditingController controller, {String? hint, bool obscure = false, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmitted}) =>
    WField(
      controller: controller,
      hint: hint,
      obscure: obscure,
      height: 30,
      radius: 8,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    );

Widget twoFields(Widget left, Widget right) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(child: left),
    const SizedBox(width: 12),
    Expanded(child: right),
  ],
);

const formPad = EdgeInsets.fromLTRB(12, 12, 12, 13);

class ThinLine extends StatelessWidget {
  const ThinLine({super.key});

  @override
  Widget build(BuildContext context) => Container(height: .5, color: context.tk.line);
}
