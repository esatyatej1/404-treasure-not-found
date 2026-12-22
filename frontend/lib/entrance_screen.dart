import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';
import 'register_screen.dart';
import 'team_home_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Entrance screen for "Cipher Hunt" — EST Treasure Hunt 2026.
/// One call to action: register a team (opens a dedicated full-screen page).
class EntranceScreen extends StatefulWidget {
  const EntranceScreen({super.key});

  @override
  State<EntranceScreen> createState() => _EntranceScreenState();
}

enum _Status { checking, online, offline }

class _EntranceScreenState extends State<EntranceScreen> with TickerProviderStateMixin {
  final _api = HuntApi();

  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..forward();

  _Status _status = _Status.checking;
  GameInfo? _info;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _checkServer();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _checkServer());
    _restoreSession();
  }

  /// Picks up a saved login. A Ghost Signal QR scan opens the app in a new tab
  /// with ?scan=CODE: then go straight to the team page, which sends the scan.
  Future<void> _restoreSession() async {
    final ok = await _api.restore();
    if (!mounted) return;
    setState(() {});
    if (HuntApi.pendingScan == null) return;
    if (ok) {
      _openTeamHome();
    } else if (MediaQuery.sizeOf(context).width < 900) {
      // Phone layout hides the login card behind a button: open it directly.
      _push(LoginScreen(api: _api));
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _intro.dispose();
    super.dispose();
  }

  bool get _full => _info != null && !_info!.registrationOpen;

  Future<void> _checkServer() async {
    try {
      final info = await _api.game();
      if (!mounted) return;
      setState(() {
        _info = info;
        _status = _Status.online;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _status = _Status.offline);
    }
  }

  Future<void> _openRegister() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 380),
        pageBuilder: (_, _, _) => RegisterScreen(api: _api, info: _info),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.04),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
    if (mounted) _checkServer();
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)).then((_) {
        if (mounted) setState(() {});
        if (mounted) _checkServer();
      });

  Future<void> _openTeamHome() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TeamHomeScreen(api: _api)));
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    await _api.logout();
    if (mounted) setState(() {});
  }

  /// Login card on the right; swaps to a "logged in" card once signed in.
  Widget _loginSide() {
    final me = HuntApi.me;
    return _fadeUp(
      0.3,
      0.9,
      me == null
          ? LoginPanel(api: _api, onLoggedIn: _openTeamHome)
          : SignedInPanel(team: me, onOpen: _openTeamHome, onLogout: _logout),
    );
  }

  Widget _fadeUp(double start, double end, Widget child) {
    final a = CurvedAnimation(
      parent: _intro,
      curve: Interval(start, end, curve: Curves.easeOutCubic),
    );
    return AnimatedBuilder(
      animation: a,
      builder: (_, c) => Opacity(
        opacity: a.value,
        child: Transform.translate(offset: Offset(0, 24 * (1 - a.value)), child: c),
      ),
      child: child,
    );
  }


  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;

    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop()),
          Column(
            children: [
              _TopStatus(
                status: _status,
                info: _info,
                onRetry: _checkServer,
                action: wide
                    ? null
                    : GhostButton(
                        icon: HuntApi.me == null ? Icons.login_rounded : Icons.flag_rounded,
                        label: HuntApi.me == null ? 'Log in' : 'My rounds',
                        height: 40,
                        onTap: HuntApi.me == null ? () => _push(LoginScreen(api: _api)) : _openTeamHome,
                      ),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(wide ? 64 : 20, wide ? 24 : 28, wide ? 64 : 20, 28),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1240),
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(child: _hero(wide)),
                                const SizedBox(width: 56),
                                SizedBox(width: 390, child: _loginSide()),
                              ],
                            )
                          : Align(alignment: Alignment.centerLeft, child: _hero(wide)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hero(bool wide) {
    final w = MediaQuery.sizeOf(context).width;
    final titleSize = wide ? (w * 0.062).clamp(58.0, 96.0) : (w * 0.125).clamp(42.0, 72.0);
    final info = _info;
    final maxTeams = info?.maxTeams ?? 8;
    final teamSize = info?.teamSize ?? 5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _fadeUp(0, 0.4, const Kicker(text: 'Here lies a treasure that was never found')),
        const SizedBox(height: 12),
        _fadeUp(0.05, 0.5, _TitleLockup(size: titleSize)),
        const SizedBox(height: 16),
        _fadeUp(
          0.12,
          0.6,
          InkText(
            phrases: const [
              'Crack the code, find the treasure.',
              'Ten trials, one champion.',
              'Trust your crew, beat the clock.',
            ],
            style: HuntFonts.body(
                fontSize: wide ? 23 : 18, fontStyle: FontStyle.italic, fontWeight: FontWeight.w600, color: HuntColors.goldLight),
          ),
        ),
        const SizedBox(height: 12),
        _fadeUp(
          0.2,
          0.7,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Text(
              'Ten trials of ciphers, mazes, hidden signals and sabotage. '
              '$maxTeams crews of $teamSize set out. One claims the chest.',
              style: HuntFonts.body(fontSize: wide ? 18 : 16, height: 1.45, color: HuntColors.parchment),
            ),
          ),
        ),
        const SizedBox(height: 28),
        _fadeUp(
          0.35,
          1,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 14,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 290,
                    child: GoldButton(
                      label: _full ? 'All crews enlisted' : 'Register your team',
                      icon: _full ? Icons.lock_outline : Icons.arrow_forward_rounded,
                      height: 56,
                      onTap: _full ? null : _openRegister,
                    ),
                  ),
                  GhostButton(
                    icon: Icons.leaderboard_rounded,
                    label: 'Live leaderboard',
                    height: 56,
                    onTap: () => _push(DashboardScreen(api: _api)),
                  ),
                ],
              ),
              if (info != null) ...[const SizedBox(height: 24), _SlotsMeter(info: info)],
            ],
          ),
        ),
      ],
    );
  }
}

