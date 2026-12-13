// Takes the pictures the README shows. Everything in them is made up: the
// hosts, the project and the people in its history, so nothing of the
// computer it runs on is in view. It checks nothing and is not part of the
// usual run.
//
// Run: flutter test integration_test/showcase_test.dart -d macos --dart-define=SOMME_SHOTS=/some/folder
// Then copy terminal, hosts, graph, markdown and themes to .github/images.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/editor/editor_model.dart';
import 'package:somme/features/editor/markdown_preview.dart';
import 'package:somme/features/git/graph.dart';
import 'package:somme/features/terminal/file_tree.dart';
import 'package:somme/main.dart';
import 'package:somme/shell/app_shell.dart' show fullScreen;
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

const _main = '''
use std::net::SocketAddr;

use axum::{Router, routing::get};

mod routes;

/// The shop's API: products, carts and orders.
#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let app = Router::new()
        .route("/health", get(|| async { "ok" }))
        .nest("/products", routes::products())
        .nest("/orders", routes::orders());

    let address = SocketAddr::from(([0, 0, 0, 0], 8080));
    println!("listening on {address}");
    let listener = tokio::net::TcpListener::bind(address).await?;
    axum::serve(listener, app).await?;
    Ok(())
}
''';

const _guide = '''
# Shipping a change

Every change goes the same way, small or big.

1. Branch from `main`.
2. Open a pull request and wait for **one review**.
3. Merge. The build ships it to staging by itself.

```mermaid
flowchart LR; Branch-->Review-->Merge-->Staging-->Production
```

## Checks before production

| Check | Who |
| --- | --- |
| Orders still go through | on-call |
| Prices match the catalog | shop team |

> Staging uses test cards only.
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pictures for the README', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-showcase');
    // A short, plain path: it shows in the terminal.
    final work = Directory('/tmp/somme-demo');
    if (work.existsSync()) work.deleteSync(recursive: true);
    final project = Directory('${work.path}/shop-api')..createSync(recursive: true);
    addTearDown(() {
      for (final made in [dir, work]) {
        try {
          made.deleteSync(recursive: true);
        } on FileSystemException {
          // The core may still hold a file. A left-over temp folder is fine.
        }
      }
    });

    // A small project with a history worth drawing.
    var hoursAgo = 200;
    void git(List<String> args, {String by = 'Ann Lee'}) {
      final when = DateTime.now().subtract(Duration(hours: hoursAgo)).toIso8601String();
      final mail = '${by.split(' ').first.toLowerCase()}@example.com';
      final done = Process.runSync(
        'git',
        args,
        workingDirectory: project.path,
        environment: {
          // Nothing of this computer's own git setup gets in.
          'GIT_CONFIG_GLOBAL': '/dev/null',
          'GIT_CONFIG_NOSYSTEM': '1',
          'GIT_AUTHOR_NAME': by,
          'GIT_AUTHOR_EMAIL': mail,
          'GIT_COMMITTER_NAME': by,
          'GIT_COMMITTER_EMAIL': mail,
          'GIT_AUTHOR_DATE': when,
          'GIT_COMMITTER_DATE': when,
        },
      );
      if (done.exitCode != 0) fail('git ${args.join(' ')}: ${done.stderr}');
    }

    void write(String name, String text) => File('${project.path}/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    void commit(String subject, {String by = 'Ann Lee'}) {
      hoursAgo -= 17;
      git(['add', '-A'], by: by);
      git(['commit', '-q', '-m', subject], by: by);
    }

    git(['init', '-q', '-b', 'main']);
    write('README.md', '# shop-api\n\nThe API behind the shop: products, carts and orders.\n');
    write('Cargo.toml', '[package]\nname = "shop-api"\nversion = "1.3.0"\nedition = "2024"\n');
    write('src/main.rs', _main);
    commit('Start the shop API');
    write('src/routes.rs', 'pub fn products() -> axum::Router {\n    axum::Router::new()\n}\n');
    commit('Add the product routes', by: 'Sam Park');
    git(['checkout', '-q', '-b', 'feature/search']);
    write('src/search.rs', 'pub fn by_name(name: &str) -> Vec<String> {\n    vec![name.to_owned()]\n}\n');
    commit('Search products by name');
    write('src/search.rs', 'pub fn by_name(name: &str) -> Vec<String> {\n    // Exact matches lead.\n    vec![name.to_owned()]\n}\n');
    commit('Rank exact matches first');
    git(['checkout', '-q', 'main']);
    write('src/price.rs', 'pub fn round(cents: i64) -> i64 {\n    (cents + 2) / 5 * 5\n}\n');
    commit('Fix the price rounding', by: 'Sam Park');
    hoursAgo -= 17;
    git(['merge', '-q', '--no-ff', '-m', 'Merge feature/search', 'feature/search'], by: 'Sam Park');
    git(['checkout', '-q', '-b', 'fix/login']);
    write('src/login.rs', 'pub const MAX_TRIES: u32 = 5;\n');
    commit('Lock out after five wrong passwords', by: 'Sam Park');
    git(['checkout', '-q', 'main']);
    write('docs/guide.md', _guide);
    commit('Write down how a change ships');
    write('Cargo.toml', '[package]\nname = "shop-api"\nversion = "1.4.0"\nedition = "2024"\n');
    commit('Bump to 1.4.0');
    // Work in progress, for the changes count.
    write(
      'src/routes.rs',
      'pub fn products() -> axum::Router {\n    axum::Router::new()\n}\n\npub fn orders() -> axum::Router {\n    axum::Router::new()\n}\n',
    );

    await tester.pumpWidget(SommeApp(testDir: dir.path));
    // The app starts in a terminal. The vault waits for a page that needs it.
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitFor(tester, find.text('No hosts yet'));

    step('hosts');
    final prod = await data.groupSave(name: 'Production');
    final staging = await data.groupSave(name: 'Staging');
    Future<void> host(String label, String address, String user, String? group, {int port = 22, List<String> tags = const []}) => data.hostSave(
      draft: data.HostDraft(label: label, address: address, port: port, groupId: group, username: user, password: const data.SecretChange.keep(), tags: tags),
    );
    await host('web-1', '10.0.0.5', 'deploy', prod.id, tags: ['web']);
    await host('web-2', '10.0.0.6', 'deploy', prod.id, tags: ['web']);
    await host('api', 'api.internal.example.com', 'deploy', prod.id, tags: ['api']);
    await host('db-primary', 'db.internal.example.com', 'postgres', prod.id, tags: ['db']);
    await host('cache', '10.0.0.9', 'redis', prod.id, port: 2222);
    await host('staging-web', 'staging.example.com', 'deploy', staging.id, tags: ['web']);
    await host('staging-db', '10.1.0.4', 'postgres', staging.id, tags: ['db']);
    await host('build-box', 'build.example.com', 'ci', null);
    await host('raspberry', 'pi.local', 'pi', null);
    await waitUntil(tester, () => core.library.hosts.length == 9, why: 'nine hosts');
    await settle(tester, 600);
    // Inside a group, where most of the hosts are.
    await tester.tap(find.text('Production'));
    await waitFor(tester, find.text('db-primary'));
    await settle(tester, 900);
    await shot(tester, 'hosts');
    // The same in full screen: the window buttons are gone from the row.
    Future<void> full(String name) async {
      fullScreen.value = true;
      await settle(tester, 700);
      await shot(tester, '$name-full');
      fullScreen.value = false;
      await settle(tester, 700);
    }

    await full('hosts');

    step('a shell in the project');
    core.work.openLocal();
    final term = core.work.pane!;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 30, why: 'the shell to reach its prompt');
    Future<void> run(String command) async {
      final before = term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length;
      await fill(tester, 'Run a command', command);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      // `clear` empties the blocks, so it is done when none are left.
      bool done() => command == 'clear'
          ? term.blocks.where((b) => !b.startup).isEmpty
          : term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length > before;
      await waitUntil(tester, () => done() && (term.frame?.atPrompt ?? false), seconds: 30, why: '"$command" to finish');
    }

    await run('cd ${project.path}');
    await run('clear');
    await run('ls');
    await run('git --no-pager log --oneline -4');
    await run('git status --short');
    final tab = core.work.tabOf(term)!;
    await waitUntil(tester, () => term.frame?.git?.branch == 'main', why: 'the branch chip');
    await settle(tester, 600);
    await shot(tester, 'terms');
    await full('terms');

    step('the commit graph');
    tab.toggleGraph();
    await waitFor(tester, find.byType(GraphPanel));
    await waitUntil(tester, () => tab.graph?.graph != null, why: 'the commits to be read');
    await settle(tester, 900);
    await shot(tester, 'graph');
    tab.toggleGraph();
    await settle(tester, 600);

    step('files and the editor');
    await tester.tap(find.byTooltip('Files'));
    final inTree = find.byType(FileTree);
    Finder treeText(String text) => find.descendant(of: inTree, matching: find.text(text));
    await waitFor(tester, treeText('README.md'));
    await tester.tap(treeText('src'));
    await waitFor(tester, treeText('main.rs'));
    await core.work.openFile(term, '${project.path}/src/main.rs');
    await waitUntil(tester, () => tab.editor?.active?.name == 'main.rs', why: 'the file to open in the editor');
    await settle(tester, 1200);
    await shot(tester, 'terminal');

    step('a Markdown preview');
    EditorFile.lastMdView = MdView.preview;
    await core.work.openFile(term, '${project.path}/docs/guide.md');
    await waitUntil(tester, () => tab.editor?.active?.name == 'guide.md', why: 'the Markdown file to open');
    await waitFor(tester, find.byType(MarkdownPreview));
    // The diagram is drawn a moment after the text.
    await settle(tester, 2500);
    await shot(tester, 'markdown');

    step('automations');
    await tester.tap(rail('Automations'));
    await waitFor(tester, find.text('Automate the jobs you repeat'));
    await settle(tester, 700);
    await shot(tester, 'automations');
    await tester.tap(find.text('Start from a template'));
    await waitFor(tester, find.textContaining('Each one opens as your own copy.'));
    await settle(tester, 900);
    await shot(tester, 'templates');
    await full('templates');

    step('themes');
    await tester.tap(rail('Settings'));
    await waitFor(tester, find.text('Appearance'));
    await settle(tester, 600);
    await shot(tester, 'themes');
    await full('themes');
  });
}
