import '../core/core.dart';
import '../shell/app_shell.dart' show confirm;
import 'open_with.dart';

bool _asked = false;

/// Asks, the first time, whether Somme may go in the system's "Open With".
/// The Mac app says by itself what it opens, so nothing is asked there.
Future<void> askOpenWith() async {
  if (_asked || core.testing || !OpenWith.asks || core.settings['openWith'] != null) return;
  final context = navKey.currentContext;
  if (context == null || !context.mounted) return;
  _asked = true;
  final add = await confirm(
    context,
    title: 'Add Somme to Open With?',
    text:
        'Somme can show up under Open With for text files, and as Open with Somme on folders. '
        'This is only for your user. You can change it later in Settings.',
    action: 'Add',
    cancel: "Don't Add",
    danger: false,
  );
  core.settings.set({'openWith': add});
}
