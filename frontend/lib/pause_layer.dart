import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'pause.dart';
import 'sabotage_layer.dart';
import 'theme.dart';
import 'widgets.dart';

/// What this device shows while the game is paused.
enum _View { none, strip, screen }

/// Wraps the whole app, outermost (MaterialApp.builder), and asks the server
/// every 2 s whether the organisers have paused the game or sent an
/// announcement. While they have, everyone sees that and nothing else: the app
/// underneath keeps its state but takes no taps, keys or focus.
///
/// The organiser logged in as admin can keep working, with a strip along the
/// bottom to resume. The TV board shows the full screen whoever is logged in.
///
/// This sits above the Navigator, so there is no Overlay here: no tooltips,
/// text fields or menus.
class PauseLayer extends StatefulWidget {
  const PauseLayer({super.key, required this.child, this.seatPhone = false});
  final Widget child;

  /// A Round 9 phone (/?seat=): nobody logs in there, so it gets no login way out.
  final bool seatPhone;

  @override
  State<PauseLayer> createState() => _PauseLayerState();
}

class _PauseLayerState extends State<PauseLayer> {
  final _api = HuntApi();
  final _childFocus = FocusNode(debugLabel: 'PauseLayer child', canRequestFocus: false, skipTraversal: true);
  Timer? _poll;
  Timer? _gameOnTimer;
  bool _polling = false;

  _View _view = _View.none;
  bool _loginOffered = false;
  bool _adminHere = false;
  int? _hiddenId; // full screen put away here so an organiser can log in
  FocusNode? _focusBefore;

  bool _wasPaused = false;
  bool _gameOn = false;
  bool _resuming = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    HuntPause.state.addListener(_update);
    SabotageLayer.suspended.addListener(_tvChanged);
    _update();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    HuntPause.state.removeListener(_update);
    SabotageLayer.suspended.removeListener(_tvChanged);
    _poll?.cancel();
    _gameOnTimer?.cancel();
    _childFocus.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    _update(); // login and logout tell nobody, so look on every tick
    if (_polling) return;
    _polling = true;
    await HuntPause.refresh(_api);
    _polling = false;
  }

  /// The TV board opens and closes mid-build, so wait a frame.
  void _tvChanged() => WidgetsBinding.instance.addPostFrameCallback((_) => _update());

  void _update() {
    if (!mounted) return;
    final b = HuntPause.state.value;
    final loggedIn = HuntApi.token != null;
    final admin = loggedIn && HuntApi.isAdmin;
    final tv = SabotageLayer.suspended.value;
    if (!b.paused || loggedIn) _hiddenId = null;

    final view = !b.paused
        ? _View.none
        : admin && !tv
            ? _View.strip
            : _hiddenId == b.id && !tv
                ? _View.none
                : _View.screen;

    final block = view == _View.screen, blocked = _view == _View.screen;
    if (block && !blocked) {
      final f = FocusManager.instance.primaryFocus;
      _focusBefore = f != null && f.ancestors.contains(_childFocus) ? f : null;
    } else if (!block && blocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _giveFocusBack());
    }

    if (_wasPaused && !b.paused) {
      _gameOn = true;
      _gameOnTimer?.cancel();
      _gameOnTimer = Timer(const Duration(milliseconds: 1800), () => setState(() => _gameOn = false));
    } else if (b.paused) {
      _gameOnTimer?.cancel();
      _gameOn = false;
    }
    if (!b.paused) _error = null;
    _wasPaused = b.paused;

    setState(() {
      _view = view;
      _adminHere = admin;
      _loginOffered = !loggedIn && !tv && !widget.seatPhone;
    });
  }

  void _giveFocusBack() {
    final f = _focusBefore;
    _focusBefore = null;
    if (!mounted || _view == _View.screen || f == null) return;
    if (!(f.context?.mounted ?? false) || !f.canRequestFocus) return;
    // Something underneath may already have taken the focus for itself.
    final now = FocusManager.instance.primaryFocus;
    if (now != null && now is! FocusScopeNode && now.ancestors.contains(_childFocus)) return;
    f.requestFocus();
  }

  void _hideForLogin() {
    _hiddenId = HuntPause.state.value.id;
    _update();
  }

  Future<void> _resume() async {
    if (_resuming) return;
    setState(() {
      _resuming = true;
      _error = null;
    });
    String? error;
    try {
      await _api.adminResume();
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Cannot reach the hunt server. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _resuming = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = HuntPause.state.value;
    final blocked = _view == _View.screen;
    // The child keeps the same place in the tree throughout, and so its state.
    return Stack(textDirection: TextDirection.ltr, children: [
      Positioned.fill(
        child: Column(children: [
          Expanded(
            child: ExcludeSemantics(
              excluding: blocked,
              child: IgnorePointer(
                ignoring: blocked,
                child: Focus(
                  focusNode: _childFocus,
                  canRequestFocus: false,
                  skipTraversal: true,
                  includeSemantics: false,
                  descendantsAreFocusable: !blocked,
                  child: widget.child,
                ),
              ),
            ),
          ),
          if (_view == _View.strip) _AdminStrip(broadcast: b, busy: _resuming, error: _error, onResume: _resume),
        ]),
      ),
      if (blocked)
        Positioned.fill(
          child: _PausedScreen(
            broadcast: b,
            onLogin: _loginOffered ? _hideForLogin : null,
            onResume: _adminHere ? _resume : null,
            busy: _resuming,
            error: _error,
          ),
        ),
      if (_gameOn) const Positioned.fill(child: IgnorePointer(child: _GameOn())),
    ]);
  }
}

