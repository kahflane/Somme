import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/main.dart';
import 'package:somme/widgets/controls.dart';

import 'fake_ftp.dart';
import 'support.dart';

/// FTP servers beside SSH hosts: made in the host editor, opened in Files,
/// files over and back. The server is a stand-in on this computer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ftp servers', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-ftp');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));
    await fill(tester, 'Master password', 'correct horse battery');
    await fill(tester, 'Type it again', 'correct horse battery');
    await tester.tap(find.text('Make vault'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open');
    await waitFor(tester, find.text('No hosts yet'));

    // The server's side: a log, and a folder with a file in it.
    final served = Directory('${dir.path}/served')..createSync();
    File('${served.path}/server.log').writeAsStringSync('from the ftp server\n' * 20);
    Directory('${served.path}/docs').createSync();
    File('${served.path}/docs/a.md').writeAsStringSync('# a');
    final ftp = await tester.runAsync(() => FakeFtp.start(root: served));
    addTearDown(() => ftp!.stop());

    step('an FTP server, made in the host editor');
    await tester.tap(find.text('New host').first);
    await waitFor(tester, find.text('Connect with'));
    // SSH to start with: a key and the rest of SSH's fields show.
    expect(find.text('Key'), findsOneWidget);
    await tester.tap(find.text('FTP'));
    await settle(tester, 400);
    // FTP: the port turns to 21, and SSH's fields go.
    final port = find.descendant(of: find.widgetWithText(FieldLabel, 'Port'), matching: find.byType(TextField));
    expect((tester.widget(port) as TextField).controller!.text, '21');
    expect(find.text('Key'), findsNothing);
    expect(find.textContaining('Plain FTP sends the password'), findsOneWidget);
    await shot(tester, 'f1-editor');
    // FTPS can be encrypted from the start: port 990.
    await tester.tap(find.text('FTPS'));
    await settle(tester, 300);
    await tester.tap(find.byWidgetPredicate((w) => w is WSwitch && w.label == 'Encrypted from the start'));
    await settle(tester, 300);
    expect((tester.widget(port) as TextField).controller!.text, '990');
    await tester.tap(find.text('FTP'));
    await settle(tester, 300);
    await fill(tester, 'web-1', 'Office FTP');
    await fill(tester, 'example.com or 10.0.0.5', '127.0.0.1');
    await tester.enterText(port, '${ftp!.port}');
    await fill(tester, 'Empty for anonymous', ftp.user);
    await fill(tester, 'None', ftp.password);
    await tester.tap(find.text('Save'));
    await waitUntil(tester, () => core.library.hosts.length == 1, why: 'the FTP server to be saved');
    final host = core.library.hosts.single;
    expect(host.protocol, 'ftp');
    expect(host.hasPassword, isTrue);
    // Not a place for terminals, forwards or scripts.
    expect(core.library.sshHosts, isEmpty);
    await waitFor(tester, find.text('FTP · sam@127.0.0.1:${ftp.port}'));
    await settle(tester, 500);
    await shot(tester, 'f2-hosts');

    step('opened, it shows in Files, not in a terminal');
    final terminals = core.work.termTabs.length;
    await tester.tap(find.text('Office FTP'));
    await waitUntil(tester, () => core.work.section == Section.files, why: 'Files to open');
    expect(core.work.termTabs.length, terminals);
    final left = core.files.panes[0], right = core.files.panes[1];
    await waitUntil(tester, () => right.isOpen && !right.loading, seconds: 30, why: 'the FTP server’s files');
    expect(right.entries.map((e) => e.name), containsAll(['docs', 'server.log']));
    expect(ftp.said, contains('USER sam'));
    await settle(tester, 500);
    await shot(tester, 'f3-files');

    step('files over FTP, both ways');
    final here = Directory('${dir.path}/here')..createSync();
    File('${here.path}/notes.txt').writeAsStringSync('hello from this computer');
    await left.go(here.path);
    await core.files.send(left, [left.entries.firstWhere((e) => e.name == 'notes.txt')]);
    expect(File('${served.path}/notes.txt').readAsStringSync(), 'hello from this computer');
    await core.files.send(right, [right.entries.firstWhere((e) => e.name == 'server.log')]);
    expect(File('${here.path}/server.log').readAsStringSync(), 'from the ftp server\n' * 20);
    // A folder comes over with what is in it.
    await core.files.send(right, [right.entries.firstWhere((e) => e.name == 'docs')]);
    expect(File('${here.path}/docs/a.md').readAsStringSync(), '# a');

    step('changes on the FTP server');
    expect(await right.makeFolder('made-here'), isNull);
    expect(Directory('${served.path}/made-here').existsSync(), isTrue);
    expect(await right.rename(right.entries.firstWhere((e) => e.name == 'made-here'), 'renamed'), isNull);
    expect(Directory('${served.path}/renamed').existsSync(), isTrue);
    expect(await right.delete([right.entries.firstWhere((e) => e.name == 'docs')]), isNull);
    expect(Directory('${served.path}/docs').existsSync(), isFalse);
    await waitFor(tester, find.text('renamed'));
    await settle(tester, 400);
    await shot(tester, 'f4-changed');
  });
}
