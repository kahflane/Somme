import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/agents.dart' as ag;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../agents/agents_model.dart';
import '../agents/script_log.dart';
import '../github/github_widgets.dart' show Busy;
import 'ai_settings.dart' show aiModel;
import 'parts.dart';
import 'settings_page.dart';

/// How long ago a time was, in a few words.
String ago(int ms) {
  final seconds = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)).inSeconds;
  if (seconds < 60) return 'just now';
  if (seconds < 3600) return '${seconds ~/ 60} min ago';
  if (seconds < 86400) return '${seconds ~/ 3600} h ago';
  if (seconds < 172800) return '1 day ago';
  return '${seconds ~/ 86400} days ago';
}

/// Settings → Agents: the MCP server agents connect to, the background
/// service, and the guard that checks what they do.
class AgentsSettings extends StatefulWidget {
  const AgentsSettings({super.key});

  @override
  State<AgentsSettings> createState() => _AgentsSettingsState();
}

class _AgentsSettingsState extends State<AgentsSettings> {
  @override
  void initState() {
    super.initState();
    // After this frame: both tell their listeners, which may not be built now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      agentsModel.refresh();
      aiModel.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([core.settings, agentsModel, aiModel]),
      builder: (context, _) {
        final s = core.settings;
        final ready = aiModel.state?.configured ?? false;
        const levels = ['relaxed', 'normal', 'strict'];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingGroup(
              'MCP server',
              first: true,
              note:
                  'Let AI agents, like Claude Code, run scripts on your saved servers through MCP. They reach only servers whose key you already trust, with the passwords and keys saved in Somme. Every script is logged.',
              children: [
                SettingRow(
                  title: 'Let agents run scripts',
                  note: 'Turning it off disconnects every agent and stops the scripts they are running.',
                  control: WSwitch(value: s.flag('agentAccess'), label: 'Let agents run scripts', onChanged: (v) => s.set({'agentAccess': v})),
                ),
                SettingRow(
                  title: 'Keep working when Somme is closed',
                  note:
                      'Starts Somme in the background when you log in, so agents can run scripts while the app is closed. It can unlock only if you chose to remember the master password.',
                  control: WSwitch(value: s.flag('agentService'), label: 'Keep working when Somme is closed', onChanged: (v) => s.set({'agentService': v})),
                ),
                const _AgentSetup(key: Key('agents-setup')),
              ],
            ).rise(),
            SettingGroup(
              'Automations',
              children: [
                SettingRow(
                  title: 'Run schedules when Somme is closed',
                  note:
                      'Starts Somme in the background when you log in, so scheduled automations run while the app is closed. It can unlock only if you chose to remember the master password.',
                  control: WSwitch(
                    value: s.flag('automationService'),
                    label: 'Run schedules when Somme is closed',
                    onChanged: (v) => s.set({'automationService': v, 'automationServiceAsked': true}),
                  ),
                ),
              ],
            ).rise(1),
            SettingGroup(
              'Guard',
              note:
                  'Somme checks every agent command against these rules before it runs. A quick check on this ${os.deviceWord} catches deletes, config changes and production servers, and Jev or your LLM checks every rule.',
              children: [
                if (!ready) const _SetUpAi(),
                Dim(
                  off: !ready,
                  child: const _GuardSetup(key: Key('guard-setup')),
                ),
                Dim(
                  off: !ready,
                  child: SettingRow(
                    title: 'Strictness',
                    note: 'Strict stops more, and asks you more often.',
                    control: SizedBox(
                      width: 230,
                      child: Segmented(
                        items: const ['Relaxed', 'Normal', 'Strict'],
                        index: levels.indexOf(s.text('guardStrictness', 'normal')).clamp(0, 2),
                        onChanged: (i) => s.set({'guardStrictness': levels[i]}),
                      ),
                    ),
                  ),
                ),
              ],
            ).rise(2),
          ],
        );
      },
    );
  }
}

