import 'package:flutter/material.dart';

import 'api.dart';
import 'team_home_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Team login page (used on narrow screens; wide screens show [LoginPanel]
/// on the right of the entrance page). The form sits on the right side.
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, required this.api});
  final HuntApi api;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop()),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(padding: const EdgeInsets.all(8), child: const HuntBackButton()),
            ),
          ),
          Align(
            alignment: wide ? Alignment.centerRight : Alignment.center,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(24, 24, wide ? 72 : 24, 24),
              child: LoginPanel(
                api: api,
                onLoggedIn: () => Navigator.of(
                  context,
                ).pushReplacement(MaterialPageRoute<void>(builder: (_) => TeamHomeScreen(api: api))),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The login card itself. Username and password are generated when the team
/// registers.
class LoginPanel extends StatefulWidget {
  const LoginPanel({super.key, required this.api, required this.onLoggedIn});
  final HuntApi api;
  final VoidCallback onLoggedIn;

  @override
  State<LoginPanel> createState() => _LoginPanelState();
}

class _LoginPanelState extends State<LoginPanel> {
  final _form = GlobalKey<FormState>();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await widget.api.login(_user.text.trim(), _pass.text);
      if (!mounted) return;
      _pass.clear();
      widget.onLoggedIn();
    } catch (e) {
      if (!mounted) return;
      setState(
        () =>
            _error = e is ApiException ? e.message : 'Cannot reach the hunt server. Is the backend running?',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _dec(String label, IconData icon, {Widget? suffix}) =>
      InputDecoration(labelText: label, prefixIcon: Icon(icon, size: 20), suffixIcon: suffix);

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(26, 24, 26, 26),
        child: Form(
          key: _form,
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (HuntApi.pendingScan != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 18),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: HuntColors.teal.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: HuntColors.teal.withValues(alpha: 0.6)),
                    ),
                    child: Row(children: [
                      const Icon(Icons.sensors_rounded, color: HuntColors.teal),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Sticker ${HuntApi.pendingScan} scanned. Log in once on this phone and the scan is sent.',
                          style: const TextStyle(color: HuntColors.parchment, height: 1.35, fontSize: 13.5),
                        ),
                      ),
                    ]),
                  ),
                ShimmerText('Team login', style: HuntFonts.display(fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                  'Use the username and password your team got at registration.',
                  style: HuntFonts.body(color: HuntColors.muted, fontSize: 16, height: 1.35),
                ),
                const SizedBox(height: 22),
                TextFormField(
                  controller: _user,
                  autofillHints: const [AutofillHints.username],
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(color: HuntColors.parchment),
                  decoration: _dec('Username', Icons.person_outline_rounded),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter your username' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _pass,
                  obscureText: _hide,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) => _submit(),
                  style: const TextStyle(color: HuntColors.parchment),
                  decoration: _dec(
                    'Password',
                    Icons.lock_outline_rounded,
                    suffix: IconButton(
                      icon: Icon(
                        _hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        size: 20,
                        color: HuntColors.muted,
                      ),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                  validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: HuntColors.danger.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: HuntColors.danger.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 18, color: HuntColors.danger),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(color: HuntColors.danger, fontSize: 13.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                GoldButton(label: 'Log in', icon: Icons.login_rounded, loading: _busy, onTap: _busy ? null : _submit),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown in place of the login card once a team is logged in.
class SignedInPanel extends StatelessWidget {
  const SignedInPanel({super.key, required this.team, required this.onOpen, required this.onLogout});
  final Team team;
  final VoidCallback onOpen;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(26, 24, 26, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Welcome aboard,', style: HuntFonts.body(fontSize: 18, fontStyle: FontStyle.italic, color: HuntColors.muted)),
            const SizedBox(height: 10),
            ShimmerText(team.teamName, style: HuntFonts.display(fontSize: 28, fontWeight: FontWeight.w800)),
            const SizedBox(height: 22),
            GoldButton(label: 'Open my rounds', icon: Icons.flag_rounded, onTap: onOpen),
            const SizedBox(height: 8),
            TextButton(
              onPressed: onLogout,
              style: TextButton.styleFrom(foregroundColor: HuntColors.muted),
              child: const Text('Log out'),
            ),
          ],
        ),
      ),
    );
  }
}
