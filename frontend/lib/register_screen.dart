import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Full-screen team registration: team name, team leader and team members.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, required this.api, this.info});

  final HuntApi api;
  final GameInfo? info;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _teamName = TextEditingController();
  final _leader = TextEditingController();
  final List<TextEditingController> _members = [];

  bool _submitting = false;
  String? _error;

  // Strict rules come from the server (10 teams, exactly 5 people per team).
  int get _membersRequired => widget.info?.membersRequired ?? 4;
  int get _teamSize => widget.info?.teamSize ?? (_membersRequired + 1);
  bool get _closed => widget.info != null && !widget.info!.registrationOpen;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _membersRequired; i++) {
      _members.add(TextEditingController()..addListener(_refresh));
    }
    // Rebuild the live roster preview as the user types.
    _teamName.addListener(_refresh);
    _leader.addListener(_refresh);
  }

  @override
  void dispose() {
    _teamName.dispose();
    _leader.dispose();
    for (final c in _members) {
      c.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  /// True if another row (leader or member) already has this name.
  bool _isDuplicate(TextEditingController self, String value) {
    final v = value.trim().toLowerCase();
    if (v.isEmpty) return false;
    return [_leader, ..._members].where((c) => c != self).any((c) => c.text.trim().toLowerCase() == v);
  }

  List<String> get _filledMembers => _members.map((c) => c.text.trim()).where((m) => m.isNotEmpty).toList();

  Future<void> _submit() async {
    setState(() => _error = null);
    if (_closed) return;
    if (!_formKey.currentState!.validate()) return;
    if (_filledMembers.length != _membersRequired) {
      setState(
        () => _error =
            'Every team needs exactly $_teamSize people: '
            'the leader plus $_membersRequired members.',
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final team = await widget.api.registerTeam(
        teamName: _teamName.text.trim(),
        leader: _leader.text.trim(),
        members: _filledMembers,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _TeamCreatedDialog(team: team),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(
        () =>
            _error = e is ApiException ? e.message : 'Cannot reach the hunt server. Check your connection and try again.',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: HuntBackdrop()),
          SafeArea(
            child: Column(
              children: [
                _topBar(),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(wide ? 72 : 20, 8, wide ? 72 : 20, 40),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 5, child: _sidePanel()),
                                  const SizedBox(width: 48),
                                  Expanded(flex: 6, child: _formCard()),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [_titleBlock(), const SizedBox(height: 24), _formCard()],
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      decoration: const BoxDecoration(
        color: HuntColors.panel,
        border: Border(bottom: BorderSide(color: HuntColors.muted, width: 1.4)),
      ),
      child: Row(
        children: [
          IgnorePointer(ignoring: _submitting, child: const HuntBackButton()),
          const SizedBox(width: 10),
          Expanded(child: BrandTitle(style: HuntFonts.display(fontSize: 18, letterSpacing: 1))),
        ],
      ),
    );
  }

  Widget _titleBlock() {
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Kicker(text: 'Sign the muster roll'),
        const SizedBox(height: 16),
        Text(
          'Enlist\nyour crew',
          style: HuntFonts.display(
            fontSize: width >= 1100 ? 56 : (width >= 900 ? 44 : 38),
            height: 1.08,
            fontWeight: FontWeight.w900,
            color: HuntColors.parchment,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Pick a team name, choose a leader and add your crew. '
          'Every team has exactly $_teamSize hunters: 1 leader and $_membersRequired members.',
          style: HuntFonts.body(fontSize: 17, height: 1.45, color: HuntColors.parchment),
        ),
      ],
    );
  }

  /// Wide layout: title plus a live preview of the roster being built.
  Widget _sidePanel() {
    final name = _teamName.text.trim();
    final leader = _leader.text.trim();
    final members = _filledMembers;
    final count = (leader.isEmpty ? 0 : 1) + members.length;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _titleBlock(),
          const SizedBox(height: 32),
          GlassPanel(
            title: 'Crew roster',
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Eyebrow('Preview'),
                    const Spacer(),
                    Text(
                      '$count of $_teamSize named',
                      style: HuntFonts.body(
                        color: count == _teamSize ? HuntColors.forest : HuntColors.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: count / _teamSize),
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, _) => Stack(
                      children: [
                        Container(height: 6, color: HuntColors.line.withValues(alpha: 0.45)),
                        FractionallySizedBox(
                          widthFactor: v,
                          child: Container(height: 6, color: count == _teamSize ? HuntColors.forest : HuntColors.seal),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  name.isEmpty ? 'Unnamed team' : name,
                  style: HuntFonts.display(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: name.isEmpty ? HuntColors.muted : HuntColors.parchment,
                  ),
                ),
                const SizedBox(height: 16),
                _previewRow(
                  Icons.workspace_premium_outlined,
                  leader.isEmpty ? 'Team leader' : leader,
                  leader.isEmpty,
                  tag: 'Leader',
                ),
                for (var i = 0; i < members.length; i++) ...[
                  const SizedBox(height: 10),
                  _previewRow(Icons.person_outline_rounded, members[i], false),
                ],
                for (var i = members.length; i < _membersRequired; i++) ...[
                  const SizedBox(height: 10),
                  _previewRow(Icons.person_outline_rounded, 'Member ${i + 1}', true),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewRow(IconData icon, String text, bool placeholder, {String? tag}) {
    return Row(
      children: [
        Icon(icon, size: 18, color: tag != null ? HuntColors.seal : HuntColors.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: HuntFonts.body(
              fontSize: 16,
              color: placeholder ? HuntColors.muted : HuntColors.parchment,
              fontStyle: placeholder ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ),
        if (tag != null && !placeholder)
          _LeaderTag(tag),
      ],
    );
  }

  Widget _formCard() {
    final inset = MediaQuery.sizeOf(context).width < 640 ? 18.0 : 26.0;
    return GlassPanel(
      title: 'Registration',
      padding: EdgeInsets.fromLTRB(inset, 24, inset, 26),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _sectionLabel(1, 'Your team'),
            const SizedBox(height: 12),
            _field(
              controller: _teamName,
              label: 'Team name',
              hint: 'e.g. The Night Owls',
              icon: Icons.flag_outlined,
              validator: (v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return 'Give your team a name';
                if (t.length < 2) return 'At least 2 characters';
                return null;
              },
            ),
            const SizedBox(height: 26),
            _sectionLabel(2, 'Team leader'),
            const SizedBox(height: 12),
            _field(
              controller: _leader,
              label: 'Leader name',
              hint: 'Full name',
              icon: Icons.workspace_premium_outlined,
              validator: (v) {
                if ((v?.trim() ?? '').isEmpty) return 'Who is leading the team?';
                if (_isDuplicate(_leader, v!)) return 'Already listed as a member';
                return null;
              },
            ),
            const SizedBox(height: 26),
            _sectionLabel(3, 'Team members', trailing: '$_membersRequired required'),
            const SizedBox(height: 12),
            for (var i = 0; i < _members.length; i++) ...[
              _memberRow(i),
              if (i < _members.length - 1) const SizedBox(height: 10),
            ],
            if (_closed) ...[
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lock_outline, color: HuntColors.danger, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Registration is closed: all ${widget.info!.maxTeams} teams are already registered.',
                      style: HuntFonts.body(color: HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline, color: HuntColors.danger, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_error!, style: HuntFonts.body(color: HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 22),
            GoldButton(
              label: 'Register team',
              icon: Icons.history_edu_rounded,
              loading: _submitting,
              onTap: (_submitting || _closed) ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(int n, String text, {String? trailing}) {
    return Row(
      children: [
        SizedBox(
          width: 30,
          child: Text('${roman(n)}.', style: HuntFonts.display(color: HuntColors.seal, fontSize: 17)),
        ),
        Expanded(
          child: Text(text, style: HuntFonts.display(color: HuntColors.parchment, fontSize: 17)),
        ),
        if (trailing != null)
          Text(trailing, style: HuntFonts.body(color: HuntColors.muted, fontSize: 15, fontStyle: FontStyle.italic)),
      ],
    );
  }

  Widget _memberRow(int i) {
    final c = _members[i];
    return _field(
      key: ObjectKey(c),
      controller: c,
      label: 'Member ${i + 1}',
      hint: 'Full name',
      icon: Icons.person_outline_rounded,
      validator: (v) {
        if ((v?.trim() ?? '').isEmpty) return 'Member ${i + 1} is required';
        if (_isDuplicate(c, v!)) return 'This name is already on the team';
        return null;
      },
      onSubmit: i == _members.length - 1 ? (_) => _submit() : null,
    );
  }

  Widget _field({
    Key? key,
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    String? Function(String?)? validator,
    ValueChanged<String>? onSubmit,
  }) {
    return TextFormField(
      key: key,
      controller: controller,
      validator: validator,
      inputFormatters: [LengthLimitingTextInputFormatter(40)],
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.next,
      onFieldSubmitted: onSubmit,
      style: HuntFonts.body(color: HuntColors.parchment, fontSize: 17),
      cursorColor: HuntColors.seal,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
        prefixIcon: Icon(icon, size: 20),
      ),
    );
  }
}

class _TeamCreatedDialog extends StatelessWidget {
  const _TeamCreatedDialog({required this.team});
  final RegisteredTeam team;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: GlassPanel(
            title: 'Your crew is enlisted',
            accent: HuntColors.forest,
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Welcome aboard,',
                    style: HuntFonts.body(color: HuntColors.muted, fontSize: 17, fontStyle: FontStyle.italic)),
                const SizedBox(height: 4),
                Text(
                  team.teamName,
                  textAlign: TextAlign.center,
                  style: HuntFonts.display(fontSize: 30, fontWeight: FontWeight.w900, color: HuntColors.parchment, height: 1.15),
                ),
                const SizedBox(height: 18),
                Text('Your team code', style: HuntFonts.body(color: HuntColors.muted, fontSize: 15)),
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(3),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: team.code));
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('Team code copied')));
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                    decoration: BoxDecoration(
                      color: HuntColors.panelHi,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: HuntColors.gold),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(team.code,
                              style: HuntFonts.code(fontSize: 30, letterSpacing: 6, color: HuntColors.parchment)),
                          const SizedBox(width: 12),
                          const Icon(Icons.copy_rounded, size: 18, color: HuntColors.muted),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: HuntColors.panelHi,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: HuntColors.muted),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Your login', style: HuntFonts.display(color: HuntColors.parchment, fontSize: 17)),
                      const SizedBox(height: 10),
                      _credRow(context, 'Username', team.username),
                      const SizedBox(height: 8),
                      _credRow(context, 'Password', team.password),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Save the username and password now. The password is shown only once '
                  'and cannot be recovered.',
                  textAlign: TextAlign.center,
                  style: HuntFonts.body(color: HuntColors.danger, fontSize: 15, fontWeight: FontWeight.w600, height: 1.35),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: HuntColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _personRow(Icons.workspace_premium_outlined, team.leader, 'Leader', HuntColors.seal),
                      for (final m in team.members) ...[
                        const SizedBox(height: 10),
                        _personRow(Icons.person_outline_rounded, m, null, HuntColors.muted),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text('${team.size} hunters in the crew',
                    style: HuntFonts.body(color: HuntColors.muted, fontSize: 15, fontStyle: FontStyle.italic)),
                const SizedBox(height: 18),
                GoldButton(
                  label: 'I have saved it',
                  icon: Icons.check_rounded,
                  onTap: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _credRow(BuildContext context, String label, String value) {
    return InkWell(
      borderRadius: BorderRadius.circular(3),
      onTap: () {
        Clipboard.setData(ClipboardData(text: value));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label copied')));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: 88,
              child: Text(label, style: HuntFonts.body(color: HuntColors.muted, fontSize: 16)),
            ),
            Expanded(
              child: SelectableText(
                value,
                style: HuntFonts.code(fontSize: 18, color: HuntColors.parchment),
              ),
            ),
            const Icon(Icons.copy_rounded, size: 16, color: HuntColors.muted),
          ],
        ),
      ),
    );
  }

  Widget _personRow(IconData icon, String name, String? tag, Color iconColor) {
    return Row(
      children: [
        Icon(icon, size: 18, color: iconColor),
        const SizedBox(width: 10),
        Expanded(
          child: Text(name, style: HuntFonts.body(color: HuntColors.parchment, fontSize: 16)),
        ),
        if (tag != null)
          _LeaderTag(tag),
      ],
    );
  }
}

class _LeaderTag extends StatelessWidget {
  const _LeaderTag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        decoration: HuntStyle.pill(HuntColors.seal),
        child: Text(text, style: HuntFonts.body(color: HuntColors.seal, fontSize: 14, fontWeight: FontWeight.w700)),
      );
}
