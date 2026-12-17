import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/secrets/secrets_model.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/secrets.dart' as rs;

import 'support.dart';

/// The secret manager: a project with a value for each environment, kept
/// locked; a value shown only when asked; loaded into a terminal unseen,
/// printed as its name; a pasted token offered to keep; a project loading
/// by itself in its folder; .env out, owner-only. All in a folder of the
/// test's own, with made-up values.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('secrets', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-secrets');
    final wren = Directory('${dir.path}/wren')..createSync();
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final first = core.work.termTabs.first.pane;
    await waitUntil(tester, () => first.frame?.atPrompt ?? false, seconds: 30, why: 'the shell prompt');
    expect(await core.vault.setup('a test master password', remember: false), isNull);
    await waitUntil(tester, () => secretStore.loaded, why: 'the secrets to read');

    /// What a terminal printed for its last command.
    String lastOutput(TermController term) {
      final block = term.blocks.last;
      return [
        for (final row in term.rows(block.id, 0, block.rows)) row?.runs.map((r) => r.text).join() ?? '',
      ].join('\n');
    }

    Future<String> runIn(TermController term, String command) async {
      final before = term.blocks.length;
      term.run(command);
      await waitUntil(
        tester,
        () => term.blocks.length > before && term.blocks.last.command == command && (term.frame?.atPrompt ?? false),
        why: command,
      );
      await settle(tester, 200);
      return lastOutput(term);
    }

    step('the page, empty');
    core.work.go(Section.secrets);
    await waitFor(tester, find.text('No secrets yet'));
    await shot(tester, 's0-empty');

    step('a project, with its folder');
    await tester.tap(find.text('New Project').first);
    await waitFor(tester, field('wren'));
    await fill(tester, 'wren', 'wren');
    await fill(tester, '~/work/wren', wren.path);
    await tester.tap(find.text('Add Project'));
    await waitUntil(tester, () => secretStore.projects.length == 1, why: 'the project to be kept');
    final project = secretStore.projects.single;
    await waitFor(tester, find.text('No secrets in Development yet.'));

    step('a value for Development, another for Production');
    Future<void> add(String name, String value) async {
      final had = secretStore.all.length;
      await tester.tap(find.text('New Secret').first);
      await waitFor(tester, field('OPENAI_API_KEY'));
      await fill(tester, 'OPENAI_API_KEY', name);
      await tester.enterText(find.byWidgetPredicate((w) => w is EditableText && w.obscureText), value);
      await tester.tap(find.text('Add Secret'));
      await waitUntil(tester, () => secretStore.all.length == had + 1, why: '$name to be kept');
      await settle(tester, 300);
    }

    await add('API_TOKEN', 'tok-dev-1234567');
    await tester.tap(find.text('Production'));
    await settle(tester);
    await add('API_TOKEN', 'tok-prod-9876543');
    expect(secretStore.inProject(project.id, 'production').single.name, 'API_TOKEN');
    expect(secretStore.inProject(project.id, 'development').single.name, 'API_TOKEN');

    step('one for every project');
    await tester.tap(find.text('Everywhere').first);
    await settle(tester);
    await add('SHARED_KEY', 'shared-abcdef1');
    await tester.tap(find.text('wren').first);
    await waitFor(tester, find.text('From Everywhere'));

    step('values show only when asked');
    expect(find.text('tok-prod-9876543'), findsNothing);
    await tester.tap(find.byTooltip('Show value').first);
    await waitFor(tester, find.text('tok-prod-9876543'));
    await shot(tester, 's1-project');
    await tester.tap(find.byTooltip('Hide value').first);
    await settle(tester);
    expect(find.text('tok-prod-9876543'), findsNothing);

    step('loaded into a terminal in the folder, unseen, printed as names');
    core.work.openLocal(dir: wren.path);
    await waitUntil(tester, () => core.work.termTabs.length == 2, why: 'a terminal in the folder');
    final term = core.work.termTabs.last.pane;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 30, why: 'its prompt');
    await tester.tap(find.byTooltip('Load secrets into this terminal'));
    await waitFor(tester, find.text('Secrets in this terminal'));
    await tester.tap(find.text('Prod'));
    await settle(tester);
    await shot(tester, 's2-panel');
    await tester.tap(find.text('Load'));
    await waitUntil(tester, () => secretStore.loadedFrom(term.id) != null, why: 'the secrets to load');
    expect(secretStore.loadedNames(term.id), ['API_TOKEN', 'SHARED_KEY']);
    await waitFor(tester, find.text('wren · Production'));
    final printed = await runIn(term, r'echo "t=$API_TOKEN s=$SHARED_KEY"');
    expect(printed, contains('t=‹API_TOKEN› s=‹SHARED_KEY›'));
    expect(printed, isNot(contains('tok-prod')));
    final length = await runIn(term, r'echo "${#API_TOKEN}"');
    expect(length.trim(), '16', reason: 'the whole value is in the shell');
    expect(term.blocks.where((b) => b.command.contains('6973') || b.command.contains('export ')), isEmpty);
    await shot(tester, 's3-terminal');
    expect(secretStore.usedBy('API_TOKEN'), 1);

    step('a pasted token is offered to keep');
    const token = 'ghp_abcdefghijklmnopqrstuvwxyz0123456789';
    term.insert('export GH_TOKEN=$token');
    await waitFor(tester, find.text('That looks like a GitHub token. Keep it in Secrets?'));
    await shot(tester, 's4-pasted');
    await tester.tap(find.text('Save as Secret…'));
    await waitFor(tester, find.text('Add Secret'));
    await tester.tap(find.text('Add Secret'));
    await waitUntil(tester, () => secretStore.all.any((s) => s.name == 'GITHUB_TOKEN'), why: 'the token to be kept');
    expect(term.spotted.value, isNull);

    step('a project loads by itself in its folder');
    await rs.secretProjectSave(project: rs.SecretProjectDto(id: project.id, name: project.name, folder: project.folder, auto: 'development'));
    await waitUntil(tester, () => secretStore.project(project.id)?.auto == 'development', why: 'the setting to be kept');
    core.work.openLocal(dir: wren.path);
    await waitUntil(tester, () => core.work.termTabs.length == 3, why: 'another terminal in the folder');
    final third = core.work.termTabs.last.pane;
    await waitUntil(tester, () => secretStore.loadedFrom(third.id)?.env == 'development', seconds: 30, why: 'Development to load by itself');
    final dev = await runIn(third, r'echo "[${#API_TOKEN}]"');
    expect(dev, contains('[15]'));

    step('unloaded, gone from the shell');
    secretStore.unload(third);
    final gone = await runIn(third, r'echo "[${API_TOKEN:-gone}]"');
    expect(gone, contains('[gone]'));

    step('exported, for the owner only');
    final out = '${dir.path}/out.env';
    await rs.secretsExportEnv(project: project.id, env: 'production', path: out);
    final text = File(out).readAsStringSync();
    expect(text, contains('API_TOKEN='));
    expect(text, contains('SHARED_KEY='));
    expect((await Process.run('stat', ['-f', '%Lp', out])).stdout.toString().trim(), '600');

    step('locked: nothing to read');
    await core.vault.lock();
    await waitUntil(tester, () => !secretStore.loaded && secretStore.all.isEmpty, why: 'the names to go');
    core.work.go(Section.secrets);
    await waitFor(tester, find.text('Unlock Somme'));
  });
}
