import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/app.dart' as api;

import 'support.dart';

/// The screen read "no vault yet", and then the account's vault came in, as
/// sync does after an update. The user types the password they already have
/// to "make" one: it opens their vault. Any other password is turned away,
/// and the screen asks to unlock instead.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const password = 'correct horse battery';
  const stale = api.VaultStatusDto(initialized: false, unlocked: false);

  /// The screen goes back to what it read before the vault came in.
  Future<void> forget(WidgetTester tester) async {
    core.vault.status = stale;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    core.vault.notifyListeners();
    await waitFor(tester, find.text('Welcome to Somme'));
  }

  testWidgets('a vault that came in after the screen looked', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-vault');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));

    step('the screen reads no vault yet');
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    core.work.go(Section.hosts);
    await waitFor(tester, find.text('Welcome to Somme'));

    step('the account vault comes in behind the screen');
    await api.vaultSetup(password: password, remember: false);
    await api.vaultLock();
    await settle(tester);
    expect(find.text('Welcome to Somme'), findsOneWidget);

    step('another password is turned away, and the screen asks to unlock');
    await fill(tester, 'Master password', 'a different password');
    await fill(tester, 'Type it again', 'a different password');
    await tester.tap(find.text('Make vault'));
    await waitFor(tester, find.text('Unlock Somme'));
    expect(find.text('a master password is already set. Type that one to unlock'), findsOneWidget);
    expect(field('Type it again'), findsNothing);
    expect(core.vault.unlocked, isFalse);
    await shot(tester, 'v0-asks-to-unlock');

    step('the password already set opens the vault, nothing new is made');
    await forget(tester);
    await fill(tester, 'Master password', password);
    await fill(tester, 'Type it again', password);
    await tester.tap(find.text('Make vault'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open');
    expect(core.vault.status?.initialized, isTrue);

    step('synced data makes the screen look again');
    await core.vault.lock();
    await forget(tester);
    core.vault.recheck();
    await waitFor(tester, find.text('Unlock Somme'));
    await fill(tester, 'Master password', password);
    await tester.tap(find.text('Unlock'));
    await waitUntil(tester, () => core.vault.unlocked, why: 'the vault to open with the same password');
  });
}
