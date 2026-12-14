import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/core.dart';
import '../../src/rust/api/auto_chat.dart' as ac;
import '../../src/rust/api/automations.dart' as au;
import 'flow_edit.dart';

/// One thing a turn shows, in the order it happened.
sealed class ChatItem {}

/// What the assistant said, as Markdown.
class SaidItem extends ChatItem {
  SaidItem(this.text);
  final String text;
}

/// A tool call that runs or reads something, and what came back.
class RunItem extends ChatItem {
  RunItem(this.id, this.line);
  final String id, line;
  String? result;
  bool open = false;

  bool get failed {
    final said = result;
    if (said == null) return false;
    if (said.startsWith('Not done')) return true;
    final first = said.split('\n').first;
    if (!first.startsWith('Exit code: ')) return false;
    final code = int.tryParse(first.substring('Exit code: '.length).trim());
    return code != null && code != 0;
  }
}

/// A change waiting for the user's OK.
class ApproveItem extends ChatItem {
  ApproveItem(this.id, this.title, this.place, this.detail, this.why, this.forGood);
  final int id;
  final String title, place, detail, why;
  final bool forGood;
  bool waiting = true;

  /// `once`, `rest` or `no`. Null when it was never answered.
  String? chose;
}

/// The guard wants the user's OK first.
class GuardItem extends ChatItem {
  GuardItem(this.id, this.host, this.script, this.reason);
  final int id;
  final String host, script, reason;
  bool waiting = true;
  bool? chose;
}

/// A question from the assistant.
class QuestionItem extends ChatItem {
  QuestionItem(this.id, this.text, this.details, this.choices);
  final int id;
  final String text, details;
  final List<String> choices;
  bool waiting = true;
  String? said;
}

/// A change it made to the steps.
class ChangeItem extends ChatItem {
  ChangeItem(this.text);
  final String text;
}

/// A short line, like a skill it read.
class LineItem extends ChatItem {
  LineItem(this.icon, this.text);
  final IconData icon;
  final String text;
}

/// Its to-do list.
class PlanItem extends ChatItem {
  PlanItem(this.todos);
  final List<ac.ChatTodoDto> todos;
}

/// Putting back what a turn deleted or changed.
enum PutBack { no, working, done }

/// The user's message and all the assistant did about it.
class ChatTurn {
  ChatTurn({required this.you, required this.files, required this.before});

  final String you;

  /// The names of the files sent with it.
  final List<String> files;

  /// The flow as it was before this turn, to undo it.
  final String before;

  final items = <ChatItem>[];

  /// The end of what it is writing now, or the tool it is calling.
  String live = '';
  String? error;
  bool working = true;
  bool undone = false;

  /// What its changes deleted or changed, kept in the Somme bin.
  final kept = <ac.ChatKeptDto>[];
  PutBack putBack = PutBack.no;
  String putBackSaid = '';

  bool get changedSteps => items.any((item) => item is ChangeItem);

  bool get waitsForYou => items.any(
    (item) => switch (item) {
      ApproveItem(:final waiting) || GuardItem(:final waiting) || QuestionItem(:final waiting) => waiting,
      _ => false,
    },
  );

  /// What it said, and why it stopped, to copy.
  String get copied {
    final parts = [
      for (final item in items)
        if (item is SaidItem) item.text.trim(),
      error ?? '',
    ];
    return parts.where((part) => part.isNotEmpty).join('\n\n');
  }
}

/// What shows while it calls a tool.
String toolWords(String name) => switch (name) {
  'exec_command' => 'Running a command…',
  'read_file' => 'Reading a file…',
  'apply_patch' => 'Changing files…',
  'http_request' => 'Sending a request…',
  'ask_user' => 'Asking you…',
  'read_skill' => 'Reading a skill…',
  'remember' => 'Remembering…',
  'make_automatic' => 'Making it automatic…',
  'todo' => 'Planning…',
  'web_search' => 'Searching the web…',
  'read_page' => 'Reading a page…',
  'save_skill' => 'Saving a skill…',
  'add_node' => 'Adding a step…',
  'update_node' => 'Changing a step…',
  'connect' => 'Joining steps…',
  'remove' => 'Removing a step…',
  'set_start' => 'Setting when it runs…',
  _ when name.startsWith('mcp__') => 'Using a tool server…',
  _ => 'Working…',
};

/// The end of what the LLM is writing, on one short run of lines.
String? liveTail(String live) {
  const shown = 240;
  // Plain words: Markdown marks would show as they are.
  final flat = live.replaceAll(RegExp(r'[*`#]'), '').split(RegExp(r'\s+')).where((word) => word.isNotEmpty && word != '-').join(' ');
  if (flat.isEmpty) return null;
  final runes = flat.runes.toList();
  if (runes.length <= shown) return flat;
  return '…${String.fromCharCodes(runes.sublist(runes.length - shown))}';
}

