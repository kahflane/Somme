import 'package:flutter/foundation.dart';

import '../features/editor/editor_model.dart';

/// One tab in the strip on top: terminals, or files in an editor.
abstract class WorkTab extends ChangeNotifier {
  static int _next = 1;

  /// Names the tab for as long as the app runs.
  final int id = _next++;

  bool pinned = false;
  String? _name;

  /// Rings when the tab's name should be typed anew, in its chip.
  final renameAsk = ValueNotifier<int>(0);

  /// A name the user gave the tab. Without one it names itself.
  String? get name => _name;

  /// The name the tab gives itself: the folder or the program for
  /// terminals, the file for an editor.
  String get autoTitle;
  String get title => _name ?? autoTitle;

  /// Names the tab. A blank name goes back to the automatic one.
  void rename(String text) {
    final clean = text.trim();
    _name = clean.isEmpty ? null : clean;
    notifyListeners();
  }

  void setPinned(bool on) {
    pinned = on;
    notifyListeners();
  }

  @override
  void dispose() {
    renameAsk.dispose();
    super.dispose();
  }
}

/// A tab that is an editor: files open on their own, not beside a terminal.
class EditorTab extends WorkTab {
  EditorTab() {
    group.addListener(_changed);
  }

  final group = EditorGroup();
  EditorFile? _named;

  void _changed() {
    // The tab is named after the file in front, also when that is renamed.
    final front = group.active;
    if (front != _named) {
      _named?.marks.removeListener(notifyListeners);
      _named = front;
      front?.marks.addListener(notifyListeners);
    }
    notifyListeners();
  }

  @override
  String get autoTitle => group.active?.name ?? 'Editor';

  @override
  void dispose() {
    _named?.marks.removeListener(notifyListeners);
    group.removeListener(_changed);
    group.dispose();
    super.dispose();
  }
}
