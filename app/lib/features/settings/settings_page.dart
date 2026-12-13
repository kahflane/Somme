import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../shell/app_shell.dart';
import '../../src/rust/api/data.dart' as data;
import '../../src/rust/api/terminal.dart' as rs;
import '../../theme/app_themes.dart';
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/pressable.dart';
import '../library/common.dart';
import 'agents_settings.dart';
import 'ai_settings.dart';
import 'credits_settings.dart';
import '../../platform/open_with.dart';
import '../voice/voice.dart';

/// The settings page shown: 0 is General, 1 is AI. Anything may set it, to
/// lead the user to a page.
final settingsTab = ValueNotifier<int>(0);

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _font = TextEditingController(text: core.settings.fontFamily);
  late final List<String> _termThemes = [for (final t in rs.termThemes()) t.name];
  bool _signingIn = false;

  @override
  void dispose() {
    _font.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() => _signingIn = true);
    try {
      core.account.value = await data.signInWithGithub();
      core.sync.value = await data.syncStatus();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    if (mounted) setState(() => _signingIn = false);
  }

  Future<void> _signOut() async {
    try {
      core.account.value = await data.signOut();
      core.sync.value = await data.syncStatus();
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  Future<void> _syncNow() async {
    try {
      core.sync.value = await data.syncNow();
      core.notes.show('Synced');
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, core.account, core.sync, settingsTab]),
      builder: (context, _) {
        final s = core.settings;
        void set(String name, Object? value) => s.set({name: value});
        Widget toggle(String title, String name, {String? note}) => SettingRow(
          title: title,
          note: note,
          control: WSwitch(value: s.flag(name), label: title, onChanged: (v) => set(name, v)),
        );
        final modes = const ['dark', 'light', 'system'];
        final cursors = const ['block', 'bar', 'underline'];
        final bells = const ['visual', 'sound', 'off'];
        final account = core.account.value;
        final sync = core.sync.value;
        final signedIn = account?.signedIn ?? false;
        final tab = settingsTab.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageHeader(title: 'Settings'),
            _Tabs(index: tab, onChanged: (i) => settingsTab.value = i),
            Expanded(
              child: ListView(
                // Each page starts at its top.
                key: ValueKey(tab),
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: tab == 1
                          ? const AiSettings()
                          : tab == 2
                          ? const AgentsSettings()
                          : tab == 3
                          ? const CreditsSettings()
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const GroupTitle('Look', first: true),
                                RowCard(
                                  children: [
                                    SettingRow(
                                      title: 'Appearance',
                                      control: SizedBox(
                                        width: 210,
                                        child: Segmented(
                                          items: const ['Dark', 'Light', 'System'],
                                          index: modes.indexOf(s.appearance).clamp(0, 2),
                                          onChanged: (i) => set('appearance', modes[i]),
                                        ),
                                      ),
                                    ),
                                    _ThemeRow(
                                      title: 'Dark theme',
                                      dark: true,
                                      picked: s.text('darkTheme', defaultDark),
                                      onPick: (name) => set('darkTheme', name),
                                    ),
                                    _ThemeRow(
                                      title: 'Light theme',
                                      dark: false,
                                      picked: s.text('lightTheme', defaultLight),
                                      onPick: (name) => set('lightTheme', name),
                                    ),
                                    SettingRow(
                                      title: 'App text size',
                                      control: NumberStepper(
                                        text: '${s.uiFontSize.round()}',
                                        onLess: s.uiFontSize > 12 ? () => set('uiFontSize', s.uiFontSize - 1) : null,
                                        onMore: s.uiFontSize < 18 ? () => set('uiFontSize', s.uiFontSize + 1) : null,
                                      ),
                                    ),
                                  ],
                                ).rise(),
                                const GroupTitle('Terminal'),
                                RowCard(
                                  children: [
                                    SettingRow(
                                      title: 'Font',
                                      note: 'Any fixed-width font on this ${os.deviceWord}. JetBrains Mono comes with Somme.',
                                      control: SizedBox(
                                        width: 210,
                                        child: WField(
                                          controller: _font,
                                          height: 28,
                                          radius: 8,
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          onSubmitted: (v) => set('fontFamily', v.trim().isEmpty ? 'JetBrains Mono' : v.trim()),
                                        ),
                                      ),
                                    ),
                                    toggle('Use this font for the whole app', 'fontEverywhere'),
                                    SettingRow(
                                      title: 'Text size',
                                      control: NumberStepper(
                                        text: '${s.fontSize.round()}',
                                        onLess: s.fontSize > 8 ? () => set('fontSize', s.fontSize - 1) : null,
                                        onMore: s.fontSize < 28 ? () => set('fontSize', s.fontSize + 1) : null,
                                      ),
                                    ),
                                    SettingRow(
                                      title: 'Line height',
                                      control: NumberStepper(
                                        text: s.lineHeight.toStringAsFixed(2),
                                        onLess: s.lineHeight > 1.0 ? () => set('lineHeight', double.parse((s.lineHeight - .05).toStringAsFixed(2))) : null,
                                        onMore: s.lineHeight < 2.0 ? () => set('lineHeight', double.parse((s.lineHeight + .05).toStringAsFixed(2))) : null,
                                      ),
                                    ),
                                    SettingRow(
                                      title: 'Cursor',
                                      control: SizedBox(
                                        width: 210,
                                        child: Segmented(
                                          items: const ['Block', 'Bar', 'Line'],
                                          index: cursors.indexOf(s.text('cursorShape', 'block')).clamp(0, 2),
                                          onChanged: (i) => set('cursorShape', cursors[i]),
                                        ),
                                      ),
                                    ),
                                    toggle('Blinking cursor', 'cursorBlink'),
                                    toggle('Colors follow the app theme', 'terminalMatchesTheme'),
                                    if (!s.flag('terminalMatchesTheme'))
                                      SettingRow(
                                        title: 'Terminal colors',
                                        control: SizedBox(
                                          width: 210,
                                          child: WSelect<String>(
                                            value: s.text('terminalTheme'),
                                            height: 28,
                                            choices: [for (final name in _termThemes) Choice(name, name)],
                                            onChanged: (v) => set('terminalTheme', v),
                                          ),
                                        ),
                                      ),
                                    toggle(
                                      'Command blocks',
                                      'commandBlocks',
                                      note: 'Each command and what it printed is one block. For terminals opened from now on.',
                                    ),
                                    SettingRow(
                                      title: 'Bell',
                                      note: 'What a terminal does when a program rings its bell.',
                                      control: SizedBox(
                                        width: 210,
                                        child: Segmented(
                                          items: const ['Flash', 'Sound', 'Off'],
                                          index: bells.indexOf(s.text('bell', 'visual')).clamp(0, 2),
                                          onChanged: (i) => set('bell', bells[i]),
                                        ),
                                      ),
                                    ),
                                    SettingRow(
                                      title: 'History kept',
                                      control: SizedBox(
                                        width: 150,
                                        child: WSelect<int>(
                                          value: (s['scrollbackLines'] as num?)?.toInt() ?? 10000,
                                          height: 28,
                                          choices: const [
                                            Choice(1000, '1,000 lines'),
                                            Choice(10000, '10,000 lines'),
                                            Choice(50000, '50,000 lines'),
                                            Choice(100000, '100,000 lines'),
                                          ],
                                          onChanged: (v) => set('scrollbackLines', v),
                                        ),
                                      ),
                                    ),
                                  ],
                                ).rise(1),
                                const GroupTitle('Keyboard and mouse'),
                                RowCard(
                                  children: [
                                    toggle('Copy when text is selected', 'copyOnSelect'),
                                    toggle('Paste with a right click', 'pasteOnRightClick'),
                                    if (os.isMac)
                                      toggle(
                                        'Option is the Meta key',
                                        'optionAsMeta',
                                        note: 'For shortcuts like Option-B in the shell. Turn off to type letters like å with Option.',
                                      ),
                                    toggle('Programs on a server may set the clipboard', 'remoteClipboardWrite'),
                                  ],
                                ).rise(2),
                                const GroupTitle('Files'),
                                RowCard(
                                  children: [
                                    toggle(
                                      'Open files again at the start',
                                      'reopenFiles',
                                      note: 'The files you had open in tabs when you last quit, new ones not saved yet too.',
                                    ),
                                    // The Mac app says by itself what it opens.
                                    if (OpenWith.asks)
                                      toggle(
                                        'Show in Open With',
                                        'openWith',
                                        note:
                                            'Lists Somme under Open With for text files, and adds Open with Somme to folders. '
                                            'Only for your user. Turning it off takes them out again.',
                                      ),
                                  ],
                                ).rise(3),
                                const VoiceSettings().rise(4),
                                const GroupTitle('Safety'),
                                RowCard(
                                  children: [
                                    SettingRow(
                                      title: 'Lock when not used for',
                                      control: SizedBox(
                                        width: 150,
                                        child: WSelect<int>(
                                          value: (s['autoLockMinutes'] as num?)?.toInt() ?? 0,
                                          height: 28,
                                          choices: const [
                                            Choice(0, 'Never'),
                                            Choice(1, '1 minute'),
                                            Choice(5, '5 minutes'),
                                            Choice(15, '15 minutes'),
                                            Choice(30, '30 minutes'),
                                            Choice(60, '1 hour'),
                                          ],
                                          onChanged: (v) => set('autoLockMinutes', v),
                                        ),
                                      ),
                                    ),
                                    toggle('Ask before closing a tab that is still running', 'confirmCloseTab'),
                                    toggle('Remember the commands you type', 'keepHistory', note: 'To find them again and reuse them.'),
                                    toggle('Save what terminals print', 'logSessions', note: 'Each session is kept as a file you can play back.'),
                                  ],
                                ).rise(4),
                                const GroupTitle('Account'),
                                RowCard(
                                  children: [
                                    SettingRow(
                                      title: signedIn ? (account?.name ?? account?.login ?? 'Signed in') : 'Sync across your devices',
                                      note: signedIn
                                          ? [
                                              if (account?.login != null) '@${account!.login}',
                                              if (sync?.lastError != null)
                                                'Sync has a problem: ${sync!.lastError}'
                                              else if (sync?.enabled ?? false)
                                                'Sync is on',
                                            ].join('  ·  ')
                                          : 'Sign in with GitHub to keep hosts, keys and snippets the same everywhere. They are encrypted before they leave this ${os.deviceWord}.',
                                      control: signedIn
                                          ? Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                WButton(label: 'Sync now', height: 28, onTap: _syncNow),
                                                const SizedBox(width: 8),
                                                WButton(label: 'Sign out', height: 28, onTap: _signOut),
                                              ],
                                            )
                                          : _signingIn
                                          ? WButton(
                                              label: 'Cancel',
                                              height: 28,
                                              onTap: () {
                                                data.cancelSignIn();
                                              },
                                            )
                                          : WButton(label: 'Sign in with GitHub', height: 28, onTap: _signIn),
                                    ),
                                  ],
                                ).rise(5),
                                const GroupTitle('About'),
                                RowCard(
                                  children: [
                                    SettingRow(title: 'Somme', note: 'Version ${core.info.version}', control: const SizedBox.shrink()),
                                    toggle(
                                      'Check for updates',
                                      'checkUpdates',
                                      note: 'Asks GitHub for a new version every few hours. Nothing is downloaded until you choose to update.',
                                    ),
                                    SettingRow(
                                      title: 'Where Somme keeps its files',
                                      note: core.info.dataDir,
                                      control: WButton(label: 'Show', height: 28, onTap: () => launchUrl(Uri.file(core.info.dataDir))),
                                    ),
                                  ],
                                ).rise(6),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.title, required this.control, this.note});
  final String title;
  final String? note;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: t.body.copyWith(height: 1.25)),
                  if (note != null && note!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(note!, style: t.caption.copyWith(height: 1.4)),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            control,
          ],
        ),
      ),
    );
  }
}