/// The last [count] lines of [text], marked when cut.
String lastLines(String text, int count) {
  final lines = text.trimRight().split('\n');
  if (lines.length <= count) return lines.join('\n');
  return '(${lines.length - count} lines above)\n${lines.sublist(lines.length - count).join('\n')}';
}

/// The chat of one open automation: the assistant does a job with the
/// user, who OKs each change, and puts the steps on the canvas.
class FlowChat extends ChangeNotifier {
  FlowChat(this.edit);
  final FlowEdit edit;

  static int _made = 0;

  /// What the core knows this chat by.
  final String key = 'chat-${++_made}';

  final turns = <ChatTurn>[];

  /// What is typed and not sent yet. Kept here so it stays when another tab shows.
  final input = TextEditingController();
  StreamSubscription<ac.ChatEventDto>? _events;
  bool _gone = false;

  /// Goes up when the newest part should come into view.
  final toEnd = ValueNotifier<int>(0);

  bool get working => _events != null;

  /// The turn whose steps can be undone, and the turns after it with it:
  /// the newest that changed the steps and is not undone.
  int? get undoable {
    if (working) return null;
    for (var i = turns.length - 1; i >= 0; i--) {
      if (!turns[i].undone && turns[i].changedSteps) return i;
    }
    return null;
  }

  /// The question the newest turn waits on, if any.
  QuestionItem? get _question {
    final turn = turns.lastOrNull;
    if (turn == null || !turn.working) return null;
    for (final item in turn.items.reversed) {
      if (item is QuestionItem && item.waiting) return item;
    }
    return null;
  }

  /// Sends what was typed. False when it was not taken, and stays typed.
  bool send(String typed) {
    final text = typed.trim();
    if (text.isEmpty || _gone) return false;
    // Words typed while a question waits answer it.
    if (_question case final question?) {
      reply(question, text);
      return true;
    }
    if (working || !ac.autoChatAllowed()) return false;
    turns.add(ChatTurn(you: text, files: ac.autoChatAttached(), before: edit.draft.encode()));
    _start(text, retry: false);
    return true;
  }

  /// Works on the newest turn.
  void _start(String text, {required bool retry}) {
    final turn = turns.last;
    _events = ac
        .autoChatSend(chat: key, turn: turns.length - 1, text: text, document: edit.draft.encode(), retry: retry)
        .listen(
          (event) => _on(turn, event),
          onError: (Object e) => _end(turn, sayError(e)),
          onDone: () {
            if (turn.working) _end(turn, 'The assistant stopped.');
          },
        );
    toEnd.value++;
    notifyListeners();
  }

  void _on(ChatTurn turn, ac.ChatEventDto event) {
    if (_gone || !turn.working) return;
    switch (event) {
      case ac.ChatEventDto_Words(:final field0):
        turn.live += field0;
        // Only its end shows.
        if (turn.live.length > 4000) turn.live = turn.live.substring(turn.live.length - 2000);
      case ac.ChatEventDto_Calling(:final field0):
        turn.live = toolWords(field0);
      case ac.ChatEventDto_Said(:final field0):
        turn.live = '';
        turn.items.add(SaidItem(field0));
      case ac.ChatEventDto_Doing(:final id, :final name, :final line):
        turn.live = '';
        switch (name) {
          case 'exec_command' || 'read_file' || 'apply_patch' || 'http_request' || 'web_search' || 'read_page':
            turn.items.add(RunItem(id, line));
          case 'read_skill':
            turn.items.add(LineItem(LucideIcons300.bookOpen, line));
          case 'save_skill':
            turn.items.add(LineItem(LucideIcons300.bookPlus, line));
          case 'remember':
            turn.items.add(LineItem(LucideIcons300.brain, line));
          default:
            if (name.startsWith('mcp__')) turn.items.add(RunItem(id, line));
        }
      case ac.ChatEventDto_Done(:final id, :final result):
        turn.live = '';
        for (final item in turn.items) {
          if (item is RunItem && item.id == id) {
            // What failed shows at once.
            item.open = result.startsWith('Not done');
            item.result = result;
            break;
          }
        }
      case ac.ChatEventDto_Todos(:final field0):
        turn.live = '';
        // One list a turn, kept where the newest work is.
        turn.items.removeWhere((item) => item is PlanItem);
        if (field0.isNotEmpty) turn.items.add(PlanItem(field0));
      case ac.ChatEventDto_Kept(:final field0):
        turn.live = '';
        turn.kept.add(field0);
        turn.items.add(
          LineItem(LucideIcons300.archive, 'What it deleted or changed on ${field0.host ?? 'this computer'} is kept in the Somme bin for 7 days.'),
        );
      case ac.ChatEventDto_Approve(:final id, :final title, :final place, :final detail, :final why, :final forGood):
        turn.items.add(ApproveItem(id, title, place, detail, why, forGood));
      case ac.ChatEventDto_Guard(:final id, :final host, :final script, :final reason):
        turn.items.add(GuardItem(id, host, script, reason));
      case ac.ChatEventDto_Question(:final id, :final question, :final details, :final choices):
        turn.items.add(QuestionItem(id, question, details, choices));
      case ac.ChatEventDto_Draft(:final document, :final change, :final reshaped):
        turn.items.add(ChangeItem(change));
        edit.replace(document);
        if (reshaped) edit.fit.value++;
      case ac.ChatEventDto_Ended(:final error):
        _end(turn, error);
        return;
    }
    toEnd.value++;
    notifyListeners();
  }

