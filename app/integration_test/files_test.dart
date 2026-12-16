import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/core/work_tab.dart';
import 'package:somme/features/editor/editor_actions.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/data.dart' as data;
import 'package:somme/widgets/controls.dart';

import 'support.dart';

/// The Files page alone, against a throwaway sshd on this computer: the
/// same steps as the Files part of app_test, in a run short enough that a
/// window left behind others has little time to stall it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('files, side by side with a server', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-files');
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

    final sshd = await TestSshd.start(tester, dir);
    if (sshd == null) {
      step('no sshd on this computer, nothing to test');
      return;
    }
    addTearDown(sshd.stop);
    final key = await data.keyImport(label: 'test server', privateKey: sshd.clientKey);
    final saved = await data.hostSave(
      draft: data.HostDraft(
        label: 'this-computer',
        address: '127.0.0.1',
        port: sshd.port,
        username: sshd.user,
        keyId: key.id,
        password: const data.SecretChange.keep(),
        tags: const [],
      ),
    );
    await waitUntil(tester, () => core.library.host(saved.id) != null, why: 'the SSH host');

    // What the system says while files are dragged over the window.
    Future<void> dropSays(String method, Object? args) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'desktop_drop',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 80));
    }

    step('files, this computer and the server side by side');
    final here = Directory('${dir.path}/here')..createSync();
    final there = Directory('${dir.path}/there')..createSync();
    File('${here.path}/notes.txt').writeAsStringSync('hello from this computer');
    File('${here.path}/photo.png').writeAsBytesSync(List.filled(2048, 7));
    File('${here.path}/.hidden').writeAsStringSync('x');
    Directory('${here.path}/docs/deep').createSync(recursive: true);
    File('${here.path}/docs/a.md').writeAsStringSync('# a');
    File('${here.path}/docs/deep/b.md').writeAsStringSync('# b');
    File('${there.path}/server.log').writeAsStringSync('from the server\n' * 40);

    core.work.go(Section.files);
    await waitFor(tester, find.text('Choose a place'));
    await shot(tester, '27-files-start');
    final left = core.files.panes[0], right = core.files.panes[1];
    expect(left.isLocal, isTrue);
    // The right side picks the host from its list.
    await tester.tap(find.text('this-computer'));
    await waitUntil(tester, () => right.isOpen || find.text('Trust and connect').evaluate().isNotEmpty, seconds: 40, why: 'the server to answer');
    if (!right.isOpen) await tester.tap(find.text('Trust and connect'));
    await waitUntil(tester, () => right.isOpen && !right.loading, seconds: 40, why: 'the files of the server');
    await left.go(here.path);
    await right.go(there.path);
    await waitFor(tester, find.text('server.log'));
    expect(left.entries.map((e) => e.name), ['docs', 'notes.txt', 'photo.png']);
    await shot(tester, '28-files');

    // The folder tree above each list opens down to the folder shown.
    expect(left.tree.expanded, contains(here.path));
    expect(left.tree.kids[here.path]?.map((e) => e.name), ['docs']);
    // It scrolls to show the open folder.
    await waitFor(tester, find.text('here'));

    // Keys: Enter opens the picked folder, Backspace goes back up. The
    // tree shows the folder too: the row in the list is the last one.
    await tester.tap(find.text('docs').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(tester, find.text('a.md'));
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await waitFor(tester, find.text('notes.txt'));

    // Drag a file from this computer onto the server side.
    final from = tester.getCenter(find.text('notes.txt'));
    final onto = tester.getCenter(find.text('server.log')) + const Offset(0, 120);
    final drag = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await drag.moveTo(Offset.lerp(from, onto, i / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await shot(tester, '29-files-dragging');
    await drag.up();
    await waitUntil(
      tester,
      () => core.files.transfers.isNotEmpty && core.files.transfers.every((t) => !t.running),
      seconds: 30,
      why: 'the dragged file to arrive',
    );
    expect(core.files.transfers.first.error, isNull);
    expect(File('${there.path}/notes.txt').readAsStringSync(), 'hello from this computer');

    // A file dragged in from outside the app goes to the side it is
    // dropped on.
    final outside = File('${dir.path}/from-outside.txt')..writeAsStringSync('from outside\n');
    await dropSays('entered', [onto.dx, onto.dy]);
    await dropSays('performOperation', [outside.path]);
    await waitUntil(
      tester,
      () => File('${there.path}/from-outside.txt').existsSync() && core.files.transfers.every((t) => !t.running),
      seconds: 30,
      why: 'the file dropped from outside to arrive on the server',
    );
    expect(File('${there.path}/from-outside.txt').readAsStringSync(), 'from outside\n');
    expect(File('${here.path}/from-outside.txt').existsSync(), isFalse);

    // A folder goes over with everything in it. The other way works too.
    await core.files.send(left, [left.entries.firstWhere((e) => e.name == 'docs')]);
    expect(File('${there.path}/docs/deep/b.md').readAsStringSync(), '# b');
    await core.files.send(right, [right.entries.firstWhere((e) => e.name == 'server.log')]);
    expect(File('${here.path}/server.log').existsSync(), isTrue);

    // Changes on the server.
    expect(await right.makeFolder('made-here'), isNull);
    expect(Directory('${there.path}/made-here').existsSync(), isTrue);
    expect(await right.rename(right.entries.firstWhere((e) => e.name == 'made-here'), 'renamed'), isNull);
    expect(Directory('${there.path}/renamed').existsSync(), isTrue);
    expect(await right.delete([right.entries.firstWhere((e) => e.name == 'docs')]), isNull);
    expect(Directory('${there.path}/docs').existsSync(), isFalse);
    left.toggleHidden();
    expect(left.entries.map((e) => e.name), contains('.hidden'));
    await waitFor(tester, find.text('renamed'));
    await shot(tester, '30-files-copied');

    // The right-click menu of a row: to a server it is an upload.
    await tester.tap(find.text('photo.png'), buttons: kSecondaryMouseButton);
    await waitFor(tester, find.text('Upload'));
    await shot(tester, '31-files-menu');
    await tester.tap(find.text('Upload'));
    await waitUntil(
      tester,
      () => File('${there.path}/photo.png').existsSync() && core.files.transfers.every((t) => !t.running),
      seconds: 30,
      why: 'the menu copy',
    );
    expect(File('${there.path}/photo.png').lengthSync(), 2048);
    await settle(tester, 400);

    // A file that is there already: the app asks, and Keep Both keeps both.
    File('${here.path}/notes.txt').writeAsStringSync('a newer note');
    final sending = core.files.send(left, [left.entries.firstWhere((e) => e.name == 'notes.txt')]);
    await waitFor(tester, find.textContaining('is already in this folder'));
    await shot(tester, '31a-files-exists');
    await tester.tap(find.text('Keep Both'));
    await sending;
    expect(File('${there.path}/notes (2).txt').readAsStringSync(), 'a newer note');
    expect(File('${there.path}/notes.txt').readAsStringSync(), 'hello from this computer');
    // Replace if Newer replaces the older one.
    final again = core.files.send(left, [left.entries.firstWhere((e) => e.name == 'notes.txt')]);
    await waitFor(tester, find.text('Replace if Newer'));
    await tester.tap(find.text('Replace if Newer'));
    await again;
    expect(File('${there.path}/notes.txt').readAsStringSync(), 'a newer note');

    // The queue keeps what is done, in its own tab.
    expect(find.textContaining('Done '), findsWidgets);
    await tester.tap(find.textContaining('Done ').first);
    await settle(tester, 400);
    expect(find.text('notes.txt'), findsWidgets);
    await shot(tester, '31b-files-queue');

    // Compare marks what differs from the other side.
    core.files.toggleCompare();
    await settle(tester, 300);
    expect(core.files.differs(left, left.entries.firstWhere((e) => e.name == 'docs')), 'Only here');
    expect(find.text('Only here'), findsWidgets);
    await shot(tester, '31c-files-compare');
    core.files.toggleCompare();
    // The list of what was copied goes, and the queue with it.
    core.files.clear();
    await settle(tester, 500);

    // A new file, and its permissions, on the server.
    expect(await right.makeFile('new.conf'), isNull);
    expect(File('${there.path}/new.conf').existsSync(), isTrue);
    expect(await right.makeFile('new.conf'), contains('is there already'));
    await waitFor(tester, find.text('new.conf'));
    await tester.tap(find.text('new.conf'), buttons: kSecondaryMouseButton);
    await waitFor(tester, find.text('Permissions…'));
    expect(find.text('Copy URL'), findsOneWidget);
    await tester.tap(find.text('Permissions…'));
    await waitFor(tester, find.text('Owner'));
    await shot(tester, '31d-files-permissions');
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'mixed'), '600');
    await settle(tester, 200);
    await tester.tap(find.widgetWithText(WButton, 'Change'));
    await waitUntil(tester, () => File('${there.path}/new.conf').statSync().mode & 0x1ff == 0x180, why: 'the permissions to change on the server');

    // Edit opens a server's file in the editor, which saves it back there.
    await tester.tap(find.text('server.log').last, buttons: kSecondaryMouseButton);
    await waitFor(tester, find.text('Edit'));
    await tester.tap(find.text('Edit'));
    await waitUntil(tester, () => core.work.active is EditorTab, seconds: 30, why: 'the file to open in the editor');
    final edited = (core.work.active! as EditorTab).group.active!;
    expect(edited.path, '${there.path}/server.log');
    expect(edited.disk, isNot(0));
    await shot(tester, '31e-files-edit');
    edited.code.text = 'changed in Somme\n';
    expect(await saveFile(edited), isTrue);
    expect(File('${there.path}/server.log').readAsStringSync(), 'changed in Somme\n');
    // Disconnecting the side keeps the editor's connection until it lets go.
    core.work.go(Section.files);
    await settle(tester, 500);
    right.disconnect();
    edited.code.text = 'saved after the side closed\n';
    expect(await saveFile(edited), isTrue);
    expect(File('${there.path}/server.log').readAsStringSync(), 'saved after the side closed\n');
    final editTab = core.work.tabs.whereType<EditorTab>().firstWhere((tab) => tab.group.files.contains(edited));
    core.work.close(editTab);
    core.work.go(Section.files);
    await settle(tester, 400);

    step('done');
  });
}
