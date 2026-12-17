import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/notes/note_sheet.dart';
import 'package:somme/features/notes/notes_model.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/notes.dart' as notes;
import 'package:somme/widgets/controls.dart';

import 'support.dart';

/// Sticky notes: made on their page, ticked, floating over a terminal with
/// Run going to it, shown in a terminal's folder, and made from text picked
/// in a terminal. All in a folder of the test's own.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sticky notes', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-notes');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final term = core.work.termTabs.first.pane;
    await waitUntil(tester, () => term.frame?.atPrompt ?? false, seconds: 30, why: 'the shell prompt');

    step('the page, empty');
    core.work.go(Section.notes);
    await waitFor(tester, find.text('No notes yet'));
    await shot(tester, 'n0-empty');

    step('a note made in the sheet');
    await tester.tap(find.text('New Note').last);
    await waitFor(tester, find.text('Save Note'));
    await fill(tester, 'Optional', 'Deploy');
    await fill(tester, 'Type your note', '- [ ] tag the release\n`echo note-ran-ok`');
    await tester.tap(find.byWidgetPredicate((w) => w is WSwitch && w.label == 'Float over terminals'));
    await settle(tester, 300);
    await shot(tester, 'n1-sheet');
    await tester.tap(find.text('Save Note'));
    await waitUntil(tester, () => stickies.all.length == 1, why: 'the note to be saved');
    await waitFor(tester, find.text('0 of 1'));
    expect(stickies.all.single.floating, isTrue);
    await shot(tester, 'n2-card');

    step('a tick');
    await tester.tap(find.text('tag the release'));
    await waitUntil(tester, () => stickies.all.single.body.contains('- [x] tag the release'), why: 'the tick to be saved');
    await waitFor(tester, find.text('1 of 1'));

    step('floating over the terminal, Run goes to it');
    core.work.show(core.work.termTabs.first);
    await waitFor(tester, find.text('Deploy'));
    await tester.tap(find.byTooltip('Run in terminal').last);
    await waitUntil(
      tester,
      () => term.blocks.any((b) => b.command == 'echo note-ran-ok') && (term.frame?.atPrompt ?? false),
      why: 'the note to run its command',
    );
    await shot(tester, 'n3-floating');
    await tester.tap(find.byTooltip('Fold'));
    await waitUntil(tester, () => stickies.all.single.folded, why: 'the note to fold');

    step('a note in the terminal\'s folder');
    final place = stickies.placeOf(term);
    expect(place?.folder, isNotNull);
    await notes.noteSave(note: newNote(title: 'Here', body: 'Only in this folder', folder: place!.folder));
    await stickies.reload();
    await waitFor(tester, find.textContaining('Note for ${place.label}.', findRichText: true));
    await tester.tap(find.text('Open'));
    await waitFor(tester, find.text('Only in this folder'));
    await shot(tester, 'n4-place');
    await tester.tap(find.byTooltip('Hide Here'));
    await settle(tester, 500);
    expect(find.text('Only in this folder'), findsNothing);

    step('a note from picked text');
    openNote(navKey.currentContext!, quote: 'Seq Scan on orders', place: place);
    await waitFor(tester, find.text('New Note from the Terminal'));
    await fill(tester, 'What about it?', 'Add an index');
    await shot(tester, 'n5-capture');
    await tester.tap(find.text('Save Note'));
    await waitUntil(tester, () => stickies.all.length == 3, why: 'the third note');
    final made = stickies.all.firstWhere((n) => n.body.startsWith('Add an index'));
    expect(made.body, 'Add an index\n\n~~~\nSeq Scan on orders\n~~~');
    expect(made.folder, place.folder);

    step('archive');
    await stickies.save(made.copyWith(archived: true));
    core.work.go(Section.notes);
    await settle(tester, 600);
    await tester.tap(find.text('Archive'));
    await waitFor(tester, find.text('Add an index'));
    await shot(tester, 'n6-archive');
    await stickies.delete(made.id);
    await waitFor(tester, find.text('Archive is empty'));
  });
}
