import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/secrets/secrets_model.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/secrets.dart' as rs;
import 'package:somme/widgets/controls.dart' show WSelect;

import 'fake_agent.dart';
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

    step('a .env pasted into a new project, from the … menu');
    core.work.go(Section.secrets);
    await waitFor(tester, find.text('Everywhere'), why: 'the Secrets page');
    await tester.tap(find.text('Everywhere').first);
    await settle(tester, 300);
    await tester.tap(find.byTooltip('More').first);
    await settle(tester);
    await tester.tap(find.text('Paste a .env…'));
    await waitFor(tester, find.text('Put in'));
    expect(find.byTooltip('Show'), findsNothing, reason: 'the paste box is plain text');
    await tester.tap(find.byWidgetPredicate((w) => w is WSelect<String?>));
    await settle(tester);
    await tester.tap(find.text('New Project…').last);
    await waitFor(tester, find.text('Project name'));
    await fill(tester, 'wren', 'api');
    await tester.enterText(find.byWidgetPredicate((w) => w is EditableText && w.maxLines == 9), 'ONE=1\nTWO=2\n');
    await settle(tester);
    await shot(tester, 's5-paste-sheet');
    await tester.tap(find.text('Add Secrets'));
    await waitUntil(tester, () => secretStore.projects.any((p) => p.name == 'api'), why: 'the new project');
    final api = secretStore.projects.firstWhere((p) => p.name == 'api');
    await waitUntil(tester, () => secretStore.inProject(api.id, 'development').length == 2, why: 'both in the new project');
    expect(secretStore.everywhere.map((s) => s.name), isNot(contains('ONE')));
    await waitFor(tester, find.text('ONE'));
    await shot(tester, 's5-pasted-project');

    step('one secret goes with ⌫, after asking');
    await tester.tap(find.text('ONE'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await waitFor(tester, find.text('Delete ONE?'));
    await tester.tap(find.text('Delete').last);
    await waitUntil(tester, () => secretStore.inProject(api.id, 'development').length == 1, why: 'ONE to go');

    step('Delete All in an environment');
    await tester.tap(find.byTooltip('More').first);
    await settle(tester);
    await tester.tap(find.text('Delete All in Development…'));
    await waitFor(tester, find.text('Delete all 1 secret in api · Development?'));
    await tester.tap(find.text('Delete All').last);
    await waitUntil(tester, () => secretStore.inProject(api.id, 'development').isEmpty, why: 'the rest to go');

    step('a project deleted from the list on the side');
    // The name is in the toolbar too: the side list's is the one on the left.
    final names = find.text('api');
    final spots = [for (var i = 0; i < names.evaluate().length; i++) tester.getCenter(names.at(i))]..sort((a, b) => a.dx.compareTo(b.dx));
    await tester.tapAt(spots.first, buttons: kSecondaryButton);
    await settle(tester);
    await tester.tap(find.text('Delete Project…'));
    await waitFor(tester, find.text('Delete the project api?'));
    await tester.tap(find.text('Delete').last);
    await waitUntil(tester, () => secretStore.projects.every((p) => p.name != 'api'), why: 'the project to go');

    step('a project made with its .env pasted in');
    await tester.tap(find.byTooltip('New Project'));
    await waitFor(tester, find.text('Add Project'));
    await fill(tester, 'wren', 'web');
    await tester.enterText(find.byWidgetPredicate((w) => w is EditableText && w.maxLines == 5), 'WEB_KEY=abc');
    await settle(tester);
    await shot(tester, 's6-new-project');
    await tester.tap(find.text('Add Project'));
    await waitUntil(tester, () => secretStore.projects.any((p) => p.name == 'web'), why: 'the project');
    final web = secretStore.projects.firstWhere((p) => p.name == 'web');
    await waitUntil(tester, () => secretStore.inProject(web.id, 'development').length == 1, why: 'its secret');
    await rs.secretProjectDelete(id: web.id);

    step('an agent asks for a secret: once, no, then always');
    final sshd = await TestSshd.start(tester, dir);
    if (sshd == null) {
      step('no sshd on this computer, the agent part left out');
    } else {
      addTearDown(sshd.stop);
      final key = await data.keyImport(label: 'test server', privateKey: sshd.clientKey);
      final saved = await data.hostSave(
        draft: data.HostDraft(
          label: 'prod-api',
          address: '127.0.0.1',
          port: sshd.port,
          username: sshd.user,
          keyId: key.id,
          password: const data.SecretChange.keep(),
          tags: const [],
        ),
      );
      await waitUntil(tester, () => core.library.host(saved.id) != null, why: 'the SSH host');
      core.work.openHost(core.library.host(saved.id)!);
      await waitFor(tester, find.text('Trust and connect'), seconds: 30);
      await tester.tap(find.text('Trust and connect'));
      final remote = core.work.pane!;
      await waitUntil(tester, () => remote.frame?.atPrompt ?? false, seconds: 30, why: 'the server prompt');
      await rs.secretSave(
        secret: rs.SecretDto(id: '', name: 'DEPLOY_KEY', project: project.id, envs: const ['production'], note: '', agents: true, createdAt: 0, updatedAt: 0),
        value: "dep'loy-424242",
      );
      core.settings.set({'agentAccess': true, 'guardRules': <Object>[]});
      await waitUntil(tester, () => File('${core.info.dataDir}/agents/mcp.sock').existsSync(), why: 'agents to be let in');
      final agent = await FakeAgent.connect(core.info.dataDir);
      addTearDown(agent.close);
      final names = (await agent.call('list_secrets', {})).text;
      expect(names, contains('DEPLOY_KEY'));
      expect(names, isNot(contains('API_TOKEN')), reason: 'only those agents may ask for');
      final args = {
        'host': 'prod-api',
        'script': r'echo "k=$DEPLOY_KEY n=${#DEPLOY_KEY}"',
        'secrets': ['DEPLOY_KEY'],
        'secrets_project': 'wren',
        'secrets_environment': 'production',
      };
      const asks = 'test-agent 1.0 asks for DEPLOY_KEY';
      final once = agent.call('run_script', args);
      await waitFor(tester, find.text(asks));
      expect(find.text('From wren · Production, for a script it wants to run on prod-api.'), findsOneWidget);
      await settle(tester, 400);
      await shot(tester, 's5-agent-asks');
      await tester.tap(find.text('Allow Once'));
      final got = await once;
      expect(got.failed, isFalse, reason: got.text);
      expect(got.text, contains('k=‹DEPLOY_KEY› n=14'));
      expect(got.text, isNot(contains('424242')));

      final no = agent.call('run_script', args);
      await waitFor(tester, find.text(asks));
      await settle(tester, 300);
      await tester.tap(find.text('Deny'));
      final denied = await no;
      expect(denied.failed, isTrue);
      expect(denied.text, contains('did not let you have DEPLOY_KEY'));

      final always = agent.call('run_script', args);
      await waitFor(tester, find.text(asks));
      await settle(tester, 300);
      await tester.tap(find.text('Always for wren'));
      expect((await always).failed, isFalse);
      // Not asked again.
      final again = await agent.call('run_script', args);
      expect(again.text, contains('k=‹DEPLOY_KEY›'));
      await settle(tester, 600);
      expect(find.text(asks), findsNothing);
      // Always is for that connection: another one with the same name is
      // asked again.
      final copycat = await FakeAgent.connect(core.info.dataDir);
      addTearDown(copycat.close);
      final copied = copycat.call('run_script', args);
      await waitFor(tester, find.text(asks));
      await settle(tester, 300);
      await tester.tap(find.text('Deny'));
      expect((await copied).failed, isTrue);
      // One agents may not have is refused without asking.
      final not = await agent.call('run_script', {...args, 'secrets': ['API_TOKEN']});
      expect(not.failed, isTrue);
      expect(not.text, contains('list_secrets'));
    }

    step('no value is anywhere on disk in plain text');
    for (final f in Directory(core.info.dataDir).listSync(recursive: true).whereType<File>()) {
      if (f.path == out || f.path.contains('/sshd/')) continue;
      final String text;
      try {
        text = String.fromCharCodes(f.readAsBytesSync());
      } on FileSystemException {
        // Gone since the listing, or a socket.
        continue;
      }
      for (final value in ['tok-prod-9876543', 'tok-dev-1234567', 'shared-abcdef1', 'loy-424242', 'ghp_abcdefghijklmnopqrstuvwxyz']) {
        expect(text.contains(value), isFalse, reason: '$value in ${f.path}');
      }
    }

    step('locked: nothing to read');
    await core.vault.lock();
    await waitUntil(tester, () => !secretStore.loaded && secretStore.all.isEmpty, why: 'the names to go');
    core.work.go(Section.secrets);
    await waitFor(tester, find.text('Unlock Somme'));
  });
}
