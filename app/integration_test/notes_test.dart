import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/notes/note_sheet.dart';
import 'package:somme/features/notes/notes_model.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/notes.dart' as notes;

import 'support.dart';

/// Sticky notes, as easy as Windows' ones: New Note and the keys put a
/// blank note on screen with the caret in it, and it keeps itself as it is
/// typed. Ticked, floating over a terminal with Run going to it, shown in
/// a terminal's folder, and made from text picked in a terminal. All in a
/// folder of the test's own.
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
    await settle(tester, 600);

    // The text field with the caret in it.
    final typing = find.byWidgetPredicate((w) => w is EditableText && w.focusNode.hasFocus);

    step('a blank card goes with Esc, and with its ×');
    await tester.tap(find.text('New Note').first);
    await waitFor(tester, typing, why: 'the note being typed in');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 300);
    expect(stickies.draft, isNull, reason: 'Esc on a blank card puts it away');
    expect(find.text('Type a note'), findsNothing);
    await tester.tap(find.text('New Note').first);
    await waitFor(tester, typing, why: 'the caret in another blank card');
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(find.text('Not attached')));
    await settle(tester, 200);
    await shot(tester, 'n0-discard');
    await tester.tap(find.byTooltip('Discard Note'));
    await settle(tester, 300);
    expect(stickies.draft, isNull, reason: 'the × puts it away');
    expect(stickies.all, isEmpty);

    step('New Note: a blank card with the caret in it, kept as it is typed');
    await tester.tap(find.text('New Note').first);
    await waitFor(tester, typing, why: 'the caret in a blank card');
    await shot(tester, 'n1-new');
    await tester.enterText(typing, '- [ ] tag the release\n`echo note-ran-ok`');
    await waitUntil(tester, () => stickies.all.length == 1, why: 'the note to keep itself');
    expect(stickies.draft, isNull);
    // More typing goes to the same note, not a new one.
    await tester.enterText(typing, '- [ ] tag the release\n`echo note-ran-ok`\nship it');
    await waitUntil(tester, () => stickies.all.single.body.endsWith('ship it'), why: 'the change to keep itself');
    expect(stickies.all, hasLength(1));
    await tester.enterText(typing, '- [ ] tag the release\n`echo note-ran-ok`');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => !stickies.all.single.body.contains('ship it'), why: 'Esc to keep it');
    await settle(tester, 300);
    expect(typing, findsNothing);
    await shot(tester, 'n2-card');

    step('a tick');
    await tester.tap(find.text('tag the release'));
    await waitUntil(tester, () => stickies.all.single.body.contains('- [x] tag the release'), why: 'the tick to be saved');
    expect(typing, findsNothing, reason: 'a tick does not type');

    step('floating over the terminal, Run goes to it');
    await stickies.save(stickies.all.single.copyWith(floating: true));
    core.work.show(core.work.termTabs.first);
    await waitFor(tester, find.text('tag the release'));
    await tester.tap(find.byTooltip('Run in terminal').last);
    await waitUntil(
      tester,
      () => term.blocks.any((b) => b.command == 'echo note-ran-ok') && (term.frame?.atPrompt ?? false),
      why: 'the note to run its command',
    );
    await shot(tester, 'n3-floating');
    await tester.tap(find.byTooltip('Fold'));
    await waitUntil(tester, () => stickies.all.single.folded, why: 'the note to fold');

    step('the new-note keys over a terminal: a blank note, typed in at once');
    quickNote();
    await waitFor(tester, typing, why: 'the note being typed in');
    await tester.enterText(typing, 'Renew the certificate');
    await waitUntil(tester, () => stickies.all.length == 2, why: 'the quick note to keep itself');
    final quick = stickies.all.firstWhere((n) => n.body == 'Renew the certificate');
    expect(quick.floating, isTrue);
    await shot(tester, 'n3b-quick');
    // Closed, it stays in Notes.
    await tester.tap(find.byTooltip('Close Note').first);
    await waitUntil(tester, () => !(stickies.byId(quick.id)?.floating ?? true), why: 'the note to close');
    expect(find.text('Renew the certificate'), findsNothing);

    step('a new note never typed in goes when closed');
    quickNote();
    await waitFor(tester, typing, why: 'the note being typed in');
    await tester.tap(find.byTooltip('Close Note').first);
    await settle(tester, 400);
    expect(stickies.draft, isNull);
    expect(stickies.all, hasLength(2));

    step('a note emptied goes');
    await stickies.save(stickies.byId(quick.id)!.copyWith(floating: true));
    await waitFor(tester, find.text('Renew the certificate'));
    await tester.tap(find.text('Renew the certificate'));
    await waitFor(tester, typing, why: 'the note being typed in');
    await tester.enterText(typing, '');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await waitUntil(tester, () => stickies.byId(quick.id) == null, why: 'the empty note to go');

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

    step('a note from picked text: the caret above it');
    quickNote(quote: 'Seq Scan on orders');
    await waitFor(tester, typing, why: 'the note being typed in');
    await waitUntil(tester, () => stickies.all.length == 3, why: 'picked text to keep at once');
    final field = tester.widget<EditableText>(typing);
    expect(field.controller.selection.baseOffset, 0);
    final had = field.controller.text;
    tester.testTextInput.updateEditingValue(TextEditingValue(text: 'Add an index$had', selection: const TextSelection.collapsed(offset: 12)));
    await waitUntil(tester, () => stickies.all.any((n) => n.body.startsWith('Add an index')), why: 'the line about it');
    await shot(tester, 'n5-capture');
    final made = stickies.all.firstWhere((n) => n.body.startsWith('Add an index'));
    expect(made.body, 'Add an index\n~~~\nSeq Scan on orders\n~~~');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 300);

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
