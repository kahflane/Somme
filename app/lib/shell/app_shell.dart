import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitType;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:re_editor/re_editor.dart' show CodeEditorTapRegion;
import 'package:window_manager/window_manager.dart';

import '../core/core.dart';
import '../core/work_tab.dart';
import '../features/editor/editor_actions.dart';
import '../features/editor/editor_pane.dart';
import '../features/devices/computers_page.dart';
import '../features/files/files_page.dart';
import '../features/git/changes.dart';
import '../features/github/github_model.dart';
import '../features/github/github_widgets.dart';
import '../features/github/profile.dart';
import '../features/hosts/hosts_page.dart';
import '../features/library/forwards_page.dart';
import '../features/library/keychain_page.dart';
import '../features/library/known_hosts_page.dart';
import '../features/library/snippets_page.dart';
import '../features/settings/settings_page.dart';
import '../features/terminal/side_panel.dart';
import '../features/terminal/tab_view.dart';
import '../features/automations/automations_page.dart';
import '../features/terminal/term_tab.dart';
import '../features/update/update.dart';
import '../features/vault/vault_screen.dart';
import '../platform/platform_info.dart' as os;
import '../src/rust/api/terminal.dart' as rs;
import '../theme/tokens.dart';
import '../widgets/controls.dart';
import '../widgets/host_icon.dart';
import '../widgets/menu.dart';
import '../widgets/motion.dart';
import '../widgets/pressable.dart';
import '../widgets/surfaces.dart';
import 'rail_item.dart';

export 'rail_item.dart' show SidebarRow;

extension SectionLook on Section {
  String get label => switch (this) {
    Section.hosts => 'Hosts',
    Section.files => 'Files',
    Section.keychain => 'Keychain',
    Section.forwards => 'Port Forwarding',
    Section.snippets => 'Snippets',
    Section.knownHosts => 'Known Hosts',
    Section.computers => 'Your computers',
    Section.automations => 'Automations',
    Section.settings => 'Settings',
  };

  IconData get icon => switch (this) {
    Section.hosts => LucideIcons.server,
    Section.files => LucideIcons.folderTree,
    Section.keychain => LucideIcons.keyRound,
    Section.forwards => LucideIcons.arrowLeftRight,
    Section.snippets => LucideIcons.squareCode,
    Section.knownHosts => LucideIcons.fingerprint,
    Section.computers => LucideIcons.laptop,
    Section.automations => LucideIcons.workflow,
    Section.settings => LucideIcons.settings,
  };
}

