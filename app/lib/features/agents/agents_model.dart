import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../platform/native.dart';
import '../../src/rust/api/agents.dart' as ag;

/// The agents' side of the app: whether they can connect, what they ran,
/// and the questions the guard has for the user.
class AgentsModel extends ChangeNotifier {
  ag.AgentsStateDto? state;
  final List<ag.GuardAskDto> _asks = [];
  StreamSubscription<ag.AgentsEvent>? _events;

  /// The question waiting for an answer now.
  ag.GuardAskDto? get asking => _asks.isEmpty ? null : _asks.first;

  /// Starts listening. One stream for the whole life of the app.
  void start() {
    _events ??= ag.agentsEvents().listen(_on);
    refresh();
  }

  void refresh() {
    try {
      state = ag.agentsState();
    } on Object {
      // The core is still starting. It says when there is something new.
    }
    notifyListeners();
  }

  void _on(ag.AgentsEvent event) {
    switch (event) {
      case ag.AgentsEvent_Changed():
        refresh();
      case ag.AgentsEvent_Settings():
        core.settings.load();
        refresh();
      case ag.AgentsEvent_Ask(:final field0):
        _asks.add(field0);
        // The user may be in another app.
        Native.notify('Somme is waiting for you', switch (field0.question) {
          final question? => '${field0.who} asks: $question',
          null => '${field0.who} wants to run a command on ${field0.host}.',
        });
        notifyListeners();
    }
  }

  void answer(ag.GuardAskDto ask, {required bool allow}) {
    ag.guardAnswer(id: ask.id, allow: allow);
    _asks.remove(ask);
    notifyListeners();
  }
}

final agentsModel = AgentsModel();