/// The organiser's own reminder that everyone else is stopped.
class _AdminStrip extends StatelessWidget {
  const _AdminStrip({required this.broadcast, required this.busy, required this.error, required this.onResume});
  final Broadcast broadcast;
  final bool busy;
  final String? error;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: HuntColors.seal,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
          child: Row(children: [
            Icon(broadcast.isAnnouncement ? Icons.campaign_rounded : Icons.pause_circle_filled_rounded,
                color: HuntColors.cream, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(broadcast.isAnnouncement ? 'Announcement showing to everyone' : 'Game paused for everyone',
                    style: HuntFonts.body(fontSize: 15.5, fontWeight: FontWeight.w700, color: HuntColors.cream, height: 1.1)),
                if (error != null)
                  Text(error!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: HuntFonts.body(fontSize: 14, color: HuntColors.cream, height: 1.15)),
              ]),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: busy ? null : onResume,
              style: FilledButton.styleFrom(
                backgroundColor: HuntColors.cream,
                foregroundColor: HuntColors.seal,
                disabledBackgroundColor: HuntColors.cream.withValues(alpha: 0.7),
                disabledForegroundColor: HuntColors.seal,
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: busy
                  ? const SizedBox.square(
                      dimension: 16, child: CircularProgressIndicator(strokeWidth: 2.2, color: HuntColors.seal))
                  : const Icon(Icons.play_arrow_rounded, size: 20),
              label: const Text('Resume'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The full screen everyone sees: "Game paused", or the announcement on a sheet
/// of paper framed in red wax. Sizes follow the window, phone to TV.
class _PausedScreen extends StatelessWidget {
  const _PausedScreen({
    required this.broadcast,
    required this.onLogin,
    required this.onResume,
    required this.busy,
    required this.error,
  });
  final Broadcast broadcast;
  final VoidCallback? onLogin;
  final VoidCallback? onResume;
  final bool busy;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: HuntColors.night,
      child: Stack(fit: StackFit.expand, children: [
        const HuntBackdrop(calm: true),
        SafeArea(
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            final unit = math.min(w, h * 1.4); // what the type scales with
            return Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: (w * 0.05).clamp(14.0, 90.0), vertical: (h * 0.03).clamp(8.0, 40.0)),
              child: Column(children: [
                Expanded(
                  child: Center(
                    // A new pause or announcement while this is up plays in afresh.
                    child: FadeSlideIn(
                      key: ValueKey(broadcast.id),
                      dy: 24,
                      child: broadcast.isAnnouncement ? _announcement(unit, h) : _pause(unit, h),
                    ),
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: HuntFonts.body(fontSize: 16, fontWeight: FontWeight.w700, color: HuntColors.danger)),
                  ),
                if (onResume != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: SizedBox(
                      width: 280,
                      child: GoldButton(
                          label: 'Resume game', icon: Icons.play_arrow_rounded, height: 48, loading: busy, onTap: onResume),
                    ),
                  ),
                if (onLogin != null)
                  TextButton(
                    onPressed: onLogin,
                    style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
                    child: const Text('Organiser login'),
                  ),
              ]),
            );
          }),
        ),
      ]),
    );
  }

  Widget _stopped(double unit) => Text(
        'All clocks are stopped. The game continues when the organisers resume.',
        textAlign: TextAlign.center,
        style: HuntFonts.body(
            fontSize: (unit * 0.021).clamp(15.0, 32.0),
            fontStyle: FontStyle.italic,
            fontWeight: FontWeight.w600,
            color: HuntColors.muted,
            height: 1.25),
      );

  Widget _seal(double unit, IconData icon) =>
      RoundBadge(number: 4, icon: icon, size: (unit * 0.13).clamp(64.0, 170.0));

  Widget _pause(double unit, double h) {
    final gap = (h * 0.025).clamp(6.0, 28.0);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (h > 480) ...[_seal(unit, Icons.pause_rounded), SizedBox(height: gap)],
      Semantics(
        header: true,
        liveRegion: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('Game paused',
              style: HuntFonts.display(
                  fontSize: (unit * 0.1).clamp(38.0, 130.0),
                  fontWeight: FontWeight.w900,
                  color: HuntColors.parchment,
                  height: 1.15)),
        ),
      ),
      if (broadcast.message.isNotEmpty) ...[
        SizedBox(height: gap),
        Flexible(child: _FitText(message: broadcast.message, max: (unit * 0.042).clamp(22.0, 60.0))),
      ],
      SizedBox(height: gap),
      _stopped(unit),
    ]);
  }

  Widget _announcement(double unit, double h) {
    final gap = (h * 0.025).clamp(6.0, 28.0);
    final roomy = h > 480;
    return Container(
      constraints: const BoxConstraints(maxWidth: 1500),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: HuntColors.panelHi,
        border: Border.all(color: HuntColors.seal, width: 3),
        boxShadow: [
          BoxShadow(color: const Color(0xFF3C230A).withValues(alpha: 0.30), blurRadius: 30, offset: const Offset(0, 12)),
        ],
      ),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: (unit * 0.04).clamp(12.0, 64.0), vertical: gap),
        decoration: BoxDecoration(border: Border.all(color: HuntColors.seal.withValues(alpha: 0.4))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (roomy) ...[_seal(unit, Icons.campaign_rounded), SizedBox(height: gap / 2)],
          Semantics(
            header: true,
            liveRegion: true,
            child: Text('Announcement',
                style: HuntFonts.display(
                    fontSize: (unit * 0.03).clamp(18.0, 46.0), letterSpacing: 2, color: HuntColors.seal)),
          ),
          SizedBox(height: gap),
          Flexible(
            child: _FitText(
              title: broadcast.title,
              message: broadcast.message,
              max: (unit * 0.075).clamp(28.0, 100.0),
            ),
          ),
          SizedBox(height: gap),
          Container(width: 120, height: 1.4, color: HuntColors.seal.withValues(alpha: 0.5)),
          SizedBox(height: gap / 2),
          _stopped(unit),
        ]),
      ),
    );
  }
}