/// Shown over the rules until AI is set up.
class _SetUpAi extends StatelessWidget {
  const _SetUpAi();

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          Icon(LucideIcons.sparkles, size: 16, color: t.t2),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Set up AI to use the guard', style: t.body.copyWith(height: 1.25, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(
                  'The guard needs AI to read your rules. Turn on Use AI and add an LLM or a Jev key in Settings › AI. Until then, only the quick check on this ${os.deviceWord} runs.',
                  style: t.caption.copyWith(height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SetButton('Set up AI', onTap: () => settingsTab.value = 1),
        ],
      ),
    );
  }
}

/// The status, the connect steps and the log button. Redraws as agents work.
class _AgentSetup extends StatelessWidget {
  const _AgentSetup({super.key});

  // It listens for itself: a widget that never changes is not built again
  // when the page around it is.
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: agentsModel, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final t = context.tk;
    final state = agentsModel.state;
    final problem = state?.problem;
    final on = state?.on_ ?? false;
    final (Color dot, String status) = switch ((problem, on, state?.connections ?? 0)) {
      (final String problem, _, _) => (t.bad, problem),
      (_, false, _) => (t.t3, 'Off. Agents can not connect.'),
      (_, true, 0) => (t.ok, 'On. No agent is connected.'),
      (_, true, 1) => (t.ok, 'On. 1 agent is connected.'),
      (_, true, final count) => (t.ok, 'On. $count agents are connected.'),
    };
    final runs = state?.runs ?? 0;
    final last = state?.lastStarted;
    final summary = last == null
        ? 'Agents have not run any scripts yet.'
        : runs == 1
        ? '1 script, ${ago(last)}.'
        : '$runs scripts. The last one ran ${ago(last)}.';
    final (String? service, bool serviceBad) = switch ((state?.serviceProblem, state?.serviceBusy ?? false)) {
      (_, true) => ('Setting up the background service…', false),
      (final String problem, false) => (problem, true),
      _ => ((state?.serviceOn ?? false) ? 'Agents keep working when Somme is closed.' : null, false),
    };
    final connect = ag.agentsConnect();
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.25)),
    );
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: t.caption),
    );
    return Padding(
      padding: formPad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 9),
              Expanded(child: Text(status, style: t.body.copyWith(height: 1.3))),
              if (state?.serviceBusy ?? false) const Busy(),
            ],
          ),
          if (service != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(service, style: t.caption.copyWith(height: 1.4, color: serviceBad ? t.bad : null)),
            ),
          heading('Script log'),
          Row(
            children: [
              Expanded(child: Text(summary, style: t.caption)),
              const SizedBox(width: 12),
              SetButton('Logs', icon: LucideIcons.scrollText, onTap: () => showScriptLog(context)),
            ],
          ),
          heading('Connect Claude Code'),
          hint('Run this in a terminal:'),
          _CodeBox(connect.claude),
          heading('Connect another agent'),
          hint("Add this to the agent's MCP settings:"),
          _CodeBox(connect.json),
        ],
      ),
    );
  }
}

/// Text to paste somewhere else, with a button to copy it.
class _CodeBox extends StatelessWidget {
  const _CodeBox(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 5, 7),
      decoration: BoxDecoration(
        color: t.f1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.line2, width: .5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: SelectableText(text, style: t.code.copyWith(fontSize: 11.5 * t.uiScale, height: 1.45)),
            ),
          ),
          const SizedBox(width: 6),
          WIconButton(
            icon: LucideIcons.copy,
            label: 'Copy',
            size: 26,
            iconSize: 13,
            onTap: () {
              Clipboard.setData(ClipboardData(text: text));
              core.notes.show('Copied');
            },
          ),
        ],
      ),
    );
  }
}

/// The guard's rules, in the user's own words, and a box to try a command
/// against them.
class _GuardSetup extends StatefulWidget {
  const _GuardSetup({super.key});

  @override
  State<_GuardSetup> createState() => _GuardSetupState();
}

class _GuardSetupState extends State<_GuardSetup> {
  final _rules = TextEditingController();
  final _tried = TextEditingController();
  List<ag.GuardRuleDto> _saved = const [];
  bool _checking = false;
  ag.GuardVerdictDto? _verdict;

  @override
  void initState() {
    super.initState();
    try {
      _saved = ag.guardRules();
    } on Object {
      _saved = const [];
    }
    _rules.text = _text(_saved);
  }