/// The pages of the settings, as a row of tabs like a Mac settings window.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.index, required this.onChanged});
  final int index;
  final ValueChanged<int> onChanged;

  static const _tabs = [(LucideIcons.slidersHorizontal, 'General'), (LucideIcons.sparkles, 'AI'), (LucideIcons.bot, 'Agents'), (LucideIcons.heart, 'Credits')];

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (i, (icon, label)) in _tabs.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Pressable(
                radius: 9,
                label: label,
                selected: i == index,
                onTap: () => onChanged(i),
                builder: (context, s) => AnimatedContainer(
                  duration: Motion.fast,
                  width: 74,
                  padding: const EdgeInsets.only(top: 7, bottom: 6),
                  decoration: BoxDecoration(color: i == index ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: BorderRadius.circular(9)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 18, color: i == index ? t.accentText : t.t2),
                      const SizedBox(height: 4),
                      Text(
                        label,
                        style: TextStyle(fontSize: 11.5 * t.uiScale, height: 1.2, color: i == index ? t.tx : t.t2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A row of small previews, one for each theme.
class _ThemeRow extends StatelessWidget {
  const _ThemeRow({required this.title, required this.dark, required this.picked, required this.onPick});
  final String title;
  final bool dark;
  final String picked;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.body.copyWith(height: 1.25)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final theme in appThemes)
                if (theme.dark == dark) _Swatch(theme: theme, picked: theme.name == picked, onTap: () => onPick(theme.name)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.theme, required this.picked, required this.onTap});
  final AppTheme theme;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    Widget bar(double width, Color color) => Container(
      width: width,
      height: 3,
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
    );
    return Pressable(
      onTap: onTap,
      radius: 9,
      pressScale: .97,
      selected: picked,
      label: theme.name,
      builder: (context, s) => SizedBox(
        width: 92,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: Motion.medium,
              curve: Motion.easeOut,
              height: 56,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: picked ? t.accentText : (s.hovered ? t.line2 : t.line), width: picked ? 1.5 : 1),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      color: theme.surface,
                      padding: const EdgeInsets.fromLTRB(5, 8, 5, 0),
                      child: Column(children: [bar(14, theme.primary), bar(14, theme.muted.withValues(alpha: .5)), bar(14, theme.muted.withValues(alpha: .5))]),
                    ),
                    Expanded(
                      child: Container(
                        color: theme.background,
                        padding: const EdgeInsets.fromLTRB(7, 8, 7, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [bar(30, theme.foreground), bar(42, theme.green), bar(22, theme.muted), bar(36, theme.blue)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              theme.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(color: picked ? t.tx : t.t2),
            ),
          ],
        ),
      ),
    );
  }
}
