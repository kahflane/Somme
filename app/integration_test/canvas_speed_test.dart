// How smoothly a big board pans and zooms. Not part of the usual run: it
// only reports frame times. Run it on an optimized build:
//
//   flutter drive -d macos --profile --driver test_driver/integration_test.dart \
//     --target integration_test/canvas_speed_test.dart
//
// The numbers land in build/integration_response_data.json.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:somme/core/core.dart';
import 'package:somme/features/board/board_model.dart';
import 'package:somme/features/board/board_tab.dart';
import 'package:somme/features/board/board_view.dart';
import 'package:somme/main.dart';

import 'support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a big board pans and zooms', (tester) async {
    await startRealApp();
    final dir = Directory.systemTemp.createTempSync('somme-speed');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A left-over temp folder is fine.
      }
    });
    await tester.pumpWidget(SommeApp(testDir: dir.path));
    await waitUntil(tester, () => core.work.termTabs.isNotEmpty, why: 'the first terminal');
    await core.work.newBoard();
    await waitUntil(tester, () => core.work.active is BoardTab, why: 'a board tab');
    final board = (core.work.active! as BoardTab).board;

    // 600 things in a grid, and an arrow from each note to the next one.
    const kinds = [ItemKind.sticky, ItemKind.shape, ItemKind.text, ItemKind.sticky, ItemKind.table];
    final ids = <String>[];
    for (var i = 0; i < 600; i++) {
      final kind = kinds[i % kinds.length];
      final item = BoardItem(
        id: board.newId(),
        kind: kind,
        x: (i % 30) * 220.0,
        y: (i ~/ 30) * 170.0,
        w: kind == ItemKind.table ? 180 : 160,
        h: 110,
        text: kind == ItemKind.table ? '' : 'Thing $i\nwith a second line',
        cells: kind == ItemKind.table
            ? [
                ['Name', 'Count'],
                ['a', '$i'],
                ['b', '${i * 2}'],
              ]
            : null,
      );
      board.add(item, pick: false);
      ids.add(item.id);
    }
    for (var i = 0; i + 1 < ids.length; i += 3) {
      board.add(BoardItem(id: board.newId(), kind: ItemKind.arrow, from: ArrowEnd.item(ids[i]), to: ArrowEnd.item(ids[i + 1])), pick: false);
    }
    board.commit();
    await settle(tester, 800);
    tester.state<BoardViewState>(find.byType(BoardView)).zoomAt(Offset.zero, 1);
    await settle(tester, 400);

    final middle = tester.getCenter(find.byType(BoardView));
    final pad = TestPointer(7, ui.PointerDeviceKind.trackpad);
    var clock = Duration.zero;
    Future<void> frame(PointerEvent event) async {
      await tester.sendEventToBinding(event);
      await tester.pump();
      clock += const Duration(milliseconds: 8);
    }

    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    Future<void> pan() async {
      // Two fingers across the board, about 2 seconds, then a flick.
      await frame(pad.panZoomStart(middle, timeStamp: clock));
      for (var i = 1; i <= 240; i++) {
        await frame(pad.panZoomUpdate(middle, pan: Offset(-6.0 * i, -2.5 * i), timeStamp: clock));
      }
      await frame(pad.panZoomEnd(timeStamp: clock));
      for (var i = 0; i < 60; i++) {
        await tester.pump();
      }
    }

    await binding.watchPerformance(pan, reportKey: 'pan');
    await binding.watchPerformance(() async {
      // A pinch out to 3x and back in to a fifth.
      await frame(pad.panZoomStart(middle, timeStamp: clock));
      for (var i = 1; i <= 120; i++) {
        await frame(pad.panZoomUpdate(middle, scale: 1 + 2 * i / 120, timeStamp: clock));
      }
      for (var i = 1; i <= 160; i++) {
        await frame(pad.panZoomUpdate(middle, scale: 3 - 2.8 * i / 160, timeStamp: clock));
      }
      await frame(pad.panZoomEnd(timeStamp: clock));
      for (var i = 0; i < 60; i++) {
        await tester.pump();
      }
    }, reportKey: 'pinch');
    // Zoomed out, with everything in view.
    await binding.watchPerformance(pan, reportKey: 'far');
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fadePointers;
  });
}
