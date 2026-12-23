import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'sabotage_layer.dart';
import 'theme.dart';
import 'widgets.dart';

/// Wraps the whole app and asks the server every 2 s whether the organisers
/// have terminated the logged-in team. If so, that is all the team sees,
/// whatever round it was in, until it logs out or is brought back. The app
/// underneath keeps its state but takes no taps, keys or focus.
///
/// Not on the TV board, which is public. This sits above the Navigator, so
/// there is no Overlay here: no tooltips, text fields or menus.
class TerminationLayer extends StatefulWidget {
  const TerminationLayer({super.key, required this.child, this.fetch, this.logout});
  final Widget child;

  /// The app's own navigator: logging out here goes back to the first page.
  static final navigator = GlobalKey<NavigatorState>();

  /// For tests.
  final Future<Termination> Function()? fetch;
  final Future<void> Function()? logout;

  @override
  State<TerminationLayer> createState() => _TerminationLayerState();
}

class _TerminationLayerState extends State<TerminationLayer> {
  late final Future<Termination> Function() _fetch = widget.fetch ?? HuntApi().termination;
  Timer? _poll;
  bool _busy = false;
  String? _token; // the login [_out] belongs to
  Termination _out = const Termination();

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _load());
    SabotageLayer.suspended.addListener(_screenChanged);
  }

  @override
  void dispose() {
    _poll?.cancel();
    SabotageLayer.suspended.removeListener(_screenChanged);
    super.dispose();
  }

  /// The TV board opens and closes mid-build, so wait a frame.
  void _screenChanged() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });

  Future<void> _load() async {
    final token = HuntApi.token;
    if (token != _token) {
      _token = token;
      if (_out.terminated) setState(() => _out = const Termination());
    }
    if (token == null || HuntApi.isAdmin || _busy) return;
    _busy = true;
    try {
      final t = await _fetch();
      if (!mounted || token != HuntApi.token) return;
      if (t.terminated && !_out.terminated) FocusManager.instance.primaryFocus?.unfocus();
      if (t.terminated != _out.terminated || t.reason != _out.reason) setState(() => _out = t);
    } catch (_) {
      // offline: keep what we know
    } finally {
      _busy = false;
    }
  }

  Future<void> _logout() async {
    await (widget.logout ?? HuntApi().logout)();
    if (!mounted) return;
    setState(() => _out = const Termination());
    TerminationLayer.navigator.currentState?.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final out = _out.terminated && !SabotageLayer.suspended.value;
    // The child keeps the same place in the tree throughout, and so its state.
    return Stack(textDirection: TextDirection.ltr, children: [
      Positioned.fill(
        child: ExcludeSemantics(
          excluding: out,
          child: IgnorePointer(
            ignoring: out,
            child: ExcludeFocus(excluding: out, child: widget.child),
          ),
        ),
      ),
      if (out) Positioned.fill(child: _TerminatedScreen(reason: _out.reason, onLogout: _logout)),
    ]);
  }
}

class _TerminatedScreen extends StatelessWidget {
  const _TerminatedScreen({required this.reason, required this.onLogout});
  final String reason;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) => Material(
        color: HuntColors.night,
        child: Stack(fit: StackFit.expand, children: [
          const HuntBackdrop(calm: true),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Container(
                    padding: const EdgeInsets.all(28),
                    decoration: HuntStyle.card(accent: HuntColors.danger),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.block_rounded, size: 64, color: HuntColors.danger),
                      const SizedBox(height: 14),
                      Text('Your team has been terminated',
                          textAlign: TextAlign.center,
                          style: HuntFonts.display(
                              fontSize: 28, fontWeight: FontWeight.w800, color: HuntColors.danger, height: 1.2)),
                      if (reason.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text('Reason: $reason',
                            textAlign: TextAlign.center,
                            style: HuntFonts.body(
                                fontSize: 18, fontWeight: FontWeight.w700, color: HuntColors.parchment, height: 1.35)),
                      ],
                      const SizedBox(height: 14),
                      Text('The organisers have ended the hunt for your team. You cannot play any more rounds. '
                          'If you think this is a mistake, talk to an organiser.',
                          textAlign: TextAlign.center,
                          style: HuntFonts.body(fontSize: 16, color: HuntColors.parchment, height: 1.4)),
                      const SizedBox(height: 20),
                      GhostButton(icon: Icons.logout_rounded, label: 'Log out', color: HuntColors.seal, onTap: onLogout),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}
