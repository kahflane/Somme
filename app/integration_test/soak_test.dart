import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_tab.dart';
import 'package:somme/features/terminal/term_controller.dart';
import 'package:somme/features/terminal/term_tab.dart';
import 'package:somme/main.dart';
import 'package:somme/src/rust/api/terminal.dart' as rs;
import 'package:vm_service/vm_service.dart' as vm;
import 'package:vm_service/vm_service_io.dart' as vmio;

import 'support.dart';

/// Memory over time: the same work done round after round, terminals,
/// boards with pictures, files in the editor and every page, all opened and
/// closed again. After each round the Dart heap is collected and what is
/// still alive is counted: what was closed must be gone, and memory must
/// level off, not climb round after round.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('memory levels off', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-soak');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The core may still hold a file.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.length == 1, why: 'the first terminal');
    final first = core.work.termTabs.single;
    await waitUntil(tester, () => first.pane.frame?.atPrompt ?? false, seconds: 30, why: 'the first shell');

    // The VM's own count of what is alive, after a full collection.
    final info = await dev.Service.controlWebServer(enable: true);
    final service = await tester.runAsync(() => vmio.vmServiceConnectUri(info.serverWebSocketUri.toString()));
    final isolate = dev.Service.getIsolateId(Isolate.current)!;
    const watched = {'TermController', 'TermTab', 'EditorTab', 'EditorFile', 'BoardTab', 'Board', 'BoardItem', 'FilePane'};
    Future<(Map<String, int>, int, int)> measure() async {
      await settle(tester, 1500);
      final profile = (await tester.runAsync(() => service!.getAllocationProfile(isolate, gc: true)))!;
      final live = <String, int>{for (final name in watched) name: 0};
      for (final member in profile.members ?? const <vm.ClassHeapStats>[]) {
        final name = member.classRef?.name;
        if (name != null && watched.contains(name)) live[name] = (live[name] ?? 0) + (member.instancesCurrent ?? 0);
      }
      final usage = (await tester.runAsync(() => service!.getMemoryUsage(isolate)))!;
      return (live, ProcessInfo.currentRss, (usage.heapUsage ?? 0) + (usage.externalUsage ?? 0));
    }

    Future<void> runIn(TermController term, String command) async {
      final before = term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length;
      await fill(tester, 'Run a command', command);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitUntil(
        tester,
        () => term.blocks.where((b) => !b.startup && b.phase == rs.BlockPhase.done).length > before && (term.frame?.atPrompt ?? false),
        seconds: 40,
        why: '"$command" to finish',
      );
    }

    // A picture for the boards, made here.
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 640, 400), Paint()..color = const Color(0xFF6EA8FE));
    final image = await recorder.endRecording().toImage(640, 400);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    // Files for the editor, about 200 KB each.
    final files = [
      for (var i = 0; i < 3; i++) File('${dir.path}/file$i.txt')..writeAsStringSync('line of text number $i in a long file\n' * 5500),
    ];

    Future<void> round() async {
      // Terminals: four, each printing a few thousand lines, then closed.
      final opened = <TermTab>[];
      for (var i = 0; i < 4; i++) {
        core.work.openLocal();
        await waitUntil(tester, () => core.work.termTabs.length == 2 + i, why: 'a new terminal');
        final tab = core.work.termTabs.last;
        opened.add(tab);
        await waitUntil(tester, () => tab.pane.frame?.atPrompt ?? false, seconds: 30, why: 'its shell');
        await runIn(tab.pane, 'seq 1 3000');
      }
      for (final tab in opened) {
        core.work.close(tab);
      }
      await settle(tester, 600);

      // A board with notes, a mind map, a table and a picture, then closed.
      await core.work.newBoard();
      final boardTab = core.work.active! as BoardTab;
      final board = boardTab.board;
      for (var i = 0; i < 40; i++) {
        board.add(BoardItem(id: board.newId(), kind: ItemKind.sticky, x: (i % 8) * 200.0, y: (i ~/ 8) * 200.0, w: 180, h: 180, text: 'Idea $i'));
      }
      board.add(BoardItem(id: 'root', kind: ItemKind.mind, text: 'Plan', x: 0, y: 1200));
      for (var i = 0; i < 10; i++) {
        board.addMindNode(parentId: 'root', text: 'Branch $i');
      }
      board.add(BoardItem(id: board.newId(), kind: ItemKind.image, x: 1700, y: 0, w: 640, h: 400, src: board.addAsset(png)));
      board.commit();
      await settle(tester, 800);
      core.work.close(boardTab);
      await settle(tester, 400);

      // Files in the editor, then closed.
      for (final file in files) {
        await core.work.openInTab(file.path);
      }
      await settle(tester, 600);
      for (final tab in [...core.work.tabs.where((t) => t is! TermTab)]) {
        core.work.close(tab);
      }

      // Every page, then back to the terminal.
      for (final section in [Section.hosts, Section.files, Section.settings, Section.automations, Section.snippets]) {
        core.work.go(section);
        await settle(tester, 300);
      }
      core.work.show(first);
      await settle(tester, 400);
      // The test tool keeps the last text field typed in; typing in the
      // first terminal lets go of a closed one's.
      await runIn(first.pane, 'true');
    }

    final rss = <int>[], heap = <int>[];
    for (var i = 1; i <= 6; i++) {
      step('round $i');
      await round();
      final (live, process, dart) = await measure();
      rss.add(process);
      heap.add(dart);
      debugPrint('SOAK round $i: rss ${process ~/ (1 << 20)} MB, dart heap ${dart ~/ (1 << 20)} MB, alive $live');
      // When something closed is still alive, say what holds it.
      for (final name in const ['TermTab', 'TermController', 'Board', 'EditorFile']) {
        if ((live[name] ?? 0) <= (name.startsWith('Term') ? 1 : 0)) continue;
        await tester.runAsync(() async {
          final classes = await service!.getClassList(isolate);
          final cls = classes.classes!.firstWhere((c) => c.name == name);
          final found = await service.getInstances(isolate, cls.id!, 10);
          for (final ref in found.instances ?? const <vm.ObjRef>[]) {
            final path = await service.getRetainingPath(isolate, ref.id!, 400);
            final steps = [
              for (final e in path.elements ?? const <vm.RetainingObject>[])
                '${(e.value is vm.InstanceRef) ? (e.value as vm.InstanceRef).classRef?.name : e.value?.runtimeType}'
                    '${e.parentField != null ? '.${e.parentField}' : ''}${e.parentListIndex != null ? '[${e.parentListIndex}]' : ''}${e.parentMapKey != null ? '{key}' : ''}',
            ];
            final all = steps.reversed.toList();
            for (var at = 0; at < all.length; at += 8) {
              debugPrint('SOAK held $name [${at ~/ 8}]: ${all.skip(at).take(8).join(' -> ')}');
            }
          }
        });
      }
      // What was closed is gone: one terminal stays, nothing else.
      expect(live['TermTab'], 1, reason: 'terminal tabs alive after round $i');
      expect(live['TermController'], 1, reason: 'terminal sessions alive after round $i');
      expect(live['BoardTab'], 0, reason: 'boards alive after round $i');
      expect(live['Board'], 0, reason: 'board models alive after round $i');
      expect(live['BoardItem'], 0, reason: 'board items alive after round $i');
      expect(live['EditorTab'], 0, reason: 'editor tabs alive after round $i');
      expect(live['EditorFile'], 0, reason: 'editor files alive after round $i');
    }
    // After the first rounds warm up, memory levels off.
    final grewRss = (rss.last - rss[1]) ~/ (1 << 20);
    final grewHeap = (heap.last - heap[1]) ~/ (1 << 20);
    debugPrint('SOAK grew from round 2 to 6: rss $grewRss MB, dart heap $grewHeap MB');
    expect(grewHeap, lessThan(12), reason: 'the Dart heap keeps growing');
    expect(grewRss, lessThan(80), reason: 'the process keeps growing');
  });
}