/// The organisers' words, as large as fits the space (up to [max]); if they
/// don't fit even at the smallest readable size, they scroll.
class _FitText extends StatefulWidget {
  const _FitText({this.title = '', required this.message, required this.max});
  final String title;
  final String message;
  final double max;

  static const min = 20.0;

  @override
  State<_FitText> createState() => _FitTextState();
}

class _FitTextState extends State<_FitText> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  TextStyle _titleStyle(double s) =>
      HuntFonts.display(fontSize: s * 1.15, fontWeight: FontWeight.w900, color: HuntColors.parchment, height: 1.2);
  TextStyle _messageStyle(double s) =>
      HuntFonts.body(fontSize: s, fontWeight: FontWeight.w600, color: HuntColors.parchment, height: 1.25);

  double _gap(double s) => widget.title.isEmpty || widget.message.isEmpty ? 0 : s * 0.4;

  bool _fits(double s, double width, double height, TextScaler scaler) {
    var used = _gap(s);
    for (final (text, style) in [(widget.title, _titleStyle(s)), (widget.message, _messageStyle(s))]) {
      if (text.isEmpty) continue;
      final p = TextPainter(
          text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler)
        ..layout(maxWidth: width);
      used += p.height;
      final wordTooWide = p.minIntrinsicWidth > width;
      p.dispose();
      if (wordTooWide || used > height) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    return LayoutBuilder(builder: (context, box) {
      const side = 12.0; // room for the scrollbar
      var size = widget.max;
      while (size > _FitText.min && !_fits(size, box.maxWidth - side * 2, box.maxHeight, scaler)) {
        size = math.max(_FitText.min, size - 2);
      }
      // Long text reads better from a straight left edge.
      final align = widget.message.length > 180 ? TextAlign.start : TextAlign.center;
      return ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: side),
            child: DefaultTextStyle(
              style: base.copyWith(letterSpacing: 0),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (widget.title.isNotEmpty) Text(widget.title, textAlign: TextAlign.center, style: _titleStyle(size)),
                SizedBox(height: _gap(size)),
                if (widget.message.isNotEmpty) Text(widget.message, textAlign: align, style: _messageStyle(size)),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

/// Stamped over the app for a moment when the game goes on; taps pass through.
class _GameOn extends StatelessWidget {
  const _GameOn();

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Align(
        alignment: const Alignment(0, -0.55),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1800),
          builder: (_, t, child) => Opacity(
            opacity: (t < 0.12 ? t / 0.12 : (1 - t) / 0.25).clamp(0.0, 1.0),
            child: Transform.scale(scale: 0.85 + 0.15 * Curves.easeOutBack.transform((t / 0.2).clamp(0.0, 1.0)), child: child),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            decoration: BoxDecoration(
              color: HuntColors.forest,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: HuntColors.cream.withValues(alpha: 0.5)),
              boxShadow: [
                BoxShadow(color: const Color(0xFF3C230A).withValues(alpha: 0.35), blurRadius: 20, offset: const Offset(0, 6)),
              ],
            ),
            child: Text('Game on!', style: HuntFonts.display(fontSize: 30, fontWeight: FontWeight.w900, color: HuntColors.cream)),
          ),
        ),
      ),
    );
  }
}