  @override
  void dispose() {
    _rules.dispose();
    _tried.dispose();
    super.dispose();
  }

  static String _text(List<ag.GuardRuleDto> rules) => rules.map((rule) => rule.text).join('\n');

  void _took(List<ag.GuardRuleDto> rules, {bool fill = false}) {
    core.settings.load();
    setState(() {
      _saved = rules;
      if (fill) _rules.text = _text(rules);
    });
  }

  void _do(List<ag.GuardRuleDto> Function() work, {bool fill = false}) {
    try {
      _took(work(), fill: fill);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
  }

  /// Checks the typed command against the typed rules, as an agent's would be.
  Future<void> _check() async {
    final command = _tried.text.trim();
    if (command.isEmpty || _checking) return;
    setState(() {
      _checking = true;
      _verdict = null;
    });
    ag.GuardVerdictDto? verdict;
    try {
      verdict = await ag.guardCheck(command: command, rules: _rules.text);
    } on Object catch (e) {
      core.notes.show(sayError(e), bad: true);
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _verdict = verdict;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final changed = _rules.text.trim() != _text(_saved).trim();
    final ai = (core.settings['ai'] as Map?) ?? const {};
    final checksOff = !(ai['on'] == true && ai['guard'] == true);
    final verdict = _verdict;
    final (IconData icon, String word, Color tint) = switch (verdict?.decision) {
      'run' => (LucideIcons.circleCheck, 'Would run.', t.ok),
      'ask' => (LucideIcons.circleQuestionMark, 'Would ask you first.', t.warn),
      _ => (LucideIcons.shieldX, 'Would be blocked.', t.bad),
    };
    return Padding(
      padding: formPad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('What should Somme stop?', style: t.body.copyWith(fontWeight: FontWeight.w600, height: 1.25)),
          const SizedBox(height: 3),
          Text(
            'One rule per line, in your own words. Rules that start with Ask, Confirm or Check with me ask you first. The rest block.',
            style: t.caption.copyWith(height: 1.4),
          ),
          const SizedBox(height: 9),
          WField(
            controller: _rules,
            hint: 'Block all drop, delete or truncate',
            lines: 5,
            radius: 8,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SetButton('Save rules', primary: true, onTap: changed ? () => _do(() => ag.guardSave(text: _rules.text), fill: true) : null),
              SetButton('Use the starting rules', quiet: true, onTap: () => _do(ag.guardReset, fill: true)),
            ],
          ),
          if (_saved.isNotEmpty) const SizedBox(height: 12),
          for (final (i, rule) in _saved.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  Tooltip(
                    message: 'Click to switch Block and Ask',
                    waitDuration: const Duration(milliseconds: 600),
                    child: SizedBox(
                      width: 56,
                      child: WButton(
                        label: rule.asks ? 'Ask' : 'Block',
                        height: 22,
                        radius: 6,
                        expand: true,
                        danger: !rule.asks,
                        onTap: () => _do(() => ag.guardFlip(index: i)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(rule.text, style: t.body.copyWith(height: 1.35))),
                ],
              ),
            ),
          if (checksOff)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Guard checks are off in Settings › AI, so only the quick check runs.', style: t.caption),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: setField(_tried, hint: 'Try a command, like: DROP TABLE users', onSubmitted: (_) => _check()),
              ),
              const SizedBox(width: 8),
              SetButton('Check', icon: LucideIcons.shield, onTap: _checking ? null : _check),
              if (_checking) const Padding(padding: EdgeInsets.only(left: 9), child: Busy()),
            ],
          ),
          AnimatedSize(
            duration: Motion.fast,
            curve: Motion.easeOut,
            alignment: Alignment.topLeft,
            child: verdict == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 10, left: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(icon, size: 14, color: tint),
                            const SizedBox(width: 7),
                            Text(
                              word,
                              style: t.body.copyWith(fontWeight: FontWeight.w600, color: tint, height: 1.25),
                            ),
                          ],
                        ),
                        if (verdict.reason.isNotEmpty) ...[const SizedBox(height: 4), Text(verdict.reason, style: t.body.copyWith(height: 1.4))],
                        const SizedBox(height: 3),
                        Text(verdict.by, style: t.caption),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
