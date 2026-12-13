import 'package:flutter/foundation.dart';

import '../../src/rust/api/devices.dart' as dv;

/// The user's other computers, signed in to the same account, and the
/// terminals they have open on this one.
class DevicesModel extends ValueNotifier<dv.DevicesDto?> {
  DevicesModel() : super(null);

  /// The other computers, by name.
  List<dv.DeviceDto> get others => value?.others ?? const [];

  /// Terminals other computers have open here now.
  List<dv.VisitDto> get visits => value?.visits ?? const [];

  /// Whether other computers may open terminals here.
  bool get allowed => value?.allowed ?? false;

  /// What is known now, without asking the account.
  void read() {
    try {
      value = dv.devicesNow();
    } on Object {
      // Not started yet.
    }
  }

  /// Reads the account's list again and writes this computer into it. It
  /// needs the vault open.
  Future<void> refresh() async {
    try {
      value = await dv.devicesRefresh();
    } on Object {
      read();
    }
  }

  Future<void> allow(bool on) async {
    await dv.devicesAllow(allow: on);
    read();
  }

  void forget(String id) {
    dv.devicesForget(id: id);
    read();
  }

  void endVisit(int id) => dv.devicesEndVisit(id: id);
}

/// When another computer last ran Somme, in words.
String seenWhen(int seconds) {
  if (seconds <= 0) return 'Not seen yet';
  final ago = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
  if (ago.inMinutes < 2) return 'Seen just now';
  if (ago.inHours < 1) return 'Seen ${ago.inMinutes} min ago';
  if (ago.inDays < 1) return 'Seen ${ago.inHours} h ago';
  if (ago.inDays < 2) return 'Seen yesterday';
  return 'Seen ${ago.inDays} days ago';
}

/// A computer's system, in words.
String systemName(String os) => switch (os) {
  'macos' => 'Mac',
  'windows' => 'Windows',
  'linux' => 'Linux',
  _ => 'Computer',
};