/// The app: sidebar, tabs, and the page or terminal.
class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    return CallbackShortcuts(
      bindings: {
        os.appShortcut(LogicalKeyboardKey.keyT): work.openLocal,
        os.appShortcutMore(LogicalKeyboardKey.keyU): () => work.go(Section.automations),
        os.appShortcut(LogicalKeyboardKey.keyN): work.newEditor,
        os.appShortcut(LogicalKeyboardKey.keyO): work.pickFiles,
        // Closes the pane with the keyboard, and the tab with its last pane.
        os.appShortcut(LogicalKeyboardKey.keyW): () => closeFront(context),
        os.appShortcutMore(LogicalKeyboardKey.keyW): () => closeFrontTab(context),
        // The Mac quits from its menu bar.
        if (!os.isMac) os.appShortcut(LogicalKeyboardKey.keyQ): () => ServicesBinding.instance.exitApplication(AppExitType.cancelable),
        os.appShortcut(LogicalKeyboardKey.keyD): () => work.split(Axis.horizontal),
        os.appShortcutMore(LogicalKeyboardKey.keyD): () => work.split(Axis.vertical),
        os.appShortcut(LogicalKeyboardKey.bracketRight): () => work.termTab?.step(1),
        os.appShortcut(LogicalKeyboardKey.bracketLeft): () => work.termTab?.step(-1),
        os.appShortcut(LogicalKeyboardKey.keyI, alt: true): () => work.termTab?.toggleBroadcast(),
        os.appShortcut(LogicalKeyboardKey.keyS, shift: true): toggleSidePanel,
        os.appShortcut(LogicalKeyboardKey.keyP): () => core.palette.value = !core.palette.value,
        os.appShortcut(LogicalKeyboardKey.comma): () => work.go(Section.settings),
        os.appShortcut(LogicalKeyboardKey.keyH, shift: true): () => work.go(Section.hosts),
        os.appShortcut(LogicalKeyboardKey.keyL, shift: true): lockVault,
        const SingleActivator(LogicalKeyboardKey.tab, control: true): () => work.step(1),
        const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => work.step(-1),
        // With Shift held, the bracket keys come in under either name.
        for (final key in const [LogicalKeyboardKey.bracketRight, LogicalKeyboardKey.braceRight]) os.appShortcutMore(key): () => work.step(1),
        for (final key in const [LogicalKeyboardKey.bracketLeft, LogicalKeyboardKey.braceLeft]) os.appShortcutMore(key): () => work.step(-1),
        for (var i = 0; i < 8; i++)
          os.appShortcut(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i)): () {
            if (i < work.tabs.length) work.show(work.tabs[i]);
          },
        // Nine is the last tab, however many there are.
        os.appShortcut(LogicalKeyboardKey.digit9): () {
          if (work.tabs.isNotEmpty) work.show(work.tabs.last);
        },
      },
      child: _ShellFocus(
        child: Row(
          children: [
            const _Sidebar(),
            Expanded(
              child: Column(
                children: [
                  const _TabStrip(),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 0, 8, 8),
                      child: ListenableBuilder(
                        listenable: work,
                        builder: (context, _) => Row(
                          children: [
                            const _TabList(),
                            const _PageList(),
                            Expanded(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Offstage(
                                    offstage: work.active != null,
                                    child: TickerMode(
                                      enabled: work.active == null,
                                      child: AnimatedSwitcher(
                                        duration: Motion.medium,
                                        switchInCurve: Motion.easeOut,
                                        transitionBuilder: (child, animation) => FadeTransition(
                                          opacity: animation,
                                          child: SlideTransition(
                                            position: Tween(begin: const Offset(0, .012), end: Offset.zero).animate(animation),
                                            child: child,
                                          ),
                                        ),
                                        layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                                        child: KeyedSubtree(key: ValueKey(work.section), child: _page(work.section)),
                                      ),
                                    ),
                                  ),
                                  for (final tab in work.tabs)
                                    Offstage(
                                      key: ValueKey(tab.id),
                                      offstage: tab != work.active,
                                      child: TickerMode(
                                        enabled: tab == work.active,
                                        child: _ShowSoftly(
                                          shown: tab == work.active,
                                          child: switch (tab) {
                                            TermTab() => TermTabView(tab: tab, front: tab == work.active),
                                            EditorTab() => EditorPane(group: tab.group, front: tab == work.active, ownTab: true),
                                            ChangesTab() => ChangesView(tab: tab),
                                            _ => const SizedBox.shrink(),
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const _SidePanelSlot(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The pages of saved things ask for the master password first.
  static Widget _page(Section section) => switch (section) {
    Section.hosts => const VaultGate(child: HostsPage()),
    Section.files => const VaultGate(child: FilesPage()),
    Section.keychain => const VaultGate(child: KeychainPage()),
    Section.forwards => const VaultGate(child: ForwardsPage()),
    Section.snippets => const VaultGate(child: SnippetsPage()),
    Section.knownHosts => const VaultGate(child: KnownHostsPage()),
    // The list of computers opens only with the master password.
    Section.computers => const VaultGate(child: ComputersPage()),
    Section.automations => const VaultGate(child: AutomationsPage()),
    Section.settings => const SettingsPage(),
  };
}

/// Locks the vault. Terminals stay as they are.
Future<void> lockVault() async {
  if (!core.vault.unlocked) return;
  final error = await core.vault.lock();
  if (error != null) core.notes.show(error, bad: true);
}

/// Fades a tab in when it comes to the front.
class _ShowSoftly extends StatefulWidget {
  const _ShowSoftly({required this.shown, required this.child});
  final bool shown;
  final Widget child;

  @override
  State<_ShowSoftly> createState() => _ShowSoftlyState();
}

class _ShowSoftlyState extends State<_ShowSoftly> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), value: 1);

  @override
  void didUpdateWidget(_ShowSoftly old) {
    super.didUpdateWidget(old);
    if (widget.shown && !old.shown) _c.forward(from: .35);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: widget.child);
}

// ---------------------------------------------------------------- sidebar

/// The SSH pages: the ones the list beside the rail holds.
const sshPages = [Section.hosts, Section.files, Section.keychain, Section.forwards, Section.snippets, Section.knownHosts];

/// The SSH page looked at last, to go back to.
Section _lastSsh = Section.hosts;

/// The rail: what kind of thing is in front. Terminals, the SSH pages
/// (their list shows beside it), Automations; at the bottom the account
/// and Settings. Holding the pointer on an icon says what it is.
class _Sidebar extends StatelessWidget {
  const _Sidebar();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: fullScreen,
      builder: (context, full, _) => SizedBox(
        width: 70,
        child: Column(
          children: [
            // On the Mac the window buttons sit here, above the rail, at the
            // left of the row of tabs. Dragging here moves the window.
            DragToMoveArea(
              child: SizedBox(height: os.isMac && !full ? 46 : 8, width: double.infinity),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 4, 6),
                child: GlassPanel(
                  padding: const EdgeInsets.all(7),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([core.work, core.vault]),
                    builder: (context, _) {
                      final work = core.work;
                      final page = work.active == null;
                      return Column(
                        children: [
                          SidebarRow(
                            icon: LucideIcons.squareTerminal,
                            label: 'Terminals',
                            hint: 'Your terminals and open files, in tabs.',
                            shortcut: os.appShortcutLabel('T'),
                            selected: !page,
                            onTap: () {
                              final last = work.last ?? work.tabs.lastOrNull;
                              if (last != null) {
                                work.show(last);
                              } else {
                                work.openLocal();
                              }
                            },
                          ),
                          const SizedBox(height: 2),
                          SidebarRow(
                            icon: LucideIcons.server,
                            label: 'SSH',
                            hint: 'Hosts, files, keys, port forwarding, snippets and known hosts.',
                            selected: page && sshPages.contains(work.section),
                            onTap: () => work.go(_lastSsh),
                          ),
                          const SizedBox(height: 2),
                          SidebarRow(
                            icon: Section.computers.icon,
                            label: 'Your computers',
                            hint: 'Open a terminal on your other computers, or let them open one here.',
                            selected: page && work.section == Section.computers,
                            onTap: () => work.go(Section.computers),
                          ),
                          const SizedBox(height: 2),
                          SidebarRow(
                            icon: Section.automations.icon,
                            label: 'Automations',
                            hint: 'Steps Somme runs for you, by hand or on a schedule.',
                            selected: page && work.section == Section.automations,
                            onTap: () => work.go(Section.automations),
                          ),
                          const Spacer(),
                          const _VisitRows(),
                          const UpdateRow(),
                          const _SyncRow(),
                          const _AccountRow(),
                          SidebarRow(
                            icon: Section.settings.icon,
                            label: 'Settings',
                            hint: 'Look, terminals, AI, agents and your account.',
                            quiet: true,
                            selected: page && work.section == Section.settings,
                            onTap: () => work.go(Section.settings),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tabs, down the side, grouped by the folder, server or computer they
/// work in. Pinned tabs come first. It shows while a tab is in front; the
/// top of the window is left free for dragging it.
class _TabList extends StatefulWidget {
  const _TabList();

  @override
  State<_TabList> createState() => _TabListState();
}

class _TabListState extends State<_TabList> {
  /// Each tab's row, to tell which row a dragged tab is over.
  final _rows = <WorkTab, GlobalKey>{};

  /// A tab is dragged over the list: it takes the place of the row it is over.
  void _drag(WorkTab tab, Offset global) {
    final work = core.work;
    for (final MapEntry(key: other, value: key) in _rows.entries) {
      if (other == tab || !work.tabs.contains(other)) continue;
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      if (box.paintBounds.contains(box.globalToLocal(global))) {
        work.move(tab, work.tabs.indexOf(other));
        return;
      }
    }
  }

  /// What a tab is grouped under: its folder, its server or its computer.
  static ({String key, String name, IconData icon}) _groupOf(WorkTab tab) {
    if (tab.pinned) return (key: ' pinned', name: 'Pinned', icon: LucideIcons.pin);
    if (tab is TermTab) {
      final pane = tab.pane;
      final hostId = pane.hostId;
      if (hostId != null) {
        return (key: 'host $hostId', name: core.library.host(hostId)?.label ?? pane.label, icon: LucideIcons.server);
      }
      // A terminal on another of your computers groups under that computer.
      if (pane.deviceId != null) return (key: 'device ${pane.deviceId}', name: pane.label, icon: LucideIcons.laptop);
      if (!pane.local) return (key: 'other ${pane.label}', name: pane.label, icon: LucideIcons.laptop);
      final frame = pane.frame;
      return (key: 'dir ${frame?.cwd}', name: _shortFolder(frame?.cwdShort ?? frame?.cwd ?? '~'), icon: LucideIcons.folder);
    }
    if (tab is EditorTab) {
      final path = tab.group.active?.path;
      if (path == null || !path.contains('/')) return (key: 'files', name: 'Files', icon: LucideIcons.fileCode);
      final dir = path.substring(0, path.lastIndexOf('/'));
      final home = Platform.environment['HOME'];
      final short = home != null && (dir == home || dir.startsWith('$home/')) ? '~${dir.substring(home.length)}' : dir;
      return (key: 'dir $dir', name: _shortFolder(short), icon: LucideIcons.folder);
    }
    if (tab is ChangesTab) return (key: 'dir ${tab.dir}', name: _shortFolder(tab.dir), icon: LucideIcons.folder);
    return (key: 'other', name: 'Other', icon: LucideIcons.layers);
  }

  /// A folder by its last two parts, which tell it apart.
  static String _shortFolder(String path) {
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.length <= 2) return path.isEmpty ? '/' : path;
    return '…/${parts.sublist(parts.length - 2).join('/')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: core.work,
      builder: (context, _) {
        final work = core.work;
        final shown = work.active != null;
        _rows.removeWhere((tab, _) => !work.tabs.contains(tab));
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.easeOut,
          alignment: Alignment.centerLeft,
          child: !shown
              ? const SizedBox(height: double.infinity)
              : SizedBox(
                  width: 228,
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
                              child: Row(
                                children: [
                                  Expanded(child: Text('Terminals', style: t.title)),
                                  const _NewTabButton(),
                                ],
                              ),
                            ),
                            Expanded(
                              child: ListenableBuilder(
                                // A tab that moves to another folder changes group.
                                listenable: Listenable.merge([core.library, ...work.tabs]),
                                builder: (context, _) {
                                  final groups = <String, ({String name, IconData icon, List<WorkTab> tabs})>{};
                                  for (final tab in work.tabs) {
                                    final g = _groupOf(tab);
                                    groups.putIfAbsent(g.key, () => (name: g.name, icon: g.icon, tabs: <WorkTab>[])).tabs.add(tab);
                                  }
                                  return ListView(
                                    padding: const EdgeInsets.fromLTRB(4, 0, 6, 12),
                                    children: [
                                      for (final group in groups.values) ...[
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                                          child: Row(
                                            children: [
                                              Icon(group.icon, size: 12, color: t.t3),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(group.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.captionStrong),
                                              ),
                                            ],
                                          ),
                                        ),
                                        for (final tab in group.tabs)
                                          Padding(
                                            key: _rows.putIfAbsent(tab, GlobalKey.new),
                                            padding: const EdgeInsets.only(bottom: 2),
                                            child: _TabChip(tab: tab, active: tab == work.active, vertical: true, onDrag: (at) => _drag(tab, at)),
                                          ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(width: 1, color: t.line),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// The list beside the rail while an SSH page shows: each page by name, as
/// Wren lists its pages. It slides away for the other pages and terminals.
class _PageList extends StatelessWidget {
  const _PageList();

  static String _hint(Section s) => switch (s) {
    Section.hosts => 'Servers you saved',
    Section.files => 'This computer and your servers',
    Section.keychain => 'SSH keys and logins',
    Section.forwards => 'Ports through SSH',
    Section.snippets => 'Commands to run again',
    Section.knownHosts => 'Server keys you trust',
    _ => '',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.work, core.library]),
      builder: (context, _) {
        final work = core.work;
        final lib = core.library;
        final shown = work.active == null && sshPages.contains(work.section);
        if (shown) _lastSsh = work.section;
        int? count(Section s) => switch (s) {
          Section.hosts => lib.hosts.length,
          Section.keychain => lib.keys.length + lib.identities.length,
          Section.forwards => lib.forwards.where((f) => f.active).length,
          Section.snippets => lib.snippets.length,
          Section.knownHosts => lib.knownHosts.length,
          _ => null,
        };
        return AnimatedSize(
          duration: Motion.medium,
          curve: Motion.easeOut,
          alignment: Alignment.centerLeft,
          child: !shown
              ? const SizedBox(height: double.infinity)
              : SizedBox(
                  width: 214,
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(4, 6, 10, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                                child: Text('SSH', style: t.title),
                              ),
                              for (final s in sshPages)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: NavRow(
                                    icon: s.icon,
                                    label: s.label,
                                    hint: _hint(s),
                                    count: count(s),
                                    selected: work.section == s,
                                    onTap: () => work.go(s),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Container(width: 1, color: t.line),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// A page in the list beside the rail: its icon and name, as Wren's sidebar
/// rows are. The selected one has a soft fill; its font stays the same.
class NavRow extends StatelessWidget {
  const NavRow({super.key, required this.icon, required this.label, this.hint, this.count, this.selected = false, this.onTap});

  final IconData icon;
  final String label;
  final String? hint;
  final int? count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Tooltip(
      message: hint ?? '',
      waitDuration: const Duration(milliseconds: 700),
      child: Pressable(
        onTap: onTap,
        radius: 8,
        selected: selected,
        label: label,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.fast,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: selected ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)), borderRadius: BorderRadius.circular(8)),
          child: Row(
            children: [
              Icon(icon, size: 16, color: t.accentText),
              const SizedBox(width: 9),
              Expanded(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
              ),
              if (count != null && count! > 0) Text('$count', style: t.caption.copyWith(color: t.t3)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether the window fills the screen. macOS then shows the window buttons
/// only when the pointer is at the top, so no room is kept for them.
final fullScreen = ValueNotifier<bool>(false);

class _FullScreenWatch with WindowListener {
  @override
  void onWindowEnterFullScreen() => fullScreen.value = true;

  @override
  void onWindowLeaveFullScreen() => fullScreen.value = false;
}

bool _watching = false;

/// Starts following whether the window fills the screen. Once.
void watchFullScreen() {
  if (_watching) return;
  _watching = true;
  windowManager.addListener(_FullScreenWatch());
  unawaited(windowManager.isFullScreen().then((full) => fullScreen.value = full, onError: (_) {}));
}

/// Terminals the user's other computers have open on this one: an icon
/// for each on the rail, for as long as it is open. Clicking one ends it.
class _VisitRows extends StatelessWidget {
  const _VisitRows();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ValueListenableBuilder(
      valueListenable: core.devices,
      builder: (context, _, _) => AnimatedSize(
        duration: Motion.medium,
        curve: Motion.easeOut,
        alignment: Alignment.bottomCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final visit in core.devices.visits)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: SidebarRow(
                  icon: LucideIcons.monitorSmartphone,
                  label: '${visit.device} is in a terminal here',
                  hint: 'It can run any command on this computer, as you. Click to end it.',
                  onTap: () => core.devices.endVisit(visit.id),
                  badge: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
                  ),
                ).rise(),
              ),
          ],
        ),
      ),
    );
  }
}

/// Who is signed in. It shows their GitHub profile, or the account settings
/// when nobody is.
class _AccountRow extends StatelessWidget {
  const _AccountRow();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.account, github]),
      builder: (context, _) {
        final account = core.account.value;
        final signedIn = account != null && account.signedIn;
        final login = (signedIn ? account.login : null) ?? (github.fake ? GitHubHub.fakeLogin : null);
        return SidebarRow(
          icon: LucideIcons.circleUser,
          label: login == null ? 'Sign in' : '@$login',
          hint: login == null ? 'Sign in with GitHub to keep hosts, keys and themes the same on your computers.' : 'Your GitHub profile.',
          quiet: true,
          leading: login == null ? null : GhAvatar(signedIn ? account.avatarUrl : null, size: 20),
          onTap: () => login == null ? core.openSettings('Account') : showProfile(context, login),
        );
      },
    );
  }
}

/// How sync is going, when the user is signed in.
class _SyncRow extends StatelessWidget {
  const _SyncRow();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.sync, core.account]),
      builder: (context, _) {
        final sync = core.sync.value;
        final account = core.account.value;
        if (account == null || !account.signedIn || sync == null || !sync.enabled) return const SizedBox.shrink();
        final bad = sync.lastError != null;
        return SidebarRow(
          icon: bad ? LucideIcons.cloudOff : LucideIcons.cloud,
          label: sync.syncing ? 'Syncing' : (bad ? 'Sync has a problem' : 'Synced'),
          hint: bad ? sync.lastError : 'Hosts, keys, snippets and themes are the same on your computers.',
          quiet: true,
          color: bad ? t.warn : null,
          leading: sync.syncing ? const PulseDot(size: 7) : null,
          onTap: () => core.openSettings('Account'),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- tabs

class _TabStrip extends StatefulWidget {
  const _TabStrip();

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: os.isMac ? 46 : 42,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DragToMoveArea(child: SizedBox.expand()),
          ValueListenableBuilder(
            valueListenable: fullScreen,
            builder: (context, full, child) => AnimatedPadding(
              duration: Motion.medium,
              curve: Motion.easeOut,
              padding: EdgeInsets.only(left: os.isMac && !full ? 14 : 0),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 8, 8, 6),
              child: ListenableBuilder(
                listenable: core.work,
                builder: (context, _) {
                  final work = core.work;
                  return Builder(
                    builder: (context) {
                      return Row(
                        children: [
                          // The tabs are down the side. The top is left free
                          // for dragging the window, but for these buttons.
                          const Spacer(),
                          if (work.termTab case final terms?) ...[_GitHubButtons(tab: terms), _GraphButton(tab: terms), const _PanesButton()],
                          if (work.pane != null && !work.pane!.replay)
                            ListenableBuilder(
                              listenable: core.settings,
                              builder: (context, _) => WIconButton(
                                icon: LucideIcons.panelRight,
                                label: 'Side panel (${os.appShortcutLabel('S', shift: true)})',
                                size: 30,
                                iconSize: 14,
                                active: core.settings.flag('sidePanel'),
                                onTap: toggleSidePanel,
                              ),
                            ),
                          const SizedBox(width: 6),
                          WIconButton(
                            icon: LucideIcons.search,
                            label: 'Search hosts, files, commands and settings (${os.appShortcutLabel('P')})',
                            size: 30,
                            iconSize: 14,
                            onTap: () => core.palette.value = true,
                          ),
                          ListenableBuilder(
                            listenable: core.vault,
                            builder: (context, _) => core.vault.unlocked
                                ? WIconButton(
                                    icon: LucideIcons.lock,
                                    label: 'Lock the vault. Terminals keep running (${os.appShortcutLabel('L', shift: true)})',
                                    size: 30,
                                    iconSize: 14,
                                    onTap: lockVault,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the commit graph beside the terminals. It shows for a shell on
/// this computer that is in a git repo. Signed out it stays in view but
/// can't be used, so it is clear what signing in brings.
class _GraphButton extends StatelessWidget {
  const _GraphButton({required this.tab});
  final TermTab tab;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([tab, core.account]),
      builder: (context, _) {
        final shown = tab.graph != null;
        if (!shown && tab.gitDir == null) return const SizedBox.shrink();
        final signedIn = core.account.value?.signedIn ?? false;
        return WIconButton(
          icon: LucideIcons.gitGraph,
          label: signedIn || shown ? 'Commit graph' : 'Sign in with GitHub to use this (Settings › Account)',
          size: 30,
          iconSize: 14,
          active: shown,
          onTap: signedIn || shown ? tab.toggleGraph : null,
        );
      },
    );
  }
}

/// Open the pull requests or the issues of the GitHub repository the front
/// shell is in, each with how many are open. Signed out they stay in view
/// but can't be used.
class _GitHubButtons extends StatefulWidget {
  const _GitHubButtons({required this.tab});
  final TermTab tab;

  @override
  State<_GitHubButtons> createState() => _GitHubButtonsState();
}

class _GitHubButtonsState extends State<_GitHubButtons> {
  Timer? _watch;

  bool get _signedIn => (core.account.value?.signedIn ?? false) || github.fake;

  @override
  void initState() {
    super.initState();
    // Each look is cheap: GitHub is only asked when the numbers are missing or old.
    _watch = Timer.periodic(const Duration(seconds: 5), (_) => _ask());
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  void _ask() {
    final repo = widget.tab.repo;
    if (repo != null && _signedIn) github.refresh(repo);
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    return ListenableBuilder(
      listenable: Listenable.merge([tab, core.account, github]),
      builder: (context, _) {
        final repo = tab.repo;
        if (repo == null) return const SizedBox.shrink();
        if (!_signedIn) {
          const why = 'Sign in with GitHub to use this (Settings › Account)';
          return const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _CountButton(icon: LucideIcons.gitPullRequest, label: why),
              _CountButton(icon: LucideIcons.circleDot, label: why),
            ],
          );
        }
        _ask();
        final summary = github.summary(repo);
        final name = repoName(summary?.repo ?? repo);
        final shown = tab.github?.kind;
        String tip(int? count, String one) => count == null ? 'Open ${one}s in $name' : '$count open ${count == 1 ? one : '${one}s'} in $name';
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CountButton(
              icon: LucideIcons.gitPullRequest,
              label: tip(summary?.pulls, 'pull request'),
              count: summary?.pulls,
              active: shown == GhKind.pulls,
              onTap: () => tab.toggleGitHub(GhKind.pulls),
            ),
            _CountButton(
              icon: LucideIcons.circleDot,
              label: tip(summary?.issues, 'issue'),
              count: summary?.issues,
              active: shown == GhKind.issues,
              onTap: () => tab.toggleGitHub(GhKind.issues),
            ),
          ],
        );
      },
    );
  }
}

/// An icon with a number beside it, for the tab bar.
class _CountButton extends StatelessWidget {
  const _CountButton({required this.icon, required this.label, this.count, this.active = false, this.onTap});
  final IconData icon;
  final String label;
  final int? count;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final number = count;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: Pressable(
        onTap: onTap,
        pressScale: .94,
        label: label,
        builder: (context, s) {
          final on = (s.hovered && onTap != null) || active;
          return AnimatedContainer(
            duration: Motion.fast,
            height: 30,
            constraints: const BoxConstraints(minWidth: 30),
            padding: EdgeInsets.symmetric(horizontal: number != null && number > 0 ? 8 : 0),
            decoration: BoxDecoration(color: on ? t.f2 : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: on ? t.tx : (onTap == null ? t.t3 : t.t2)),
                if (number != null && number > 0) ...[
                  const SizedBox(width: 5),
                  Text(
                    number > 999 ? '999+' : '$number',
                    style: t.caption.copyWith(color: on ? t.tx : t.t2, height: 1.2, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Keeps the app's shortcuts alive. When nothing in the window has the
/// keyboard, as after a click on a button, the shell takes it, so keys
/// like the one for a new tab still reach it.
class _ShellFocus extends StatefulWidget {
  const _ShellFocus({required this.child});
  final Widget child;

  @override
  State<_ShellFocus> createState() => _ShellFocusState();
}

class _ShellFocusState extends State<_ShellFocus> {
  final _node = FocusNode(debugLabel: 'app shell', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_moved);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_moved);
    _node.dispose();
    super.dispose();
  }

  void _moved() {
    if (!mounted) return;
    final now = FocusManager.instance.primaryFocus;
    // The keyboard fell back to the window itself: no field, no terminal.
    if (now != null && now == _node.enclosingScope) _node.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    autofocus: true,
    // A click on a button elsewhere in the window must not take the
    // keyboard away from the code editor, as it does not from a terminal.
    // Something that wants the keyboard takes it by itself.
    child: CodeEditorTapRegion(child: widget.child),
  );
}

/// Shows or hides the panel beside the terminals.
void toggleSidePanel() => core.settings.set({'sidePanel': !core.settings.flag('sidePanel')});

/// The panel beside the terminal in front. It follows the pane with the
/// keyboard. A played-back log gets none.
class _SidePanelSlot extends StatelessWidget {
  const _SidePanelSlot();

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    // The tab in front can change, and so can the pane picked in it.
    return ListenableBuilder(
      listenable: work,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([core.settings, ?work.termTab?.shape]),
        builder: (context, _) {
          final pane = work.pane;
          if (pane == null || pane.replay || !core.settings.flag('sidePanel')) return const SizedBox.shrink();
          // The room is taken at once, so the terminal is sized one time.
          // Only the panel itself slides in.
          return Padding(
            padding: const EdgeInsets.only(left: 6),
            child: SidePanel(term: pane).animate().fadeIn(duration: Motion.medium).moveX(begin: 14, end: 0, duration: Motion.medium, curve: Motion.easeOut),
          );
        },
      ),
    );
  }
}

/// Closes a tab. Asks first when its terminals are still connected, if the
/// setting says to.
Future<void> askToClose(BuildContext context, WorkTab tab) async {
  final work = core.work;
  if (work.hasChanges(tab)) {
    final yes = await confirm(
      context,
      title: 'Close this tab without saving?',
      text: 'Files open in it have changes that are not saved. They will be lost.',
      action: 'Close Without Saving',
    );
    if (!yes) return;
    if (!context.mounted) return;
  }
  if (core.settings.flag('confirmCloseTab') && work.isRunning(tab)) {
    final yes = await confirm(
      context,
      title: 'Close this tab?',
      text: 'The sessions in this tab are still connected. They will be disconnected.',
      action: 'Close',
    );
    if (!yes) return;
  }
  work.close(tab);
}

/// Closes what is in front in the tab in front: the terminal with the
/// keyboard, or the file shown in an editor tab. The tab goes with its last.
void closeFront(BuildContext context) {
  final work = core.work;
  final tab = work.active;
  if (tab is TermTab && tab.panes.length > 1) {
    work.closePane(tab.pane);
  } else if (tab is EditorTab && tab.group.files.length > 1) {
    closeFiles(tab.group, [tab.group.active!]);
  } else {
    closeFrontTab(context);
  }
}

/// Closes the tab in front, or the window when a page is in front. A
/// pinned tab closes only from its own menu.
void closeFrontTab(BuildContext context) {
  final tab = core.work.active;
  if (tab == null) {
    // A test's window is not its own to close.
    if (!core.testing) windowManager.close();
  } else if (!tab.pinned) {
    askToClose(context, tab);
  }
}

/// Opens the menu of what a new tab can hold.
class _NewTabButton extends StatelessWidget {
  const _NewTabButton();

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    return Builder(
      builder: (context) => WIconButton(
        icon: LucideIcons.plus,
        label: 'New tab',
        size: 30,
        iconSize: 15,
        onTap: () => showPopMenuBelow(
          context,
          width: 216,
          items: [
            MenuEntry('Local Terminal', icon: LucideIcons.squareTerminal, hint: os.appShortcutLabel('T'), onTap: work.openLocal),
            // A terminal on another of your computers, in one click.
            for (final d in core.devices.others)
              MenuEntry('Terminal on ${d.name}', icon: d.os == 'macos' ? LucideIcons.laptop : LucideIcons.monitor, onTap: () => work.openDevice(d.id, d.name)),
            MenuEntry('Text Editor', icon: LucideIcons.filePen, hint: os.appShortcutLabel('N'), onTap: work.newEditor),
            MenuEntry('Open File…', icon: LucideIcons.folderOpen, hint: os.appShortcutLabel('O'), onTap: work.pickFiles),
          ],
        ),
      ),
    );
  }
}

/// Opens the menu for cutting the tab in front into panes.
class _PanesButton extends StatelessWidget {
  const _PanesButton();

  @override
  Widget build(BuildContext context) {
    final work = core.work;
    return Builder(
      builder: (context) => WIconButton(
        icon: LucideIcons.columns2,
        label: 'Split and broadcast',
        size: 30,
        iconSize: 14,
        onTap: () {
          final tab = work.termTab;
          if (tab == null) return;
          showPopMenuBelow(
            context,
            width: 236,
            items: [
              MenuEntry('Split Right', icon: LucideIcons.columns2, hint: os.appShortcutLabel('D'), onTap: () => work.split(Axis.horizontal)),
              MenuEntry('Split Left', icon: LucideIcons.columns2, onTap: () => work.split(Axis.horizontal, before: true)),
              MenuEntry('Split Down', icon: LucideIcons.rows2, hint: os.appShortcutMoreLabel('D'), onTap: () => work.split(Axis.vertical)),
              MenuEntry('Split Up', icon: LucideIcons.rows2, onTap: () => work.split(Axis.vertical, before: true)),
              MenuEntry.divider,
              MenuEntry(
                'Broadcast Input',
                icon: LucideIcons.radioTower,
                hint: os.appShortcutLabel('I', alt: true),
                checked: tab.broadcast,
                onTap: tab.toggleBroadcast,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabChip extends StatefulWidget {
  const _TabChip({required this.tab, required this.active, required this.onDrag, this.vertical = false});
  final WorkTab tab;
  final bool active;

  /// A row in the list down the side, not a tab along the top.
  final bool vertical;

  /// The tab is dragged along the row. It is told where the mouse is.
  final ValueChanged<Offset> onDrag;

  @override
  State<_TabChip> createState() => _TabChipState();
}

class _TabChipState extends State<_TabChip> {
  WorkTab get tab => widget.tab;

  /// Set while the name is being typed.
  TextEditingController? _name;
  final _nameFocus = FocusNode();

  /// Where the mouse went down, and whether it has moved far enough since
  /// to be dragging the tab to a new place.
  Offset? _downAt;
  bool _dragging = false;

  void _drop() {
    _downAt = null;
    if (_dragging) setState(() => _dragging = false);
  }

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus && _name != null) _endRename(save: true);
    });
    tab.renameAsk.addListener(_rename);
  }

  @override
  void didUpdateWidget(_TabChip old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      old.tab.renameAsk.removeListener(_rename);
      widget.tab.renameAsk.addListener(_rename);
    }
  }

  @override
  void dispose() {
    tab.renameAsk.removeListener(_rename);
    _name?.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _rename() {
    if (!mounted || _name != null) return;
    final text = tab.title;
    setState(() {
      _name = TextEditingController(text: text)..selection = TextSelection(baseOffset: 0, extentOffset: text.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nameFocus.requestFocus();
    });
  }

  void _endRename({required bool save}) {
    final box = _name;
    if (box == null) return;
    if (save) tab.rename(box.text);
    setState(() => _name = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => box.dispose());
  }

  void _menu(BuildContext context, Offset at) {
    final work = core.work;
    final tab = this.tab;
    final here = work.tabs.indexOf(tab);
    // Pinned tabs stay, and so do tabs with changes that are not saved, so
    // nothing typed is lost.
    void closeWhere(bool Function(int i) pick) {
      final all = [...work.tabs];
      final front = work.active;
      for (var i = 0; i < all.length; i++) {
        if (pick(i) && !all[i].pinned && !work.hasChanges(all[i])) work.close(all[i]);
      }
      // The tab in front stays there. When it closed, this one comes forward.
      if (front == null) return;
      if (work.tabs.contains(front)) {
        work.show(front);
      } else if (work.tabs.contains(tab)) {
        work.show(tab);
      }
    }

    // Whether a tab that can close is on that side: pinned ones stay.
    final left = work.tabs.take(here).any((t) => !t.pinned), right = work.tabs.skip(here + 1).any((t) => !t.pinned);
    showPopMenu(
      context,
      at: at,
      width: 232,
      items: [
        MenuEntry('Rename…', icon: LucideIcons.pencil, onTap: _rename),
        if (tab.name != null) MenuEntry('Use Automatic Name', icon: LucideIcons.rotateCcw, onTap: () => tab.rename('')),
        MenuEntry(tab.pinned ? 'Unpin Tab' : 'Pin Tab', icon: tab.pinned ? LucideIcons.pinOff : LucideIcons.pin, onTap: () => work.togglePin(tab)),
        if (tab is TermTab) ...[
          MenuEntry.divider,
          MenuEntry('Split Right', icon: LucideIcons.columns2, hint: os.appShortcutLabel('D'), onTap: () => (work..show(tab)).split(Axis.horizontal)),
          MenuEntry('Split Down', icon: LucideIcons.rows2, hint: os.appShortcutMoreLabel('D'), onTap: () => (work..show(tab)).split(Axis.vertical)),
          MenuEntry(
            'Broadcast Input',
            icon: LucideIcons.radioTower,
            hint: os.appShortcutLabel('I', alt: true),
            checked: tab.broadcast,
            onTap: tab.toggleBroadcast,
          ),
          MenuEntry(
            'Clear',
            icon: LucideIcons.eraser,
            onTap: () => rs.termClear(id: tab.pane.id),
          ),
        ],
        MenuEntry.divider,
        MenuEntry('Close Tab', icon: LucideIcons.x, hint: os.appShortcutMoreLabel('W'), onTap: () => askToClose(context, tab)),
        MenuEntry('Close Other Tabs', onTap: left || right ? () => closeWhere((i) => i != here) : null),
        MenuEntry('Close Tabs to the Left', onTap: left ? () => closeWhere((i) => i < here) : null),
        MenuEntry('Close Tabs to the Right', onTap: right ? () => closeWhere((i) => i > here) : null),
        MenuEntry('Close All Tabs', onTap: left || right || !tab.pinned ? () => closeWhere((_) => true) : null),
      ],
    );
  }

  /// A tab's name in the list down the side. Its folder is the group's
  /// name, so a terminal says what runs in it instead.
  static String _rowTitle(WorkTab tab) {
    if (tab.name != null || tab is! TermTab) return tab.title;
    final pane = tab.pane;
    final frame = pane.frame;
    final running = frame?.blocks.where((block) => block.phase == rs.BlockPhase.running).lastOrNull?.command.trim();
    if (running != null && running.isNotEmpty) return running;
    if (tab.panes.length > 1) return '${tab.panes.length} terminals';
    if (!pane.local) return 'Terminal';
    final title = frame?.title ?? '';
    // A shell's own title is mostly its folder, which the group shows.
    if (title.isEmpty || title == frame?.cwdShort || title == frame?.cwd || title.contains('/') || title == '~') return 'Terminal';
    return title;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final active = widget.active;
    return Listener(
      onPointerDown: (e) {
        // A pinned tab closes only from its menu.
        if (e.buttons & kMiddleMouseButton != 0 && !tab.pinned) askToClose(context, tab);
        if (e.buttons & kSecondaryMouseButton != 0) _menu(context, e.position);
        if (e.buttons == kPrimaryButton && _name == null) _downAt = e.position;
      },
      // Dragging a tab along the row moves it. A click that slips a little
      // is still a click.
      onPointerMove: (e) {
        final from = _downAt;
        if (from == null || e.buttons & kPrimaryButton == 0) return;
        if (!_dragging) {
          final moved = widget.vertical ? (e.position.dy - from.dy).abs() : (e.position.dx - from.dx).abs();
          if (moved < 8) return;
          setState(() => _dragging = true);
        }
        widget.onDrag(e.position);
      },
      onPointerUp: (_) => _drop(),
      onPointerCancel: (_) => _drop(),
      child: GestureDetector(
        onDoubleTap: _rename,
        child: Pressable(
          onTap: () => core.work.show(tab),
          radius: 8,
          selected: active,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            height: 30,
            padding: EdgeInsets.only(left: 9, right: tab.pinned ? 8 : 4),
            // Every tab has a shape of its own, so the row reads as tabs; the
            // one in front is lifted off the window.
            decoration: BoxDecoration(
              // In the list down the side only the one in front has a shape.
              color: active || _dragging ? t.card : (s.hovered ? t.f2 : (widget.vertical ? t.f1.withValues(alpha: 0) : t.f1)),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: active || _dragging ? t.cardRim : (widget.vertical ? t.line.withValues(alpha: 0) : t.line)),
              boxShadow: active || _dragging
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: t.dark ? .32 : .08),
                        blurRadius: 6,
                        offset: const Offset(0, 1.5),
                      ),
                    ]
                  : const [],
            ),
            child: ListenableBuilder(
              listenable: tab,
              builder: (context, _) {
                final tab = this.tab;
                final pane = tab is TermTab ? tab.pane : null;
                final Widget mark = pane == null
                    ? Icon(
                        tab is ChangesTab ? (tab.commit != null ? LucideIcons.gitCommitHorizontal : LucideIcons.fileDiff) : LucideIcons.fileCode,
                        size: 13,
                        color: active ? t.accentText : t.t2,
                      )
                    : switch (pane.frame?.status) {
                        rs.StatusKind.connecting => const PulseDot(size: 7),
                        rs.StatusKind.failed => Icon(LucideIcons.circleAlert, size: 13, color: t.bad),
                        rs.StatusKind.closed => Icon(LucideIcons.circleOff, size: 13, color: t.t3),
                        _ => switch (pane.hostId == null ? null : core.library.host(pane.hostId)) {
                          final host? => HostGlyph(host, size: 13, plain: active ? t.accentText : t.t2),
                          null => Icon(pane.local ? LucideIcons.terminal : LucideIcons.server, size: 13, color: active ? t.accentText : t.t2),
                        },
                      };
                final style = t.label.copyWith(color: active || s.hovered ? t.tx : t.t2, fontWeight: FontWeight.w400);
                final name = _name;
                return Row(
                  children: [
                    SizedBox(width: 14, child: Center(child: mark)),
                    if (tab is TermTab && tab.broadcast) ...[
                      const SizedBox(width: 6),
                      Tooltip(
                        message: 'What you type goes to every pane',
                        child: Icon(LucideIcons.radioTower, size: 12, color: t.warn),
                      ),
                    ],
                    const SizedBox(width: 7),
                    Expanded(
                      child: name != null
                          ? Focus(
                              onKeyEvent: (_, e) {
                                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                                  _endRename(save: false);
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: TextField(
                                controller: name,
                                focusNode: _nameFocus,
                                style: style.copyWith(color: t.tx),
                                cursorColor: t.accent,
                                cursorWidth: 1.5,
                                decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none, hintText: 'Tab name'),
                                onSubmitted: (_) => _endRename(save: true),
                              ),
                            )
                          : Text(
                              widget.vertical ? _rowTitle(tab) : tab.title,
                              maxLines: 1,
                              overflow: widget.vertical ? TextOverflow.ellipsis : TextOverflow.fade,
                              softWrap: false,
                              style: style,
                            ),
                    ),
                    if (tab.pinned)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 2),
                        child: Icon(LucideIcons.pin, size: 11, color: t.t3),
                      ),
                    // A file in the tab has changes that are not saved yet.
                    if (tab is EditorTab && tab.group.files.any((file) => file.dirty && !file.scratch))
                      Padding(
                        padding: const EdgeInsets.only(left: 5, right: 3),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: t.t2, shape: BoxShape.circle),
                        ),
                      ),
                    // A pinned tab has no close button: it closes from its menu.
                    if (!tab.pinned)
                      AnimatedOpacity(
                        opacity: active || s.hovered ? 1 : 0,
                        duration: Motion.fast,
                        child: WIconButton(icon: LucideIcons.x, label: 'Close', size: 20, iconSize: 12, onTap: () => askToClose(context, tab)),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The top of a page: its name on the left, its buttons on the right.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.note, this.actions = const []});
  final String title;
  final String? note;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 12),
      child: Row(
        children: [
          Text(title, style: t.largeTitle.copyWith(fontSize: 20 * t.uiScale)),
          if (note != null) ...[
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(note!, style: t.small),
            ),
          ],
          const Spacer(),
          for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), a],
        ],
      ),
    );
  }
}

/// What a page shows when it has nothing to list yet.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.text, this.actions = const []});
  final IconData icon;
  final String title, text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphTile(icon: icon, size: 52).pop(origin: Alignment.center),
            const SizedBox(height: 14),
            Text(title, style: t.title).rise(1),
            const SizedBox(height: 4),
            Text(text, textAlign: TextAlign.center, style: t.small.copyWith(height: 1.45)).rise(2),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 8), a],
                ],
              ).rise(3),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks before something that cannot be undone. True when the user agreed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String cancel = 'Cancel',
  bool danger = true,
}) async {
  final t = context.tk;
  final yes = await showSheet<bool>(
    context,
    width: 360,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: t.title),
          const SizedBox(height: 5),
          Text(text, style: t.small.copyWith(height: 1.45)),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              WButton(label: cancel, height: 28, onTap: () => Navigator.of(context).pop(false)),
              const SizedBox(width: 8),
              WButton(label: action, height: 28, danger: danger, primary: !danger, onTap: () => Navigator.of(context).pop(true)),
            ],
          ),
        ],
      ),
    ),
  );
  return yes ?? false;
}