  void _end(ChatTurn turn, String? error) {
    _events?.cancel();
    _events = null;
    turn.working = false;
    turn.live = '';
    // Anything still waiting on the user is past.
    for (final item in turn.items) {
      switch (item) {
        case ApproveItem():
          item.waiting = false;
        case GuardItem():
          item.waiting = false;
        case QuestionItem():
          item.waiting = false;
        default:
      }
    }
    turn.error = error;
    if (_gone) return;
    toEnd.value++;
    notifyListeners();
  }

  /// Stops the turn going on. What it changed stays, to keep, put back or undo.
  void stop() {
    final turn = turns.lastOrNull;
    if (!working || turn == null) return;
    ac.autoChatStop(chat: key);
    _end(turn, 'Stopped.');
  }

  /// Asks again for the newest turn, after it failed or was stopped. What
  /// it changed in the steps is put back first.
  void retry(int index) {
    if (working || index + 1 != turns.length || !ac.autoChatAllowed()) return;
    final turn = turns[index];
    final undo = turn.changedSteps && !turn.undone;
    turn.items.clear();
    turn.error = null;
    turn.working = true;
    turn.undone = false;
    if (undo) _putStepsBack(turn.before);
    _start(turn.you, retry: true);
  }

  /// Puts the steps back as they were before turn [index], and every turn after it.
  void undo(int index) {
    if (working || index >= turns.length) return;
    for (final turn in turns.skip(index)) {
      turn.undone = true;
    }
    _putStepsBack(turns[index].before);
    notifyListeners();
  }

  void _putStepsBack(String before) {
    try {
      edit.replace(au.autoTidy(document: before));
    } on Object {
      edit.replace(before);
    }
    edit.fit.value++;
  }

  /// Puts back what turn [index]'s changes deleted or changed, from the Somme bin.
  Future<void> putBack(int index) async {
    final turn = turns[index];
    if (turn.kept.isEmpty || turn.putBack != PutBack.no) return;
    turn.putBack = PutBack.working;
    notifyListeners();
    try {
      turn.putBackSaid = await ac.autoChatPutBack(kept: turn.kept);
    } on Object catch (e) {
      turn.putBackSaid = 'Could not put them back: ${sayError(e)}';
    }
    turn.putBack = PutBack.done;
    if (_gone) return;
    toEnd.value++;
    notifyListeners();
  }

  void approve(ApproveItem item, String choice) {
    if (!item.waiting) return;
    ac.autoChatApprove(id: item.id, choice: choice);
    item.waiting = false;
    item.chose = choice;
    notifyListeners();
  }

  void guard(GuardItem item, {required bool allow}) {
    if (!item.waiting) return;
    ac.autoChatGuard(id: item.id, allow: allow);
    item.waiting = false;
    item.chose = allow;
    notifyListeners();
  }

  void reply(QuestionItem item, String text) {
    if (!item.waiting) return;
    ac.autoChatReply(id: item.id, text: text);
    item.waiting = false;
    item.said = text;
    toEnd.value++;
    notifyListeners();
  }

  void toggle(RunItem item) {
    item.open = !item.open;
    notifyListeners();
  }

  /// Ends the chat, as its automation closes.
  void close() {
    if (_gone) return;
    _gone = true;
    _events?.cancel();
    _events = null;
    ac.autoChatClose(chat: key);
  }

  @override
  void dispose() {
    close();
    input.dispose();
    toEnd.dispose();
    super.dispose();
  }
}