/// The wordmark: a struck-through wax-red "404", then the name in ink.
class _TitleLockup extends StatelessWidget {
  const _TitleLockup({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    final ink = HuntFonts.display(fontSize: size, height: 1.06, fontWeight: FontWeight.w900, color: HuntColors.parchment);
    return Semantics(
      header: true,
      label: '404, Treasure Not Found',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Struck404(style: ink.copyWith(fontSize: ink.fontSize! * 1.5, height: 1.0)),
            Text('Treasure', style: ink),
            Text('Not Found', style: ink),
          ],
        ),
      ),
    );
  }
}

/// Berths taken: one little flag per team slot.
class _SlotsMeter extends StatelessWidget {
  const _SlotsMeter({required this.info});
  final GameInfo info;

  @override
  Widget build(BuildContext context) {
    final taken = info.maxTeams - info.teamsRemaining;
    final full = !info.registrationOpen;
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < info.maxTeams; i++)
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: Icon(i < taken ? Icons.flag_rounded : Icons.outlined_flag_rounded,
                  size: 21, color: i < taken ? HuntColors.seal : HuntColors.muted.withValues(alpha: 0.6)),
            ),
        ]),
        Text(
          full ? 'All ${info.maxTeams} crews are enlisted' : '$taken of ${info.maxTeams} crews enlisted',
          style: HuntFonts.body(fontSize: 16, fontStyle: FontStyle.italic, color: full ? HuntColors.danger : HuntColors.muted),
        ),
      ],
    );
  }
}

/// Title line along the top of the map: name, server state, numbers.
class _TopStatus extends StatelessWidget {
  const _TopStatus({required this.status, required this.info, required this.onRetry, this.action});
  final _Status status;
  final GameInfo? info;
  final VoidCallback onRetry;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final (color, label) = switch (status) {
      _Status.checking => (HuntColors.amber, 'Connecting'),
      _Status.online => (HuntColors.forest, 'Server online'),
      _Status.offline => (HuntColors.danger, 'Server offline'),
    };
    return SafeArea(
      bottom: false,
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: narrow ? 16 : 40),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: HuntColors.muted, width: 1.6))),
        child: Row(children: [
          Expanded(
            child: narrow
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Struck404(style: HuntFonts.display(fontSize: 22, fontWeight: FontWeight.w900)))
                : BrandTitle(style: HuntFonts.display(fontSize: 19, letterSpacing: 1.4)),
          ),
          PulseDot(color: color, size: 8),
          const SizedBox(width: 4),
          Text(label, style: HuntFonts.body(fontSize: 15, fontWeight: FontWeight.w600, color: color)),
          if (status == _Status.online && info != null && !narrow)
            Text(', ${info!.teams} crews and ${info!.players} hunters aboard',
                style: HuntFonts.body(fontSize: 15, fontStyle: FontStyle.italic, color: HuntColors.muted)),
          if (status == _Status.offline) TextButton(onPressed: onRetry, child: const Text('Retry')),
          if (action != null) ...[const SizedBox(width: 12), action!],
        ]),
      ),
    );
  }
}
