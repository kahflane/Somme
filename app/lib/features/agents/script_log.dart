import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../src/rust/api/agents.dart' as ag;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/menu.dart';
import '../../widgets/pressable.dart';
import 'agents_model.dart';

/// Opens the list of every script agents ran, with what each printed.
Future<void> showScriptLog(BuildContext context) => showSheet<void>(context, width: 820, builder: (context) => const _ScriptLog());

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A time on this computer's clock, like `Dec 13, 06:41:09`.
String _when(int ms) {
  final at = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[at.month - 1]} ${at.day}, ${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

String _firstLine(String script) {
  for (final line in script.split('\n')) {
    if (line.trim().isNotEmpty) return line.trim();
  }
  return '';
}

String? _took(ag.AgentRunDto run) {
  final ended = run.ended;
  return ended == null ? null : '${((ended - run.started) / 1000).toStringAsFixed(1)} s';
}

(IconData, Color) _look(ag.RunOutcome outcome, Tokens t) => switch (outcome) {
  ag.RunOutcome.running => (LucideIcons.loaderCircle, t.accentText),
  ag.RunOutcome.unknown => (LucideIcons.circleQuestionMark, t.t3),
  ag.RunOutcome.blocked => (LucideIcons.shieldX, t.bad),
  ag.RunOutcome.failed => (LucideIcons.circleAlert, t.bad),
  ag.RunOutcome.timedOut => (LucideIcons.clock, t.warn),
  ag.RunOutcome.error => (LucideIcons.circleX, t.bad),
  ag.RunOutcome.ok => (LucideIcons.circleCheck, t.ok),
};

class _ScriptLog extends StatefulWidget {
  const _ScriptLog();

  @override
  State<_ScriptLog> createState() => _ScriptLogState();
}

class _ScriptLogState extends State<_ScriptLog> {
  final _filter = TextEditingController();

  /// The run whose details show.
  String? _open;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    // A running script's end shows up as soon as it comes.
    return ListenableBuilder(
      listenable: agentsModel,
      builder: (context, _) {
        var all = const <ag.AgentRunDto>[];
        try {
          all = ag.agentsRuns();
        } on Object {
          all = const [];
        }
        final words = _filter.text.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
        final runs = [
          for (final run in all)
            if (words.every((word) => '${run.hostName}\n${run.agent}\n${run.script}'.toLowerCase().contains(word))) run,
        ];
        final count = runs.length == all.length ? (all.length == 1 ? '1 run' : '${all.length} runs') : '${runs.length} of ${all.length} runs';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Text('Script log', style: t.title),
                  const SizedBox(width: 10),
                  Text(count, style: t.caption),
                  const Spacer(),
                  SizedBox(
                    width: 280,
                    child: WField(
                      controller: _filter,
                      hint: 'Filter by server, agent or script',
                      height: 28,
                      radius: 8,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 6),
                  WIconButton(icon: LucideIcons.x, label: 'Close', onTap: () => Navigator.of(context).pop()),
                ],
              ),
            ),
            Container(height: .5, color: t.line),
            if (runs.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 30, 18, 34),
                child: Center(child: Text(all.isEmpty ? 'Agents have not run any scripts yet.' : 'No run fits that.', style: t.small)),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: runs.length,
                  itemBuilder: (context, index) {
                    final run = runs[index];
                    return _RunRow(
                      key: ValueKey(run.id),
                      run: run,
                      open: _open == run.id,
                      onTap: () => setState(() => _open = _open == run.id ? null : run.id),
                    );
                  },
                ),
              ),
            Container(height: .5, color: t.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
              child: Text(
                'Kept in ${agentsModel.state?.logPath ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(color: t.t3),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({super.key, required this.run, required this.open, required this.onTap});
  final ag.AgentRunDto run;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final (icon, tint) = _look(run.outcome, t);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Pressable(
          radius: 0,
          onTap: onTap,
          builder: (context, s) => AnimatedContainer(
            duration: Motion.fast,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            color: open ? t.f2 : (s.hovered ? t.f1 : t.f1.withValues(alpha: 0)),
            child: Row(
              children: [
                Icon(icon, size: 14, color: tint),
                const SizedBox(width: 7),
                SizedBox(
                  width: 86,
                  child: Text(
                    run.word,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: tint),
                  ),
                ),
                SizedBox(width: 122, child: Text(_when(run.started), maxLines: 1, style: t.caption)),
                SizedBox(
                  width: 130,
                  child: Text(run.hostName, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body.copyWith(height: 1.2)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _firstLine(run.script),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.code.copyWith(fontSize: 11.5 * t.uiScale, height: 1.2),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: Text(run.agent, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                ),
                SizedBox(
                  width: 52,
                  child: Text(_took(run) ?? '', textAlign: TextAlign.right, maxLines: 1, style: t.caption),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.rise,
          curve: Motion.easeOut,
          alignment: Alignment.topCenter,
          child: open ? _RunDetails(run: run) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _RunDetails extends StatelessWidget {
  const _RunDetails({required this.run});
  final ag.AgentRunDto run;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final took = _took(run);
    Widget fact(String name, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 86, child: Text(name, style: t.caption)),
          Expanded(child: SelectableText(value, style: t.body.copyWith(height: 1.4))),
        ],
      ),
    );
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 5),
      child: Text(text, style: t.caption.copyWith(fontWeight: FontWeight.w600, letterSpacing: .4)),
    );
    Widget code(String text) => Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 240),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: t.f1, borderRadius: BorderRadius.circular(8)),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: TextStyle(fontFamily: t.mono, fontFamilyFallback: os.monoFontFallback, fontSize: 11.5 * t.uiScale, height: 1.45, color: t.tx),
        ),
      ),
    );
    final ended = run.ended;
    return Container(
      color: t.f1.withValues(alpha: t.f1.a * .5),
      padding: const EdgeInsets.fromLTRB(43, 10, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (run.sentence.isNotEmpty) fact('Result', run.sentence),
          if (run.guard != null) fact('Guard', run.guard!),
          fact('Server', '${run.hostName} (${run.hostAddress})'),
          fact('Agent', run.agent),
          fact('Started', _when(run.started)),
          if (ended != null) fact('Ended', _when(ended)),
          if (took != null) fact('Took', took),
          fact('Time limit', '${run.timeoutSeconds} s'),
          fact('Run id', run.id),
          Row(
            children: [
              Expanded(child: label('SCRIPT')),
              WButton(
                label: 'Copy',
                icon: LucideIcons.copy,
                height: 24,
                outlined: true,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: run.script));
                  core.notes.show('Copied the script');
                },
              ),
            ],
          ),
          code(run.script),
          if (ended != null) ...[
            for (final (name, text) in [('STDOUT', run.stdout), ('STDERR', run.stderr)]) ...[
              label(name),
              if (text.isEmpty) Text('Nothing.', style: t.caption) else code(text.trimRight()),
            ],
          ] else if (run.outcome == ag.RunOutcome.running) ...[
            label('OUTPUT'),
            Text('Shows when the script ends.', style: t.caption),
          ],
        ],
      ),
    );
  }
}
