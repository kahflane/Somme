import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../platform/platform_info.dart' as os;
import '../../theme/tokens.dart';
import '../../widgets/controls.dart';
import '../../widgets/motion.dart';
import '../../widgets/surfaces.dart';

/// Stands in front of a page of saved things until the vault is open.
/// Terminals and Settings never wait for it, and locking leaves terminals
/// as they are.
class VaultGate extends StatelessWidget {
  const VaultGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    return ListenableBuilder(
      listenable: Listenable.merge([core.vault, core.work]),
      builder: (context, _) {
        final vault = core.vault;
        final Widget shown;
        if (vault.unlocked) {
          shown = KeyedSubtree(key: const ValueKey('open'), child: child);
        } else if (core.work.active != null) {
          // Behind a tab nothing is drawn, so the password box never takes
          // the keyboard from a terminal.
          shown = const SizedBox.expand(key: ValueKey('behind'));
        } else if (vault.ready) {
          shown = const VaultScreen(key: ValueKey('vault'));
        } else if (vault.error != null) {
          shown = Center(
            key: const ValueKey('error'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    vault.error!,
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: t.bad, height: 1.45),
                  ),
                  const SizedBox(height: 14),
                  WButton(label: 'Try Again', height: 28, onTap: vault.refresh),
                ],
              ),
            ),
          );
        } else {
          shown = const Center(
            key: ValueKey('wait'),
            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        return AnimatedSwitcher(
          duration: Motion.of(320),
          switchInCurve: Motion.smooth,
          switchOutCurve: Motion.exit,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: Tween(begin: .985, end: 1.0).animate(animation), child: child),
          ),
          child: shown,
        );
      },
    );
  }
}

/// Makes the master password the first time, and asks for it after that.
class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  final _password = TextEditingController();
  final _again = TextEditingController();
  final _againFocus = FocusNode();
  bool _remember = true;
  bool _busy = false;
  String? _error;

  bool get _isNew => !(core.vault.status?.initialized ?? false);

  // The vault can turn out to be set after all, as when sync brings the
  // account's in: then the form changes from making one to unlocking it.
  void _vaultChanged() => setState(() {});

  @override
  void initState() {
    super.initState();
    core.vault.addListener(_vaultChanged);
  }

  @override
  void dispose() {
    core.vault.removeListener(_vaultChanged);
    _password.dispose();
    _again.dispose();
    _againFocus.dispose();
    _shake.dispose();
    super.dispose();
  }

  void _fail(String why) => setState(() {
    _error = why;
    _busy = false;
    _shake.forward(from: 0);
  });

  Future<void> _go() async {
    if (_busy) return;
    final password = _password.text;
    if (password.isEmpty) return _fail('Type your master password.');
    if (_isNew && password != _again.text) return _fail('The two passwords are not the same.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = _isNew ? await core.vault.setup(password, remember: _remember) : await core.vault.unlock(password, remember: _remember);
    if (!mounted) return;
    if (error != null) _fail(error);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tk;
    final isNew = _isNew;
    final card = SizedBox(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: Image.asset('assets/brand/icon.png', width: 76, height: 76, filterQuality: FilterQuality.medium)).pop(origin: Alignment.center),
          const SizedBox(height: 14),
          Text(isNew ? 'Welcome to Somme' : 'Unlock Somme', textAlign: TextAlign.center, style: t.largeTitle).rise(1),
          const SizedBox(height: 6),
          Text(
            isNew
                ? 'Make a master password. It locks your hosts, keys and passwords on this ${os.deviceWord}. Nobody can bring it back if you forget it.'
                : 'Type your master password to open your hosts and keys.',
            textAlign: TextAlign.center,
            style: t.small.copyWith(height: 1.45),
          ).rise(2),
          const SizedBox(height: 20),
          WField(
            controller: _password,
            autofocus: true,
            obscure: true,
            hint: 'Master password',
            height: 34,
            radius: 9,
            onSubmitted: (_) => isNew ? _againFocus.requestFocus() : _go(),
          ).rise(3),
          if (isNew) ...[
            const SizedBox(height: 8),
            WField(controller: _again, focusNode: _againFocus, obscure: true, hint: 'Type it again', height: 34, radius: 9, onSubmitted: (_) => _go()).rise(4),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('Keep unlocked on this ${os.deviceWord}', style: t.body.copyWith(height: 1.2))),
              WSwitch(value: _remember, label: 'Keep unlocked', onChanged: (v) => setState(() => _remember = v)),
            ],
          ).rise(5),
          const SizedBox(height: 16),
          WButton(
            label: _busy ? (isNew ? 'Making your vault' : 'Unlocking') : (isNew ? 'Make vault' : 'Unlock'),
            primary: true,
            height: 34,
            radius: 9,
            expand: true,
            onTap: _busy ? null : _go,
          ).rise(6),
          AnimatedSize(
            duration: Motion.medium,
            curve: Motion.smooth,
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: t.small.copyWith(color: t.bad),
                    ),
                  ),
          ),
        ],
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        // A wrong password shakes the card.
        child: AnimatedBuilder(
          animation: _shake,
          builder: (context, child) => Transform.translate(offset: Offset(math.sin(_shake.value * math.pi * 5) * 7 * (1 - _shake.value), 0), child: child),
          child: GlassPanel(radius: 18, padding: const EdgeInsets.fromLTRB(28, 28, 28, 24), child: card),
        ),
      ),
    );
  }
}
