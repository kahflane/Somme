import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/main.dart';
import 'package:somme/platform/platform_info.dart' as os;
import 'package:somme/src/rust/api/terminal.dart' as rs;

import 'support.dart';

/// The keys as Windows and Linux have them: Ctrl+Shift where the Mac has
/// ⌘, and Ctrl+Shift+Alt for a key's second job. They reach the app at the
/// prompt and while a program runs, which gets every other key.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shortcuts on Windows', (tester) async {
    os.debugDesktopOsOverride = os.DesktopOs.windows;
    addTearDown(() => os.debugDesktopOsOverride = null);
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-keys');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    await waitUntil(tester, () => core.work.pane?.frame?.atPrompt ?? false, why: 'the prompt');
    await settle(tester, 600);

    const ctrl = LogicalKeyboardKey.controlLeft, shift = LogicalKeyboardKey.shiftLeft, alt = LogicalKeyboardKey.altLeft;
    Future<void> press(List<LogicalKeyboardKey> held, LogicalKeyboardKey key) async {
      for (final k in held) {
        await tester.sendKeyDownEvent(k);
      }
      await tester.sendKeyEvent(key);
      for (final k in held.reversed) {
        await tester.sendKeyUpEvent(k);
      }
      await tester.pump(const Duration(milliseconds: 150));
    }

    step('a new tab and closing it, at the prompt');
    await press([ctrl, shift], LogicalKeyboardKey.keyT);
    await waitUntil(tester, () => core.work.termTabs.length == 2, why: 'Ctrl+Shift+T to open a tab');
    await waitUntil(tester, () => core.work.pane?.frame?.atPrompt ?? false, why: 'the new prompt');
    await settle(tester, 400);
    await press([ctrl, shift], LogicalKeyboardKey.keyW);
    // It asks first.
    await waitFor(tester, find.text('Close this tab?'));
    await tester.tap(find.text('Close'));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'Ctrl+Shift+W to close it');
    await settle(tester, 400);

    step('while a program runs');
    final term = core.work.pane!;
    rs.termRun(id: term.id, text: 'cat');
    await waitUntil(tester, () => term.frame?.running ?? false, why: 'cat to run');
    await settle(tester, 600);
    // Split down: Ctrl+Shift+Alt+D, not a key for cat.
    await press([ctrl, shift, alt], LogicalKeyboardKey.keyD);
    await waitUntil(tester, () => core.work.termTab?.panes.length == 2, why: 'Ctrl+Shift+Alt+D to split while a program runs');
    await settle(tester, 400);

    step('text size');
    final size = core.settings.fontSize;
    await press([ctrl], LogicalKeyboardKey.equal);
    await waitUntil(tester, () => core.settings.fontSize == size + 1, why: 'Ctrl+= to make the text bigger');
    await press([ctrl], LogicalKeyboardKey.digit0);
    await waitUntil(tester, () => core.settings.fontSize == 12, why: 'Ctrl+0 to put it back');

    step('the palette and Settings');
    await press([ctrl, shift], LogicalKeyboardKey.keyP);
    await waitUntil(tester, () => core.palette.value, why: 'Ctrl+Shift+P to open the palette');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => !core.palette.value, why: 'Esc to close it');
    await settle(tester, 300);
    await press([ctrl, shift], LogicalKeyboardKey.comma);
    await waitUntil(tester, () => core.work.section == Section.settings && core.work.active == null, why: 'Ctrl+Shift+, to open Settings');
    await settle(tester, 400);
    rs.termSend(id: term.id, bytes: const [3]);
    step('done');
  });
}
