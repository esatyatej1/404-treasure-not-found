import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'final_call.dart';
import 'pause.dart';
import 'rival_news.dart';
import 'store.dart';

/// Talks to the Cipher Hunt backend (FastAPI in WSL, port 8000).
class HuntApi {
  HuntApi() : base = _resolveBase();

  final String base;

  static String _resolveBase() {
    const fromEnv = String.fromEnvironment('API_BASE');
    // Shared build: the page and /api come from the same host and port.
    if (fromEnv == 'same-origin') return Uri.base.origin;
    if (fromEnv.isNotEmpty) return fromEnv;
    // On web, reach the backend on the same host that served the page.
    final host = kIsWeb && Uri.base.host.isNotEmpty ? Uri.base.host : 'localhost';
    return 'http://$host:8000';
  }

  Future<GameInfo> game() async {
    final res = await http
        .get(Uri.parse('$base/api/game'))
        .timeout(const Duration(seconds: 4));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return GameInfo.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<RegisteredTeam> registerTeam({
    required String teamName,
    required String leader,
    required List<String> members,
  }) async {
    final res = await http
        .post(
          Uri.parse('$base/api/teams'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'team_name': teamName, 'leader': leader, 'members': members}),
        )
        .timeout(const Duration(seconds: 6));
    final body = jsonDecode(res.body);
    if (res.statusCode != 201) throw ApiException(_detail(body, res.statusCode));
    return RegisteredTeam.fromJson(body as Map<String, dynamic>);
  }

  /// Logged-in session. On the web it is also kept in localStorage, so a
  /// reload or a new tab is still logged in.
  static String? token;
  static Team? me;
  static String? myUsername;
  static bool get isAdmin => (myUsername ?? '').toLowerCase() == 'admin';
  static bool get isTester => const {'admin', 'test1', 'test2', 'test3', 'test4'}.contains((myUsername ?? '').toLowerCase());

  static const _kToken = 'cipher_token', _kUser = 'cipher_user';

  void _remember() {
    if (token == null || myUsername == null) return;
    storeSet(_kToken, token!);
    storeSet(_kUser, myUsername!);
  }

  static void _forget() {
    storeRemove(_kToken);
    storeRemove(_kUser);
  }

  /// Logs back in from a saved session, if there is one and it still works.
  Future<bool> restore() async {
    if (token != null && me != null) return true;
    final t = storeGet(_kToken), u = storeGet(_kUser);
    if (t == null || u == null) return false;
    try {
      final res = await http
          .get(Uri.parse('$base/api/me'), headers: {'Authorization': 'Bearer $t'})
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 401) {
        _forget();
        return false;
      }
      if (res.statusCode != 200) return false;
      token = t;
      myUsername = u;
      me = Team.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> login(String username, String password) async {
    final res = await http
        .post(
          Uri.parse('$base/api/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'username': username, 'password': password}),
        )
        .timeout(const Duration(seconds: 6));
    final body = jsonDecode(res.body);
    if (res.statusCode != 200) throw ApiException(_detail(body, res.statusCode));
    final j = body as Map<String, dynamic>;
    token = j['token'] as String;
    myUsername = j['username'] as String;
    me = Team.fromJson(j['team'] as Map<String, dynamic>);
    _remember();
  }

  Future<void> logout() async {
    final t = token;
    token = null;
    me = null;
    myUsername = null;
    _forget();
    if (t == null) return;
    try {
      await http
          .post(Uri.parse('$base/api/logout'), headers: {'Authorization': 'Bearer $t'})
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<Dashboard> dashboard() async {
    final res = await http
        .get(Uri.parse('$base/api/dashboard'))
        .timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return latest.value = Dashboard.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// The newest standings any screen has fetched (the winner reveal listens).
  static final latest = ValueNotifier<Dashboard?>(null);

  Future<List<Team>> teams() async {
    final res = await http
        .get(Uri.parse('$base/api/teams'))
        .timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return (jsonDecode(res.body) as List)
        .map((e) => Team.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ------------------------------------------------ Round 1: Whisper Chain
  Map<String, String> get _auth => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  /// A team's move. While the organisers have the game paused the server refuses
  /// it (423); the move then waits here and is sent when they resume, so nothing
  /// a team did in the last second before the pause is lost.
  Future<http.Response> _post(Uri uri, Object? body, int seconds, {bool hold = true}) async {
    final who = token;
    while (true) {
      final res = await http
          .post(uri, headers: _auth, body: body == null ? null : jsonEncode(body))
          .timeout(Duration(seconds: seconds));
      if (res.statusCode != 423) return res;
      await HuntPause.refresh(this);
      if (!hold) throw const GamePausedException();
      if (!HuntPause.paused) await Future<void>.delayed(const Duration(milliseconds: 500));
      await HuntPause.whenRunning();
      if (token != who) return res; // logged out or changed team meanwhile
    }
  }

  // --------------------------------------------- pause and announcements
  /// Public: every screen asks this, logged in or not.
  Future<Broadcast> broadcast() async {
    final res = await http.get(Uri.parse('$base/api/broadcast')).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return Broadcast.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Which teams have finished which rounds, for the logged-in team's banners.
  Future<RivalNews> rivals() async {
    final res = await http
        .get(Uri.parse('$base/api/rivals'), headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return RivalNews.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Have the organisers thrown the logged-in team out?
  Future<Termination> termination() async {
    final res = await http
        .get(Uri.parse('$base/api/me/termination'), headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) throw ApiException('Server said ${res.statusCode}');
    return Termination.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Organisers only. Each stops the game for everyone until [adminResume].
  Future<void> adminPause({String message = ''}) async =>
      HuntPause.apply(Broadcast.fromJson(await _adminCall('POST', '/api/admin/pause', body: {'message': message})));
  Future<void> adminAnnounce(String message, {String title = ''}) async => HuntPause.apply(
      Broadcast.fromJson(await _adminCall('POST', '/api/admin/announce', body: {'title': title, 'message': message})));
  Future<void> adminResume() async =>
      HuntPause.apply(Broadcast.fromJson(await _adminCall('POST', '/api/admin/resume')));

  Future<WhisperState> _whisper(String method, String path, {Object? body}) async {
    final uri = Uri.parse('$base$path');
    final http.Response res;
    if (method == 'GET') {
      res = await http.get(uri, headers: _auth).timeout(const Duration(seconds: 8));
    } else {
      res = await _post(uri, body, 8);
    }
    final json = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode != 200) throw ApiException(_detail(json, res.statusCode));
    return WhisperState.fromJson(json as Map<String, dynamic>);
  }

  Future<WhisperState> whisperState() => _whisper('GET', '/api/whisper/state');
  Future<WhisperState> whisperStart() => _whisper('POST', '/api/whisper/start');
  Future<WhisperState> whisperAdminSet(int n) => _whisper('POST', '/api/whisper/admin/set/$n');
  Future<WhisperState> whisperHint() => _whisper('POST', '/api/whisper/hint');

  Future<WhisperAnswer> whisperAnswer(String answer) async {
    final res = await _post(Uri.parse('$base/api/whisper/answer'), {'answer': answer}, 8);
    final json = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode != 200) throw ApiException(_detail(json, res.statusCode));
    return WhisperAnswer.fromJson(json as Map<String, dynamic>);
  }

  /// <audio> can't send headers, so the session token rides in the URL.
  String whisperAudioUrl(int clue) => '$base/api/whisper/audio/$clue?token=$token';

  // ------------------------------------------- Round 2: Hidden Clue Images
  Future<Map<String, dynamic>> _spotCall(String method, String path, {Object? body, int seconds = 8, bool hold = true}) async {
    final uri = Uri.parse('$base$path');
    final http.Response res;
    if (method == 'GET') {
      res = await http.get(uri, headers: _auth).timeout(Duration(seconds: seconds));
    } else {
      res = await _post(uri, body, seconds, hold: hold);
    }
    final json = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode != 200) throw ApiException(_detail(json, res.statusCode));
    return json as Map<String, dynamic>;
  }

  Future<SpotState> spotState() async => SpotState.fromJson(await _spotCall('GET', '/api/spot/state'));
  Future<SpotState> spotStart() async => SpotState.fromJson(await _spotCall('POST', '/api/spot/start'));
  Future<SpotState> spotHint() async => SpotState.fromJson(await _spotCall('POST', '/api/spot/hint'));
  Future<SpotState> spotAdminSet(int n) async =>
      SpotState.fromJson(await _spotCall('POST', '/api/spot/admin/set/$n'));

  Future<SpotReply> spotTap(double x, double y) async =>
      SpotReply.fromJson(await _spotCall('POST', '/api/spot/tap', body: {'x': x, 'y': y}), 'result');

  Future<SpotReply> spotAnswer(String answer) async =>
      SpotReply.fromJson(await _spotCall('POST', '/api/spot/answer', body: {'answer': answer}), 'correct');

  /// <img> can't send headers, so the session token rides in the URL.
  String spotImageUrl(String name) => '$base/api/spot/image/$name?token=$token';

  // ------------------------------------------------ Round 3: Code Breaker
  Future<VaultState> vaultState() async => VaultState.fromJson(await _spotCall('GET', '/api/vault/state'));
  Future<VaultState> vaultStart() async => VaultState.fromJson(await _spotCall('POST', '/api/vault/start'));
  Future<VaultState> vaultHint() async => VaultState.fromJson(await _spotCall('POST', '/api/vault/hint'));
  Future<VaultState> vaultAdminSet(int n) async =>
      VaultState.fromJson(await _spotCall('POST', '/api/vault/admin/set/$n'));
  Future<VaultReply> vaultAnswer(String answer) async =>
      VaultReply.fromJson(await _spotCall('POST', '/api/vault/answer', body: {'answer': answer}));

  // ------------------------------------------------ Round 4: Shifting Maze
  Future<MazeState> mazeState() async => MazeState.fromJson(await _spotCall('GET', '/api/maze/state'));
  Future<MazeState> mazeStart() async => MazeState.fromJson(await _spotCall('POST', '/api/maze/start'));
  Future<MazeState> mazeAdminSet(int n) async =>
      MazeState.fromJson(await _spotCall('POST', '/api/maze/admin/set/$n'));
  Future<MazeReply> mazeMove(String dir) async =>
      MazeReply.fromJson(await _spotCall('POST', '/api/maze/move', body: {'dir': dir}));
  Future<MazeHint> mazeHint() async => MazeHint.fromJson(await _spotCall('POST', '/api/maze/hint'));
  Future<MazeReply> mazeAdminSkip() async => MazeReply.fromJson(await _spotCall('POST', '/api/maze/admin/skip'));

  // ----------------------------------------- Round 5: Rapid Fire Gauntlet
  Future<RapidState> rapidState() async => RapidState.fromJson(await _spotCall('GET', '/api/rapid/state'));
  Future<RapidState> rapidStart() async => RapidState.fromJson(await _spotCall('POST', '/api/rapid/start'));
  Future<RapidState> rapidAdminSet(int n) async =>
      RapidState.fromJson(await _spotCall('POST', '/api/rapid/admin/set/$n'));
  Future<RapidNext> rapidNext() async => RapidNext.fromJson(await _spotCall('POST', '/api/rapid/next'));
  /// No choice = this device thinks time ran out. If the game was paused by
  /// then there is time left after all, so that is never held: it throws
  /// [GamePausedException] and the screen carries on with the question.
  Future<RapidVerdict> rapidAnswer(int idx, String? choice) async =>
      RapidVerdict.fromJson(await _spotCall('POST', '/api/rapid/answer', body: {'idx': idx, 'choice': choice}, hold: choice != null));

  // --------------------------------------------------- Round 6: Shadow Lab
  Future<ShadowState> shadowState() async => ShadowState.fromJson(await _spotCall('GET', '/api/shadow/state'));
  Future<ShadowState> shadowStart() async => ShadowState.fromJson(await _spotCall('POST', '/api/shadow/start'));
  Future<ShadowState> shadowAdminSet(int n) async =>
      ShadowState.fromJson(await _spotCall('POST', '/api/shadow/admin/set/$n'));
  Future<ShadowNext> shadowNext() async => ShadowNext.fromJson(await _spotCall('POST', '/api/shadow/next'));
  Future<ShadowVerdict> shadowAnswer(int idx, String? choice) async =>
      ShadowVerdict.fromJson(await _spotCall('POST', '/api/shadow/answer', body: {'idx': idx, 'choice': choice}, hold: choice != null));

  // ------------------------------------------------- Round 7: Black Market
  Future<MarketState> marketState() async => MarketState.fromJson(await _spotCall('GET', '/api/market/state'));
  Future<MarketState> marketStart() async => MarketState.fromJson(await _spotCall('POST', '/api/market/start'));
  Future<MarketState> marketJob(String tier) async =>
      MarketState.fromJson(await _spotCall('POST', '/api/market/job', body: {'tier': tier}));
  Future<MarketVerdict> marketAnswer(String? choice) async =>
      MarketVerdict.fromJson(await _spotCall('POST', '/api/market/answer', body: {'choice': choice}));
  Future<MarketBuy> marketBuy(String item, {String? target}) async =>
      MarketBuy.fromJson(await _spotCall('POST', '/api/market/buy', body: {'item': item, 'target': target}));
  Future<MarketFx> marketFx() async => MarketFx.fromJson(await _spotCall('GET', '/api/market/fx'));
  Future<MarketState> marketAdmin(String what) async =>
      MarketState.fromJson(await _spotCall('POST', '/api/market/admin/$what'));

  // ------------------------------------------------- Round 8: Ghost Signal
  Future<GhostState> ghostState() async => GhostState.fromJson(await _spotCall('GET', '/api/ghost/state'));
  Future<GhostState> ghostStart() async => GhostState.fromJson(await _spotCall('POST', '/api/ghost/start'));
  Future<GhostState> ghostHint() async => GhostState.fromJson(await _spotCall('POST', '/api/ghost/hint'));
  Future<GhostState> ghostAdminSet(int n) async =>
      GhostState.fromJson(await _spotCall('POST', '/api/ghost/admin/set/$n'));
  Future<GhostReply> ghostScan(String code) async =>
      GhostReply.fromJson(await _spotCall('POST', '/api/ghost/scan', body: {'code': code}));
  Future<GhostReply> ghostSeal(String word) async =>
      GhostReply.fromJson(await _spotCall('POST', '/api/ghost/seal', body: {'word': word}));
  Future<GhostReply> ghostFinal(List<String> words) async =>
      GhostReply.fromJson(await _spotCall('POST', '/api/ghost/final', body: {'words': words}));
  Future<GhostReply> ghostAdminSkip() async => GhostReply.fromJson(await _spotCall('POST', '/api/ghost/admin/skip'));

  // ---------------------------------------------------- Round 9: Five Keys
  Future<KeysState> keysState() async => KeysState.fromJson(await _spotCall('GET', '/api/keys/state'));
  Future<KeysState> keysStart({bool force = false}) async =>
      KeysState.fromJson(await _spotCall('POST', '/api/keys/start${force ? '?force=true' : ''}'));
  Future<KeysState> keysHint() async => KeysState.fromJson(await _spotCall('POST', '/api/keys/hint'));
  Future<KeysState> keysRenew(int seat) async => KeysState.fromJson(await _spotCall('POST', '/api/keys/seat/$seat/renew'));
  Future<KeysState> keysAdminSet(int n) async =>
      KeysState.fromJson(await _spotCall('POST', '/api/keys/admin/set/$n'));
  Future<KeysReply> keysAnswer(String answer) async =>
      KeysReply.fromJson(await _spotCall('POST', '/api/keys/answer', body: {'answer': answer}));

  /// QR image for one phone. <img> can't send headers, so the token rides in the URL.
  /// [address] is where phones open the app (the public address).
  String keysQrUrl(int seat, String address) => Uri.parse('$base/api/keys/qr/$seat.png')
      .replace(queryParameters: {'token': token ?? '', 'base': address}).toString();

  /// A phone's own card, opened from its QR link (no login).
  Future<Map<String, dynamic>> keysPhone(String key) async {
    final res = await http.get(Uri.parse('$base/api/keys/phone/$key')).timeout(const Duration(seconds: 8));
    final json = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode == 403) throw TerminatedException(_detail(json, res.statusCode));
    if (res.statusCode != 200) throw ApiException(_detail(json, res.statusCode));
    return json as Map<String, dynamic>;
  }

  // ------------------------------------------------- Round 10: The Guardian
  Future<GuardState> guardState() async => GuardState.fromJson(await _spotCall('GET', '/api/guard/state'));
  Future<GuardState> guardStart() async => GuardState.fromJson(await _spotCall('POST', '/api/guard/start'));
  Future<GuardState> guardHint() async => GuardState.fromJson(await _spotCall('POST', '/api/guard/hint'));
  Future<GuardState> guardAdminSet(int n) async =>
      GuardState.fromJson(await _spotCall('POST', '/api/guard/admin/set/$n'));
  /// The guard is an AI: its answer can take a few seconds.
  Future<GuardState> guardSay(String text) async =>
      GuardState.fromJson(await _spotCall('POST', '/api/guard/say', body: {'text': text}, seconds: 60));
  Future<GuardReply> guardUnlock(String answer) async =>
      GuardReply.fromJson(await _spotCall('POST', '/api/guard/unlock', body: {'answer': answer}));

  // ------------------------------------------------- organiser (admin login)
  /// Organiser calls use the admin account's own login token.
  Map<String, String> get _adminHeaders =>
      {'Content-Type': 'application/json', 'Authorization': 'Bearer ${token ?? ''}'};

  Future<Map<String, dynamic>> _adminCall(String method, String path, {Object? body}) async {
    final uri = Uri.parse('$base$path');
    final h = _adminHeaders;
    final enc = body == null ? null : jsonEncode(body);
    final res = switch (method) {
      'GET' => await http.get(uri, headers: h).timeout(const Duration(seconds: 8)),
      'PUT' => await http.put(uri, headers: h, body: enc).timeout(const Duration(seconds: 20)),
      _ => await http.post(uri, headers: h, body: enc).timeout(const Duration(seconds: 20)),
    };
    final json = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode != 200) throw ApiException(_detail(json, res.statusCode));
    return json as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> adminOverview() => _adminCall('GET', '/api/admin/overview');

  /// One round's console: status, sets, every team's set / progress / score.
  Future<Map<String, dynamic>> adminConsole(int round) => _adminCall('GET', '/api/admin/console/$round');

  /// Answer key for one set of a round.
  Future<List<Map<String, dynamic>>> adminAnswers(int round, int set) async =>
      ((await _adminCall('GET', '/api/admin/console/$round/answers/$set'))['items'] as List)
          .cast<Map<String, dynamic>>();

  /// Rounds 1 to 10 with every set's answers: {number, name, sets: {"1": [items]}, error}.
  Future<List<Map<String, dynamic>>> adminAnswerBook() async =>
      ((await _adminCall('GET', '/api/admin/answers'))['rounds'] as List).cast<Map<String, dynamic>>();

  /// Every team's current round, its set in each round, and its live answers.
  Future<List<Map<String, dynamic>>> adminPlaying() async =>
      ((await _adminCall('GET', '/api/admin/playing'))['teams'] as List).cast<Map<String, dynamic>>();

  /// status: upcoming, live or closed.
  Future<void> adminSetRoundStatus(int round, String status) =>
      _adminCall('PUT', '/api/admin/rounds/$round', body: {'status': status});

  /// Starts the hunt (opens every round; teams go through them in order) or ends it.
  Future<void> adminHunt({required bool start}) => _adminCall('POST', '/api/admin/hunt/${start ? 'start' : 'end'}');

  /// Stops the countdown that would end the hunt for the first finisher.
  Future<void> adminCancelFinalCall() => _adminCall('POST', '/api/admin/final-call/cancel');

  /// Lets one stuck team move on past a round, or brings it back.
  Future<void> adminSkipRound(String code, int round, bool skip) =>
      _adminCall('PUT', '/api/admin/teams/$code/rounds/$round/skip', body: {'skip': skip});

  /// Throws a team out of the hunt, whatever round it is in, or brings it back where it was.
  Future<void> adminTerminate(String code, {required bool terminated, String reason = ''}) =>
      _adminCall('PUT', '/api/admin/teams/$code/termination', body: {'terminated': terminated, 'reason': reason});

  /// Starts test accounts ([users]: test1 to test4) at [round]; every round before it is finished with random gold.
  Future<Map<String, dynamic>> adminJumpTesters(int round, List<String> users) =>
      _adminCall('POST', '/api/admin/testers/jump', body: {'round': round, 'users': users});

  /// Wipe one team's progress in one round (slug from [adminConsole]).
  Future<void> adminResetTeam(String slug, String code) => _adminCall('POST', '/api/admin/$slug/reset/$code');

  /// Round 8 sticker sheet as a PDF: QR codes point to [address]/G/CODE.
  Future<List<int>> adminGhostStickersPdf(String address, {bool showCode = false}) async {
    return _adminPdf('ghost/stickers.pdf', {'base': address, 'show_code': showCode ? '1' : '0'});
  }

  /// One page to print and cut: each QR with only its place under it.
  Future<List<int>> adminGhostPlaceStickersPdf(String address) =>
      _adminPdf('ghost/place-stickers.pdf', {'base': address});

  /// Organisers' list of every QR with its place, spot, riddle and sets.
  Future<List<int>> adminGhostQrListPdf(String address) => _adminPdf('ghost/qr-list.pdf', {'base': address});

  Future<List<int>> _adminPdf(String path, Map<String, String> query) async {
    final uri = Uri.parse('$base/api/admin/$path').replace(queryParameters: query);
    final res = await http.get(uri, headers: _adminHeaders).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      Object? body;
      try {
        body = jsonDecode(res.body);
      } catch (_) {}
      throw ApiException(_detail(body, res.statusCode));
    }
    return res.bodyBytes;
  }

  /// scope: 'round' (with [round]), 'progress' (keep teams) or 'everything'.
  Future<Map<String, dynamic>> adminReset(String scope, {int? round}) => _adminCall(
        'POST',
        '/api/admin/reset',
        body: {'scope': scope, 'round': round, 'confirm': 'RESET'},
      );

  static String _detail(Object? body, int status) {
    if (body is Map) {
      final d = body['detail'];
      if (d is String) return d;
      if (d is List && d.isNotEmpty && d.first is Map) {
        final msg = (d.first as Map)['msg'];
        if (msg is String) return msg.replaceFirst('Value error, ', '');
      }
    }
    return 'Could not register team ($status)';
  }
}

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The organisers have thrown this phone's team out.
class TerminatedException extends ApiException {
  TerminatedException(super.message);
}

/// Whether the logged-in team is out of the hunt, and why.
class Termination {
  const Termination({this.terminated = false, this.reason = ''});
  final bool terminated;
  final String reason;

  factory Termination.fromJson(Map<String, dynamic> j) =>
      Termination(terminated: (j['terminated'] as bool?) ?? false, reason: (j['reason'] as String?) ?? '');
}

class GameInfo {
  GameInfo({
    required this.teams,
    required this.players,
    required this.maxTeams,
    required this.teamSize,
    required this.membersRequired,
  });
  final int teams;
  final int players;
  final int maxTeams;
  final int teamSize;
  final int membersRequired;

  int get teamsRemaining => (maxTeams - teams).clamp(0, maxTeams);
  bool get registrationOpen => teams < maxTeams;

  factory GameInfo.fromJson(Map<String, dynamic> j) => GameInfo(
        teams: j['teams'] as int,
        players: j['players'] as int,
        maxTeams: (j['max_teams'] as int?) ?? 10,
        teamSize: (j['team_size'] as int?) ?? 5,
        membersRequired: (j['members_required'] as int?) ?? 4,
      );
}

class Team {
  Team({
    required this.code,
    required this.teamName,
    required this.leader,
    required this.members,
    required this.size,
  });
  final String code;
  final String teamName;
  final String leader;
  final List<String> members;
  final int size;

  factory Team.fromJson(Map<String, dynamic> j) => Team(
        code: j['code'] as String,
        teamName: j['team_name'] as String,
        leader: j['leader'] as String,
        members: (j['members'] as List).cast<String>(),
        size: j['size'] as int,
      );
}

/// Returned once at registration: the team plus its generated login.
class RegisteredTeam extends Team {
  RegisteredTeam({
    required super.code,
    required super.teamName,
    required super.leader,
    required super.members,
    required super.size,
    required this.username,
    required this.password,
  });
  final String username;
  final String password;

  factory RegisteredTeam.fromJson(Map<String, dynamic> j) => RegisteredTeam(
        code: j['code'] as String,
        teamName: j['team_name'] as String,
        leader: j['leader'] as String,
        members: (j['members'] as List).cast<String>(),
        size: j['size'] as int,
        username: j['username'] as String,
        password: j['password'] as String,
      );
}

class RoundInfo {
  RoundInfo(this.number, this.name, this.kind, this.status, {this.revealed = true});
  final int number;
  final String name;
  final String kind;
  final String status; // upcoming | live | closed
  final bool revealed; // false until the first team reaches this round
}

/// Seconds as "4:07" or "1:02:45".
String clockLabel(int s) {
  String two(int v) => v.toString().padLeft(2, '0');
  final h = s ~/ 3600, m = s ~/ 60 % 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '$m:${two(s % 60)}';
}

/// A game clock as the server read it; [now] keeps counting between refreshes.
/// The game was paused before this "time is up" reached the server.
class GamePausedException implements Exception {
  const GamePausedException();
}

class GameClock {
  GameClock({this.started = false, this.running = false, this.seconds = 0, this.ended = false}) : _at = HuntPause.now();
  final bool started;
  final bool running;
  final bool ended;
  final int seconds;
  final DateTime _at;

  int get now => running ? seconds + HuntPause.now().difference(_at).inSeconds : seconds;

  factory GameClock.fromJson(Map<String, dynamic>? j) => GameClock(
        started: (j?['started'] as bool?) ?? false,
        running: (j?['running'] as bool?) ?? false,
        ended: (j?['ended'] as bool?) ?? false,
        seconds: (j?['seconds'] as int?) ?? 0,
      );
}

class RoundProgress {
  RoundProgress(this.round, this.status, this.score, {this.done = 0, this.total = 0, this.unit = 'STEP', this.access = 'sealed', this.seconds, this.setNo});
  final int round;
  final String status; // pending | in_progress | completed
  final int score;
  final int done; // steps finished inside the round (clues, plates, questions ...)
  final int total; // steps in the round; 0 until the team has started it
  final String unit; // CLUE, PLATE, STEP, MAZE, Q

  /// Where this round stands in the team's sequence: done | playing | open |
  /// waiting (next, not opened by the organisers yet) | sealed | closed | skipped.
  final String access;
  final int? seconds; // time taken, once finished
  final int? setNo; // puzzle set given to the team; null before it starts, and in Round 7

  /// The team has reached this round, so it may know what it is.
  bool get reached => access != 'sealed' && access != 'waiting';

  double get fraction => total == 0 ? 0 : (done / total).clamp(0.0, 1.0);

  /// The step the team is on now, for example "Q 7/20" or "CLUE 3/5".
  String get stepLabel {
    if (total == 0) return 'STARTING';
    final cur = (done + 1).clamp(1, total);
    return '$unit $cur/$total';
  }
}

class TeamStanding {
  TeamStanding({
    required this.code,
    required this.teamName,
    required this.leader,
    required this.size,
    required this.rounds,
    required this.completed,
    required this.totalScore,
    required this.rank,
    required this.clock,
    this.finished = false,
    this.finishPlace,
    this.isTest = false,
  });
  final bool isTest;
  final GameClock clock; // total game time
  final bool finished; // played the last round, none left
  final int? finishPlace; // 1 = first to finish by the clock, not who is winning
  final String code;
  final String teamName;
  final String leader;
  final int size;
  final List<RoundProgress> rounds;
  final int completed;
  final int totalScore;
  final int rank; // from the server: finishers first, then gold; level teams share it

}

/// Who won. Decided once every team has finished, or the organisers end the hunt.
class HuntResult {
  const HuntResult({this.decided = false, this.waiting = 0, this.id = '', this.places = const [], this.awards = const []});
  final bool decided;
  final int waiting; // teams still playing
  final String id; // changes when the outcome does
  final List<(String, int)> places; // team code and place, best first; level teams share a place
  final List<Award> awards; // at least one per team; empty until the server has worked them out

  factory HuntResult.fromJson(Map<String, dynamic>? j) => HuntResult(
        decided: (j?['decided'] as bool?) ?? false,
        waiting: (j?['waiting'] as int?) ?? 0,
        id: (j?['id'] as String?) ?? '',
        places: [for (final p in (j?['places'] as List?) ?? const []) (p['code'] as String, p['place'] as int)],
        awards: [for (final a in (j?['awards'] as List?) ?? const []) Award.fromJson(a as Map<String, dynamic>)],
      );
}

/// What one team is honoured for once the winner is known.
class Award {
  const Award({required this.key, required this.title, required this.code, required this.teamName, required this.line, this.quote = ''});
  final String key; // which award: picks the icon
  final String title;
  final String code; // the team
  final String teamName;
  final String line; // what it did
  final String quote; // its own words, for the funniest chat

  factory Award.fromJson(Map<String, dynamic> j) => Award(
        key: j['key'] as String,
        title: j['title'] as String,
        code: j['code'] as String,
        teamName: j['team_name'] as String,
        line: j['line'] as String,
        quote: (j['quote'] as String?) ?? '',
      );
}

/// One line from the AI commentator, for the TV.
class CommentaryLine {
  const CommentaryLine(this.id, this.text, this.ageMs);
  final int id;
  final String text;
  final int ageMs;

  factory CommentaryLine.fromJson(Map<String, dynamic> j) =>
      CommentaryLine(j['id'] as int, j['text'] as String, (j['age_ms'] as int?) ?? 0);
}

class Dashboard {
  Dashboard(this.rounds, this.teams, this.maxTeams,
      {this.marketFeed = const [], this.guardFeed = const [], required this.hunt,
      this.result = const HuntResult(),
      this.commentary = const [],
      this.finalCall});
  final List<RoundInfo> rounds;
  final List<TeamStanding> teams;
  final int maxTeams;
  final HuntResult result;
  final FinalCall? finalCall; // the countdown after the first team is done
  final GameClock hunt; // the whole event, from "Start the hunt"
  final List<MarketEvent> marketFeed; // Round 7 attacks of the last 2 minutes, newest first
  final List<GuardBreach> guardFeed; // Round 10 vaults opened, newest first
  final List<CommentaryLine> commentary; // newest first

  /// Teams with their place, in the server's order; level teams share a place.
  /// The hidden test account is left out, unless it is [me].
  List<(TeamStanding, int)> standings({String? me}) {
    final list = teams.where((t) => !t.isTest || t.code == me).toList();
    final out = <(TeamStanding, int)>[];
    for (var i = 0; i < list.length; i++) {
      final level = i > 0 && list[i].rank == list[i - 1].rank;
      out.add((list[i], level ? out.last.$2 : i + 1));
    }
    return out;
  }

  factory Dashboard.fromJson(Map<String, dynamic> j) => Dashboard(
        (j['rounds'] as List)
            .map((r) => RoundInfo(r['number'] as int, r['name'] as String,
                r['kind'] as String,
                r['status'] as String,
                revealed: (r['revealed'] as bool?) ?? true))
            .toList(),
        (j['teams'] as List)
            .map((t) => TeamStanding(
                  code: t['code'] as String,
                  teamName: t['team_name'] as String,
                  leader: t['leader'] as String,
                  size: t['size'] as int,
                  completed: t['completed'] as int,
                  totalScore: t['total_score'] as int,
                  rank: t['rank'] as int,
                  isTest: (t['is_test'] as bool?) ?? false,
                  clock: GameClock.fromJson(t['clock'] as Map<String, dynamic>?),
                  finished: (t['finished'] as bool?) ?? false,
                  finishPlace: t['finish_place'] as int?,
                  rounds: (t['rounds'] as List)
                      .map((r) => RoundProgress(r['round'] as int, r['status'] as String, r['score'] as int,
                          done: (r['done'] as int?) ?? 0,
                          total: (r['total'] as int?) ?? 0,
                          unit: (r['unit'] as String?) ?? 'STEP',
                          access: (r['access'] as String?) ?? 'sealed',
                          seconds: r['seconds'] as int?,
                          setNo: r['set'] as int?))
                      .toList(),
                ))
            .toList(),
        (j['max_teams'] as int?) ?? 10,
        hunt: GameClock.fromJson(j['hunt'] as Map<String, dynamic>?),
        result: HuntResult.fromJson(j['result'] as Map<String, dynamic>?),
        finalCall: FinalCall.fromJson(j['final_call'] as Map<String, dynamic>?),
        marketFeed: ((j['market_feed'] as List?) ?? const [])
            .map((e) => MarketEvent.fromJson(e as Map<String, dynamic>))
            .toList(),
        guardFeed: ((j['guard_feed'] as List?) ?? const [])
            .map((e) => GuardBreach.fromJson(e as Map<String, dynamic>))
            .toList(),
        commentary: ((j['commentary'] as List?) ?? const [])
            .map((e) => CommentaryLine.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class WhisperClue {
  WhisperClue({required this.k, required this.status, required this.points, this.answer});
  final int k;
  final String status; // solved | current | locked
  final int points;
  final String? answer;

  factory WhisperClue.fromJson(Map<String, dynamic> j) => WhisperClue(
        k: j['k'] as int,
        status: j['status'] as String,
        points: j['points'] as int,
        answer: j['answer'] as String?,
      );
}

/// A team's live state in Round 1 (Whisper Chain).
class WhisperState {
  WhisperState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.total,
    required this.solved,
    required this.current,
    required this.score,
    required this.bonus,
    required this.hints,
    required this.hintsLeft,
    required this.nextHintCost,
    required this.lockSeconds,
    required this.elapsedSeconds,
    required this.clues,
    required this.maxScore,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;
  final String roundStatus; // upcoming | live | closed
  final bool started;
  final bool finished;
  final int total;
  final int solved;
  final int? current;
  final int score;
  final int bonus;
  final List<String> hints;
  final int hintsLeft;
  final int nextHintCost;
  final int lockSeconds;
  final int elapsedSeconds;
  final List<WhisperClue> clues;
  final int maxScore;

  factory WhisperState.fromJson(Map<String, dynamic> j) => WhisperState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        total: j['total'] as int,
        solved: j['solved'] as int,
        current: j['current'] as int?,
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        hints: (j['hints'] as List).cast<String>(),
        hintsLeft: j['hints_left'] as int,
        nextHintCost: (j['next_hint_cost'] as int?) ?? 0,
        lockSeconds: j['lock_seconds'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        clues: (j['clues'] as List)
            .map((e) => WhisperClue.fromJson(e as Map<String, dynamic>))
            .toList(),
        maxScore: j['max_score'] as int,
        isAdmin: (j['is_admin'] as bool?) ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: (j['sets_total'] as int?) ?? 10,
      );
}

class WhisperAnswer {
  WhisperAnswer(
      {required this.correct, required this.message, required this.points, required this.state});
  final bool correct;
  final String message;
  final int points;
  final WhisperState state;

  factory WhisperAnswer.fromJson(Map<String, dynamic> j) => WhisperAnswer(
        correct: j['correct'] as bool,
        message: j['message'] as String,
        points: j['points'] as int,
        state: WhisperState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

class SpotFound {
  SpotFound({required this.idx, required this.cx, required this.cy, required this.r, this.slot, this.letter});
  final int idx;
  final double cx; // 0..1 across the image
  final double cy; // 0..1 down the image
  final double r; // radius in pixels of the 1000-wide original
  final int? slot;
  final String? letter;

  factory SpotFound.fromJson(Map<String, dynamic> j) => SpotFound(
        idx: j['idx'] as int,
        cx: (j['cx'] as num).toDouble(),
        cy: (j['cy'] as num).toDouble(),
        r: (j['r'] as num).toDouble(),
        slot: j['slot'] as int?,
        letter: j['letter'] as String?,
      );
}

class SpotPlate {
  SpotPlate({required this.k, required this.status, required this.points});
  final int k;
  final String status; // solved | current | locked
  final int points;

  factory SpotPlate.fromJson(Map<String, dynamic> j) =>
      SpotPlate(k: j['k'] as int, status: j['status'] as String, points: j['points'] as int);
}

/// A team's live state in Round 2 (Hidden Clue Images).
class SpotState {
  SpotState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.plate,
    required this.plates,
    required this.score,
    required this.bonus,
    required this.maxScore,
    required this.found,
    required this.slots,
    required this.totalDiffs,
    required this.hints,
    required this.hintsLeft,
    required this.nextHintCost,
    required this.lockSeconds,
    required this.elapsedSeconds,
    required this.answers,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int plate; // 1..3, 4 once finished
  final List<SpotPlate> plates;
  final int score;
  final int bonus;
  final int maxScore;
  final List<SpotFound> found;
  final List<String?> slots;
  final int totalDiffs;
  final List<String> hints;
  final int hintsLeft;
  final int nextHintCost;
  final int lockSeconds;
  final int elapsedSeconds;
  final Map<String, String> answers;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;

  factory SpotState.fromJson(Map<String, dynamic> j) => SpotState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        plate: j['plate'] as int,
        plates: (j['plates'] as List).map((e) => SpotPlate.fromJson(e as Map<String, dynamic>)).toList(),
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        maxScore: j['max_score'] as int,
        found: (j['found'] as List).map((e) => SpotFound.fromJson(e as Map<String, dynamic>)).toList(),
        slots: (j['slots'] as List).map((e) => e as String?).toList(),
        totalDiffs: j['total_diffs'] as int,
        hints: (j['hints'] as List).cast<String>(),
        hintsLeft: j['hints_left'] as int,
        nextHintCost: (j['next_hint_cost'] as int?) ?? 0,
        lockSeconds: j['lock_seconds'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        answers: ((j['answers'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, v as String)),
        isAdmin: (j['is_admin'] as bool?) ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: (j['sets_total'] as int?) ?? 10,
      );
}

/// Reply to a tap (result: hit | known | miss) or to an answer (correct).
class SpotReply {
  SpotReply({required this.ok, required this.result, required this.message, required this.points, required this.state});
  final bool ok;
  final String result;
  final String message;
  final int points;
  final SpotState state;

  factory SpotReply.fromJson(Map<String, dynamic> j, String kind) => SpotReply(
        ok: kind == 'correct' ? (j['correct'] as bool) : (j['result'] == 'hit'),
        result: (j['result'] as String?) ?? (j['correct'] == true ? 'correct' : 'wrong'),
        message: j['message'] as String,
        points: (j['points'] as int?) ?? 0,
        state: SpotState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

/// One puzzle of Round 3: a ladder rung (cipher) or a vault lock.
class VaultPuzzle {
  VaultPuzzle({
    required this.kind,
    required this.title,
    required this.text,
    this.cipher = '',
    this.length = 0,
    this.symbols = const [],
    this.pick = 0,
  });
  final String kind; // cipher | digits | word | symbols | master
  final String title;
  final String text;
  final String cipher;
  final int length;
  final List<String> symbols;
  final int pick;

  factory VaultPuzzle.fromJson(Map<String, dynamic> j) => VaultPuzzle(
        kind: j['kind'] as String,
        title: j['title'] as String,
        text: j['text'] as String,
        cipher: (j['cipher'] as String?) ?? '',
        length: (j['length'] as int?) ?? 0,
        symbols: ((j['symbols'] as List?) ?? const []).cast<String>(),
        pick: (j['pick'] as int?) ?? 0,
      );
}

class VaultStep {
  VaultStep(this.k, this.status, this.points);
  final int k;
  final String status; // solved | current | locked
  final int points;
}

class VaultState {
  VaultState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.step,
    required this.steps,
    required this.score,
    required this.bonus,
    required this.maxScore,
    required this.puzzle,
    required this.hints,
    required this.hintsLeft,
    required this.nextHintCost,
    required this.lockSeconds,
    required this.elapsedSeconds,
    required this.answers,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int step; // 1..9, 10 once finished
  final List<VaultStep> steps;
  final int score;
  final int bonus;
  final int maxScore;
  final VaultPuzzle? puzzle;
  final List<String> hints;
  final int hintsLeft;
  final int nextHintCost;
  final int lockSeconds;
  final int elapsedSeconds;
  final Map<String, String> answers;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;

  factory VaultState.fromJson(Map<String, dynamic> j) => VaultState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        step: j['step'] as int,
        steps: (j['steps'] as List)
            .map((e) => VaultStep(e['k'] as int, e['status'] as String, e['points'] as int))
            .toList(),
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        maxScore: j['max_score'] as int,
        puzzle: j['puzzle'] == null ? null : VaultPuzzle.fromJson(j['puzzle'] as Map<String, dynamic>),
        hints: (j['hints'] as List).cast<String>(),
        hintsLeft: j['hints_left'] as int,
        nextHintCost: (j['next_hint_cost'] as int?) ?? 0,
        lockSeconds: j['lock_seconds'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        answers: ((j['answers'] as Map?) ?? {}).map((k, v) => MapEntry(k as String, v as String)),
        isAdmin: (j['is_admin'] as bool?) ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: (j['sets_total'] as int?) ?? 10,
      );
}

class VaultReply {
  VaultReply({required this.ok, required this.message, required this.points, required this.state});
  final bool ok;
  final String message;
  final int points;
  final VaultState state;

  factory VaultReply.fromJson(Map<String, dynamic> j) => VaultReply(
        ok: j['correct'] as bool,
        message: j['message'] as String,
        points: (j['points'] as int?) ?? 0,
        state: VaultState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

// ------------------------------------------------------- Round 4: Shifting Maze
/// Tile openings: N=1, E=2, S=4, W=8.
int mazeRot(int m, int n) {
  for (var i = 0; i < ((n % 4) + 4) % 4; i++) {
    m = ((m << 1) | (m >> 3)) & 15;
  }
  return m;
}

class MazeSpin {
  MazeSpin(this.r, this.c, this.dir, this.turns);
  final int r;
  final int c;
  final int dir; // 1 clockwise, -1 anticlockwise
  final int turns; // quarter turns so far (signed)
}

class MazeBoard {
  MazeBoard({
    required this.size,
    required this.tiles,
    required this.every,
    required this.clock,
    required this.nextTurnIn,
    required this.spin,
    required this.start,
    required this.exit,
    required this.key,
    required this.hasKey,
    required this.pos,
    required this.par,
  });
  final int size;
  final List<List<int>> tiles; // base openings, before any spinning
  final int every;
  final int clock;
  final int nextTurnIn;
  final List<MazeSpin> spin;
  final List<int> start;
  final List<int> exit;
  final List<int>? key;
  final bool hasKey;
  final List<int> pos;
  final int par;

  MazeSpin? spinAt(int r, int c) {
    for (final s in spin) {
      if (s.r == r && s.c == c) return s;
    }
    return null;
  }

  /// Openings of a tile, [ahead] extra turns into the future.
  int maskAt(int r, int c, {int ahead = 0}) {
    final s = spinAt(r, c);
    final b = tiles[r][c];
    return s == null ? b : mazeRot(b, s.turns + s.dir * ahead);
  }

  static const _steps = {
    'N': [-1, 0, 1, 4],
    'E': [0, 1, 2, 8],
    'S': [1, 0, 4, 1],
    'W': [0, -1, 8, 2],
  };

  /// Where a move goes right now, or null if a wall is in the way.
  List<int>? target(String d) {
    final s = _steps[d]!;
    final r = pos[0], c = pos[1];
    final nr = r + s[0], nc = c + s[1];
    if (nr < 0 || nc < 0 || nr >= size || nc >= size) return null;
    if (maskAt(r, c) & s[2] != 0 && maskAt(nr, nc) & s[3] != 0) return [nr, nc];
    return null;
  }

  factory MazeBoard.fromJson(Map<String, dynamic> j) => MazeBoard(
        size: j['size'] as int,
        tiles: (j['tiles'] as List).map((row) => (row as List).cast<int>().toList()).toList(),
        every: j['every'] as int,
        clock: j['clock'] as int,
        nextTurnIn: j['next_turn_in'] as int,
        spin: (j['spin'] as List)
            .map((e) => MazeSpin(e['r'] as int, e['c'] as int, e['dir'] as int, e['turns'] as int))
            .toList(),
        start: (j['start'] as List).cast<int>(),
        exit: (j['exit'] as List).cast<int>(),
        key: (j['key'] as List?)?.cast<int>(),
        hasKey: j['has_key'] as bool,
        pos: (j['pos'] as List).cast<int>(),
        par: j['par'] as int,
      );
}

class MazeLevel {
  MazeLevel(this.k, this.status, this.points, this.moves, this.par, this.size, this.base);
  final int k;
  final String status; // solved | current | locked
  final int points;
  final int moves;
  final int par;
  final int size;
  final int base;
}

class MazeState {
  MazeState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.level,
    required this.levels,
    required this.score,
    required this.bonus,
    required this.maxScore,
    required this.board,
    required this.moves,
    required this.hintsUsed,
    required this.hintsLeft,
    required this.hintCost,
    required this.elapsedSeconds,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int level; // 1..3, 4 once finished
  final List<MazeLevel> levels;
  final int score;
  final int bonus;
  final int maxScore;
  final MazeBoard? board;
  final int moves;
  final int hintsUsed;
  final int hintsLeft;
  final int hintCost;
  final int elapsedSeconds;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;

  factory MazeState.fromJson(Map<String, dynamic> j) => MazeState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        level: j['level'] as int,
        levels: (j['levels'] as List)
            .map((e) => MazeLevel(e['k'] as int, e['status'] as String, e['points'] as int, e['moves'] as int,
                e['par'] as int, e['size'] as int, e['base'] as int))
            .toList(),
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        maxScore: j['max_score'] as int,
        board: j['board'] == null ? null : MazeBoard.fromJson(j['board'] as Map<String, dynamic>),
        moves: j['moves'] as int,
        hintsUsed: j['hints_used'] as int,
        hintsLeft: j['hints_left'] as int,
        hintCost: j['hint_cost'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        isAdmin: (j['is_admin'] as bool?) ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: (j['sets_total'] as int?) ?? 10,
      );
}

class MazeReply {
  MazeReply({required this.ok, required this.event, required this.message, required this.points, required this.state});
  final bool ok;
  final String event; // moved | key | level | finished | blocked
  final String message;
  final int points;
  final MazeState state;

  factory MazeReply.fromJson(Map<String, dynamic> j) => MazeReply(
        ok: j['ok'] as bool,
        event: j['event'] as String,
        message: j['message'] as String,
        points: (j['points'] as int?) ?? 0,
        state: MazeState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

class MazeHint {
  MazeHint({required this.steps, required this.left, required this.state});
  final List<String> steps; // N E S W WAIT
  final int left; // moves to the finish along the best route
  final MazeState state;

  factory MazeHint.fromJson(Map<String, dynamic> j) => MazeHint(
        steps: (j['hint'] as List).cast<String>(),
        left: j['left'] as int,
        state: MazeState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

// ------------------------------------------------ Round 5: Rapid Fire Gauntlet
class RapidQuestion {
  RapidQuestion({
    required this.idx,
    required this.type,
    required this.title,
    required this.prompt,
    required this.show,
    required this.options,
    required this.data,
    required this.mediaMs,
    required this.windowMs,
    required this.remainingMs,
  });
  final int idx;
  final String type;
  final String title;
  final String prompt;
  final String show;
  final List<String> options;
  final Map<String, dynamic> data;
  final int mediaMs;
  final int windowMs;
  final int remainingMs;

  factory RapidQuestion.fromJson(Map<String, dynamic> j) => RapidQuestion(
        idx: j['idx'] as int,
        type: j['type'] as String,
        title: j['title'] as String,
        prompt: j['prompt'] as String,
        show: j['show'] as String,
        options: (j['options'] as List).map((e) => e as String).toList(),
        data: (j['data'] as Map).cast<String, dynamic>(),
        mediaMs: j['media_ms'] as int,
        windowMs: j['window_ms'] as int,
        remainingMs: j['remaining_ms'] as int,
      );
}

class RapidResult {
  RapidResult(this.idx, this.type, this.correct, this.points, this.ms);
  final int idx;
  final String type;
  final bool correct;
  final int points;
  final int ms;
}

class RapidState {
  RapidState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.current,
    required this.total,
    required this.score,
    required this.maxScore,
    required this.correct,
    required this.answerMs,
    required this.history,
    required this.pending,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int current;
  final int total;
  final int score;
  final int maxScore;
  final int correct;
  final int answerMs;
  final List<RapidResult> history;
  final RapidQuestion? pending;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;

  factory RapidState.fromJson(Map<String, dynamic> j) => RapidState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        current: j['current'] as int,
        total: j['total'] as int,
        score: j['score'] as int,
        maxScore: j['max_score'] as int,
        correct: j['correct'] as int,
        answerMs: j['answer_ms'] as int,
        history: (j['history'] as List)
            .map((e) => RapidResult(e['idx'] as int, e['type'] as String, e['correct'] as bool,
                e['points'] as int, e['ms'] as int))
            .toList(),
        pending: j['pending'] == null ? null : RapidQuestion.fromJson(j['pending'] as Map<String, dynamic>),
        isAdmin: j['is_admin'] as bool? ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: j['sets_total'] as int? ?? 10,
      );
}

class RapidVerdict {
  RapidVerdict({
    required this.idx,
    required this.correct,
    required this.late,
    required this.points,
    required this.answer,
    required this.state,
  });
  final int idx;
  final bool correct;
  final bool late;
  final int points;
  final String answer;
  final RapidState state;

  static RapidVerdict parse(Map<String, dynamic> m, RapidState st) => RapidVerdict(
        idx: m['idx'] as int,
        correct: m['correct'] as bool,
        late: m['late'] as bool,
        points: m['points'] as int,
        answer: m['answer'] as String,
        state: st,
      );

  factory RapidVerdict.fromJson(Map<String, dynamic> j) =>
      parse(j, RapidState.fromJson(j['state'] as Map<String, dynamic>));
}

class RapidNext {
  RapidNext({required this.missed, required this.state});
  final RapidVerdict? missed;
  final RapidState state;

  factory RapidNext.fromJson(Map<String, dynamic> j) {
    final st = RapidState.fromJson(j['state'] as Map<String, dynamic>);
    final m = j['missed'] as Map<String, dynamic>?;
    return RapidNext(missed: m == null ? null : RapidVerdict.parse(m, st), state: st);
  }
}

// --------------------------------------------------------- Round 6: Shadow Lab
/// A gravity solid: heights[x][z] blocks stacked on floor square (x, z).
/// x runs left to right, z from the back to the FRONT.
class ShadowSolid {
  ShadowSolid(this.w, this.d, this.h, this.heights);
  final int w, d, h;
  final List<List<int>> heights;

  factory ShadowSolid.fromJson(Map<String, dynamic> j) => ShadowSolid(
        j['w'] as int,
        j['d'] as int,
        j['h'] as int,
        (j['heights'] as List).map((c) => (c as List).map((v) => v as int).toList()).toList(),
      );
}

/// A flat grid of filled cells [column, row] (row 0 at the top). Net cells
/// also carry a colour as a third element.
class ShadowGrid {
  ShadowGrid(this.w, this.h, this.cells, this.colours);
  final int w, h;
  final List<List<int>> cells;
  final List<String?> colours;

  factory ShadowGrid.fromJson(Map<String, dynamic> j) {
    final raw = (j['cells'] as List).cast<List>();
    return ShadowGrid(
      j['w'] as int,
      j['h'] as int,
      [for (final c in raw) [c[0] as int, c[1] as int]],
      [for (final c in raw) c.length > 2 ? c[2] as String : null],
    );
  }
}

class ShadowOption {
  ShadowOption({this.grid, this.solid, this.net});
  final ShadowGrid? grid;
  final ShadowSolid? solid;
  final ShadowGrid? net;

  factory ShadowOption.fromJson(Map<String, dynamic> j) => ShadowOption(
        grid: j['grid'] == null ? null : ShadowGrid.fromJson(j['grid'] as Map<String, dynamic>),
        solid: j['solid'] == null ? null : ShadowSolid.fromJson(j['solid'] as Map<String, dynamic>),
        net: j['net'] == null ? null : ShadowGrid.fromJson(j['net'] as Map<String, dynamic>),
      );
}

class ShadowQuestion {
  ShadowQuestion({
    required this.idx,
    required this.tier,
    required this.type,
    required this.kind,
    required this.title,
    required this.prompt,
    required this.hint,
    required this.solid,
    required this.views,
    required this.cube,
    required this.options,
    required this.windowMs,
    required this.speedMax,
    required this.remainingMs,
  });
  final int idx;
  final int tier;
  final String type;
  final String kind; // choice | number
  final String title;
  final String prompt;
  final String hint;
  final ShadowSolid? solid;
  final Map<String, ShadowGrid>? views;
  final Map<String, String>? cube;
  final List<ShadowOption> options;
  final int windowMs;
  final int speedMax;
  final int remainingMs;

  factory ShadowQuestion.fromJson(Map<String, dynamic> j) => ShadowQuestion(
        idx: j['idx'] as int,
        tier: j['tier'] as int,
        type: j['type'] as String,
        kind: j['kind'] as String,
        title: j['title'] as String,
        prompt: j['prompt'] as String,
        hint: j['hint'] as String? ?? '',
        solid: j['solid'] == null ? null : ShadowSolid.fromJson(j['solid'] as Map<String, dynamic>),
        views: j['views'] == null
            ? null
            : (j['views'] as Map).map((k, v) => MapEntry(k as String, ShadowGrid.fromJson(v as Map<String, dynamic>))),
        cube: j['cube'] == null ? null : (j['cube'] as Map).map((k, v) => MapEntry(k as String, v as String)),
        options: (j['options'] as List).map((e) => ShadowOption.fromJson(e as Map<String, dynamic>)).toList(),
        windowMs: j['window_ms'] as int,
        speedMax: j['speed_max'] as int,
        remainingMs: j['remaining_ms'] as int,
      );
}

class ShadowResult {
  ShadowResult(this.idx, this.type, this.tier, this.correct, this.points, this.ms);
  final int idx;
  final String type;
  final int tier;
  final bool correct;
  final int points;
  final int ms;
}

class ShadowTier {
  ShadowTier(this.tier, this.windowMs, this.speedMax);
  final int tier;
  final int windowMs;
  final int speedMax;
}

class ShadowState {
  ShadowState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.current,
    required this.total,
    required this.score,
    required this.maxScore,
    required this.correct,
    required this.tiers,
    required this.history,
    required this.pending,
    this.isAdmin = false,
    this.setNo,
    this.setsTotal = 10,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int current;
  final int total;
  final int score;
  final int maxScore;
  final int correct;
  final List<ShadowTier> tiers;
  final List<ShadowResult> history;
  final ShadowQuestion? pending;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;

  factory ShadowState.fromJson(Map<String, dynamic> j) => ShadowState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        current: j['current'] as int,
        total: j['total'] as int,
        score: j['score'] as int,
        maxScore: j['max_score'] as int,
        correct: j['correct'] as int,
        tiers: (j['tiers'] as List)
            .map((e) => ShadowTier(e['tier'] as int, e['window_ms'] as int, e['speed_max'] as int))
            .toList(),
        history: (j['history'] as List)
            .map((e) => ShadowResult(e['idx'] as int, e['type'] as String, e['tier'] as int, e['correct'] as bool,
                e['points'] as int, e['ms'] as int))
            .toList(),
        pending: j['pending'] == null ? null : ShadowQuestion.fromJson(j['pending'] as Map<String, dynamic>),
        isAdmin: j['is_admin'] as bool? ?? false,
        setNo: j['set_no'] as int?,
        setsTotal: j['sets_total'] as int? ?? 10,
      );
}

class ShadowVerdict {
  ShadowVerdict({
    required this.idx,
    required this.correct,
    required this.late,
    required this.points,
    required this.answer,
    required this.state,
  });
  final int idx;
  final bool correct;
  final bool late;
  final int points;
  final String answer;
  final ShadowState state;

  static ShadowVerdict parse(Map<String, dynamic> m, ShadowState st) => ShadowVerdict(
        idx: m['idx'] as int,
        correct: m['correct'] as bool,
        late: m['late'] as bool,
        points: m['points'] as int,
        answer: m['answer'] as String,
        state: st,
      );

  factory ShadowVerdict.fromJson(Map<String, dynamic> j) =>
      parse(j, ShadowState.fromJson(j['state'] as Map<String, dynamic>));
}

class ShadowNext {
  ShadowNext({required this.missed, required this.state});
  final ShadowVerdict? missed;
  final ShadowState state;

  factory ShadowNext.fromJson(Map<String, dynamic> j) {
    final st = ShadowState.fromJson(j['state'] as Map<String, dynamic>);
    final m = j['missed'] as Map<String, dynamic>?;
    return ShadowNext(missed: m == null ? null : ShadowVerdict.parse(m, st), state: st);
  }
}

// ------------------------------------------------------ Round 7: Black Market
class MarketJob {
  MarketJob(this.tier, this.type, this.title, this.prompt, this.show, this.options, this.data, this.windowMs,
      this.remainingMs);
  final String tier, type, title, prompt, show;
  final List<String> options;
  final Map<String, dynamic> data;
  final int windowMs, remainingMs;

  factory MarketJob.fromJson(Map<String, dynamic> j) => MarketJob(
        j['tier'] as String,
        j['type'] as String,
        j['title'] as String,
        j['prompt'] as String,
        j['show'] as String,
        (j['options'] as List).cast<String>(),
        (j['data'] as Map).cast<String, dynamic>(),
        j['window_ms'] as int,
        j['remaining_ms'] as int,
      );
}

class MarketTier {
  MarketTier(this.id, this.name, this.secs, this.points, this.coins);
  final String id, name;
  final int secs, points, coins;
}

class MarketItem {
  MarketItem(this.id, this.name, this.cost, this.kind, this.secs, this.desc, this.left);
  final String id, name, kind, desc;
  final int cost, secs;
  final int? left; // how many more this team may buy, null = no limit
  bool get isAttack => kind == 'attack';
}

class MarketTarget {
  MarketTarget(this.code, this.teamName, this.points, this.immuneMs, this.cooldownMs, this.frozen, this.round);
  final String code, teamName;
  final int points, immuneMs, cooldownMs; // points = their whole hunt total
  final bool frozen;
  final int round; // round they are playing now, 0 = none
}

/// Sabotage on this team right now (any screen): effect -> ms left, and the
/// latest attacks on it.
class MarketFx {
  MarketFx(this.effects, this.events);
  final Map<String, int> effects;
  final List<MarketEvent> events;

  factory MarketFx.fromJson(Map<String, dynamic> j) => MarketFx(
        (j['effects'] as Map).map((k, v) => MapEntry(k as String, v as int)),
        (j['events'] as List).map((e) => MarketEvent.fromJson(e as Map<String, dynamic>)).toList(),
      );
}

class MarketEvent {
  MarketEvent(this.id, this.attacker, this.attackerName, this.target, this.targetName, this.item, this.result,
      this.amount, this.ageMs);
  final int id;
  final String attacker, attackerName, target, targetName, item, result;
  final int amount, ageMs;

  factory MarketEvent.fromJson(Map<String, dynamic> j) => MarketEvent(
        j['id'] as int,
        (j['attacker'] as String?) ?? '',
        j['attacker_name'] as String,
        (j['target'] as String?) ?? '',
        (j['target_name'] as String?) ?? '',
        j['item'] as String,
        j['result'] as String,
        (j['amount'] as int?) ?? 0,
        (j['age_ms'] as int?) ?? 0,
      );
}

class MarketState {
  MarketState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.durationMs,
    required this.remainingMs,
    required this.coins,
    required this.points,
    required this.solved,
    required this.wrong,
    required this.effects,
    required this.job,
    required this.lastResult,
    required this.isAdmin,
    required this.tiers,
    required this.shop,
    required this.targets,
    required this.feed,
    required this.myCode,
  });
  final String roundStatus, myCode;
  final bool started, finished, isAdmin;
  final int durationMs, remainingMs, coins, points, solved, wrong;
  final Map<String, int> effects; // effect -> ms left
  final MarketJob? job;
  final Map<String, dynamic>? lastResult;
  final List<MarketTier> tiers;
  final List<MarketItem> shop;
  final List<MarketTarget> targets;
  final List<MarketEvent> feed;

  factory MarketState.fromJson(Map<String, dynamic> j) => MarketState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        durationMs: j['duration_ms'] as int,
        remainingMs: j['remaining_ms'] as int,
        coins: j['coins'] as int,
        points: j['points'] as int,
        solved: j['solved'] as int,
        wrong: j['wrong'] as int,
        effects: (j['effects'] as Map).map((k, v) => MapEntry(k as String, v as int)),
        job: j['job'] == null ? null : MarketJob.fromJson(j['job'] as Map<String, dynamic>),
        lastResult: (j['last_result'] as Map?)?.cast<String, dynamic>(),
        isAdmin: j['is_admin'] as bool,
        tiers: (j['tiers'] as List)
            .map((t) => MarketTier(t['id'] as String, t['name'] as String, t['secs'] as int, t['points'] as int,
                t['coins'] as int))
            .toList(),
        shop: (j['shop'] as List)
            .map((t) => MarketItem(t['id'] as String, t['name'] as String, t['cost'] as int, t['kind'] as String,
                t['secs'] as int, t['desc'] as String, t['left'] as int?))
            .toList(),
        targets: (j['targets'] as List)
            .map((t) => MarketTarget(t['code'] as String, t['team_name'] as String, t['points'] as int,
                t['immune_ms'] as int, t['cooldown_ms'] as int, t['frozen'] as bool, (t['round'] as int?) ?? 0))
            .toList(),
        feed: (j['feed'] as List).map((e) => MarketEvent.fromJson(e as Map<String, dynamic>)).toList(),
        myCode: j['my_code'] as String,
      );
}

class MarketVerdict {
  MarketVerdict(this.correct, this.timeout, this.answer, this.points, this.coins, this.state);
  final bool correct, timeout;
  final String answer;
  final int points, coins;
  final MarketState state;

  factory MarketVerdict.fromJson(Map<String, dynamic> j) => MarketVerdict(
        j['correct'] as bool,
        j['timeout'] as bool,
        j['answer'] as String,
        j['points'] as int,
        j['coins'] as int,
        MarketState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

class MarketBuy {
  MarketBuy(this.result, this.message, this.state);
  final String result, message;
  final MarketState state;

  factory MarketBuy.fromJson(Map<String, dynamic> j) =>
      MarketBuy(j['result'] as String, j['message'] as String, MarketState.fromJson(j['state'] as Map<String, dynamic>));
}

// ------------------------------------------------- Round 8: Ghost Signal
/// One place in the wandering-light seal: a lit cell of the 5x5 grid.
/// Hollow lights (solid = false) are lies.
class GhostLight {
  const GhostLight(this.cell, this.solid);
  final int cell;
  final bool solid;
}

/// The seal a team is working on. Each place has three: the wandering light,
/// the locked word, then the riddle itself.
class GhostClue {
  GhostClue({
    required this.n,
    required this.isGhost,
    required this.seal,
    required this.sealsTotal,
    required this.title,
    required this.cue,
    required this.text,
    required this.grid,
    required this.frames,
    required this.won,
    required this.hints,
    required this.hintsLeft,
    required this.nextHintCost,
    required this.nextHintName,
  });
  final int n;
  final bool isGhost;
  final int seal; // 1..sealsTotal
  final int sealsTotal;
  final String title;
  final String cue;
  final String text; // locked word or riddle, empty for the light
  final String grid; // 25 letters for the light, else empty
  final List<GhostLight> frames;
  final List<String> won; // words of the seals already broken
  final List<({String name, String text})> hints;
  final int hintsLeft;
  final int nextHintCost;
  final String nextHintName;

  bool get isLight => grid.isNotEmpty;
  bool get isRiddle => seal == sealsTotal;

  factory GhostClue.fromJson(Map<String, dynamic> j) => GhostClue(
        n: j['n'] as int,
        isGhost: j['is_ghost'] as bool,
        seal: j['seal'] as int,
        sealsTotal: j['seals_total'] as int,
        title: j['title'] as String,
        cue: j['cue'] as String,
        text: j['text'] as String,
        grid: j['grid'] as String,
        frames: [
          for (final f in (j['frames'] as List).cast<Map<String, dynamic>>())
            GhostLight(f['cell'] as int, f['solid'] as bool)
        ],
        won: (j['won'] as List).cast<String>(),
        hints: [
          for (final h in (j['hints'] as List).cast<Map<String, dynamic>>())
            (name: h['name'] as String, text: h['text'] as String)
        ],
        hintsLeft: j['hints_left'] as int,
        nextHintCost: j['next_hint_cost'] as int,
        nextHintName: j['next_hint_name'] as String,
      );
}

/// The last step: put the 8 words in order. Hints reveal word positions.
class GhostFinal {
  GhostFinal({
    required this.hintsUsed,
    required this.hintsLeft,
    required this.nextHintCost,
    required this.revealed,
    required this.wrong,
  });
  final int hintsUsed;
  final int hintsLeft;
  final int nextHintCost;
  final Map<int, String> revealed; // position (1-based) -> word
  final int wrong;

  factory GhostFinal.fromJson(Map<String, dynamic> j) => GhostFinal(
        hintsUsed: j['hints_used'] as int,
        hintsLeft: j['hints_left'] as int,
        nextHintCost: j['next_hint_cost'] as int,
        revealed: {
          for (final r in (j['revealed'] as List).cast<Map<String, dynamic>>()) r['pos'] as int: r['word'] as String
        },
        wrong: j['wrong'] as int,
      );
}

class GhostState {
  GhostState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.phase,
    required this.step,
    required this.total,
    required this.wordsTotal,
    required this.score,
    required this.bonus,
    required this.penalties,
    required this.maxScore,
    required this.elapsedSeconds,
    required this.jamSeconds,
    required this.isAdmin,
    required this.setNo,
    required this.setsTotal,
    required this.clue,
    required this.fragments,
    required this.fin,
    required this.stepPoints,
    required this.beaconPoints,
    required this.finalPointsMax,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final String phase; // intro | hunt | ghost | final | done
  final int step; // places reached, 0..total
  final int total; // 3 beacons and the Ghost Room
  final int wordsTotal;
  final int score;
  final int bonus;
  final int penalties;
  final int maxScore;
  final int elapsedSeconds;
  final int jamSeconds;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;
  final GhostClue? clue;
  final List<String> fragments; // in the order they were found
  final GhostFinal? fin;
  final List<int> stepPoints;
  final int beaconPoints;
  final int finalPointsMax;

  factory GhostState.fromJson(Map<String, dynamic> j) => GhostState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        phase: j['phase'] as String,
        step: j['step'] as int,
        total: j['total'] as int,
        wordsTotal: j['words_total'] as int,
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        penalties: j['penalties'] as int,
        maxScore: j['max_score'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        jamSeconds: j['jam_seconds'] as int,
        isAdmin: j['is_admin'] as bool,
        setNo: j['set_no'] as int?,
        setsTotal: j['sets_total'] as int,
        clue: j['clue'] == null ? null : GhostClue.fromJson(j['clue'] as Map<String, dynamic>),
        fragments: (j['fragments'] as List).cast<String>(),
        fin: j['final'] == null ? null : GhostFinal.fromJson(j['final'] as Map<String, dynamic>),
        stepPoints: [for (final s in (j['steps'] as List).cast<Map<String, dynamic>>()) s['points'] as int],
        beaconPoints: j['beacon_points'] as int,
        finalPointsMax: j['final_points_max'] as int,
      );
}

/// Reply to a scan, the final answer or an admin skip.
/// result: seal | sealed | found | ghost | weak | decoy | repeat | unknown | done | decoded (final: correct true/false).
class GhostReply {
  GhostReply({required this.result, required this.message, required this.points, required this.state});
  final String result;
  final String message;
  final int points;
  final GhostState state;

  bool get good => const {'found', 'ghost', 'decoded', 'seal'}.contains(result);

  factory GhostReply.fromJson(Map<String, dynamic> j) => GhostReply(
        result: (j['result'] as String?) ?? ((j['correct'] as bool? ?? false) ? 'decoded' : 'garbled'),
        message: j['message'] as String,
        points: (j['points'] as int?) ?? 0,
        state: GhostState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

// ---------------------------------------------------- Round 9: Five Keys
class KeysSeat {
  KeysSeat(this.seat, this.phone, this.key, this.joined, this.online, this.role);
  final int seat;
  final int phone;
  final String key;
  final bool joined;
  final bool online;
  final String? role;
}

class KeysStage {
  KeysStage(this.k, this.name, this.status, this.points);
  final int k;
  final String name;
  final String status;
  final int points;
}

class KeysState {
  KeysState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.stage,
    required this.stageName,
    required this.stages,
    required this.keys,
    required this.score,
    required this.bonus,
    required this.maxScore,
    required this.seats,
    required this.allJoined,
    required this.cards,
    required this.laptopRole,
    required this.hint,
    required this.hintCost,
    required this.lockSeconds,
    required this.elapsedSeconds,
    required this.isAdmin,
    required this.setNo,
    required this.setsTotal,
    required this.last,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int stage;
  final String stageName;
  final List<KeysStage> stages;
  final int keys;
  final int score;
  final int bonus;
  final int maxScore;
  final List<KeysSeat> seats;
  final bool allJoined;
  /// The laptop's card (the input) for the current stage; the admin also gets every phone's card.
  final List<Map<String, dynamic>> cards;
  final String? laptopRole;
  final String? hint;
  final int hintCost;
  final int lockSeconds;
  final int elapsedSeconds;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;
  final Map<String, dynamic>? last;

  factory KeysState.fromJson(Map<String, dynamic> j) => KeysState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        stage: j['stage'] as int,
        stageName: (j['stage_name'] ?? '') as String,
        stages: (j['stages'] as List)
            .map((e) => KeysStage(e['k'] as int, e['name'] as String, e['status'] as String, e['points'] as int))
            .toList(),
        keys: j['keys'] as int,
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        maxScore: j['max_score'] as int,
        seats: (j['seats'] as List)
            .map((e) => KeysSeat(e['seat'] as int, e['phone'] as int, e['key'] as String, e['joined'] as bool,
                e['online'] as bool, e['role'] as String?))
            .toList(),
        allJoined: j['all_joined'] as bool,
        cards: (j['cards'] as List).cast<Map<String, dynamic>>(),
        laptopRole: j['laptop_role'] as String?,
        hint: j['hint'] as String?,
        hintCost: j['hint_cost'] as int,
        lockSeconds: j['lock_seconds'] as int,
        elapsedSeconds: j['elapsed_seconds'] as int,
        isAdmin: j['is_admin'] as bool,
        setNo: j['set_no'] as int?,
        setsTotal: j['sets_total'] as int,
        last: j['last'] as Map<String, dynamic>?,
      );
}

class KeysReply {
  KeysReply({required this.ok, required this.message, required this.points, required this.state});
  final bool ok;
  final String message;
  final int points;
  final KeysState state;

  factory KeysReply.fromJson(Map<String, dynamic> j) => KeysReply(
        ok: j['correct'] as bool,
        message: j['message'] as String,
        points: j['points'] as int,
        state: KeysState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

// --------------------------------------------------- Round 10: The Guardian
class GuardInfo {
  GuardInfo(this.k, this.name, this.title, this.rule, this.status, this.points, this.msgs, this.worth);
  final int k;
  final String name;
  final String title;
  final String rule;
  final String status; // solved | current | locked
  final int points;
  final int msgs;
  final int worth;
}

class GuardLine {
  GuardLine(this.role, this.text, this.flag);
  final String role; // you | guard | system
  final String text;
  final String flag; // '' | backup | filter | checker
}

class GuardState {
  GuardState({
    required this.roundStatus,
    required this.started,
    required this.finished,
    required this.guard,
    required this.guards,
    required this.chat,
    required this.msgs,
    required this.maxMsgs,
    required this.freeMsgs,
    required this.msgCost,
    required this.maxChars,
    required this.score,
    required this.bonus,
    required this.maxScore,
    required this.keysTotal,
    required this.keysLeft,
    required this.hint,
    required this.hintCost,
    required this.wrongPenalty,
    required this.lockSeconds,
    required this.busy,
    required this.elapsedSeconds,
    required this.isAdmin,
    required this.setNo,
    required this.setsTotal,
    required this.aiLive,
    required this.last,
  });
  final String roundStatus;
  final bool started;
  final bool finished;
  final int guard; // 1..5, 6 once finished
  final List<GuardInfo> guards;
  final List<GuardLine> chat;
  final int msgs;
  final int maxMsgs;
  final int freeMsgs;
  final int msgCost;
  final int maxChars;
  final int score;
  final int bonus;
  final int maxScore;
  final int keysTotal;
  final int keysLeft;
  final String? hint;
  final int hintCost;
  final int wrongPenalty;
  final int lockSeconds;
  final bool busy;
  final int elapsedSeconds;
  final bool isAdmin;
  final int? setNo;
  final int setsTotal;
  final bool aiLive;
  final Map<String, dynamic>? last;

  GuardInfo? get current => guard >= 1 && guard <= guards.length ? guards[guard - 1] : null;

  factory GuardState.fromJson(Map<String, dynamic> j) => GuardState(
        roundStatus: j['round_status'] as String,
        started: j['started'] as bool,
        finished: j['finished'] as bool,
        guard: j['guard'] as int,
        guards: (j['guards'] as List)
            .map((e) => GuardInfo(e['k'] as int, e['name'] as String, e['title'] as String, e['rule'] as String,
                e['status'] as String, e['points'] as int, e['msgs'] as int, e['worth'] as int))
            .toList(),
        chat: (j['chat'] as List)
            .map((e) => GuardLine(e['role'] as String, e['text'] as String, (e['flag'] ?? '') as String))
            .toList(),
        msgs: j['msgs'] as int,
        maxMsgs: j['max_msgs'] as int,
        freeMsgs: j['free_msgs'] as int,
        msgCost: j['msg_cost'] as int,
        maxChars: j['max_chars'] as int,
        score: j['score'] as int,
        bonus: j['bonus'] as int,
        maxScore: j['max_score'] as int,
        keysTotal: j['keys_total'] as int,
        keysLeft: j['keys_left'] as int,
        hint: j['hint'] as String?,
        hintCost: j['hint_cost'] as int,
        wrongPenalty: j['wrong_penalty'] as int,
        lockSeconds: j['lock_seconds'] as int,
        busy: j['busy'] as bool,
        elapsedSeconds: j['elapsed_seconds'] as int,
        isAdmin: j['is_admin'] as bool,
        setNo: j['set_no'] as int?,
        setsTotal: j['sets_total'] as int,
        aiLive: j['ai_live'] as bool,
        last: j['last'] as Map<String, dynamic>?,
      );
}

class GuardReply {
  GuardReply({required this.ok, required this.message, required this.points, required this.state});
  final bool ok;
  final String message;
  final int points;
  final GuardState state;

  factory GuardReply.fromJson(Map<String, dynamic> j) => GuardReply(
        ok: j['correct'] as bool,
        message: j['message'] as String,
        points: j['points'] as int,
        state: GuardState.fromJson(j['state'] as Map<String, dynamic>),
      );
}

/// One vault opened in Round 10, for the TV ticker.
class GuardBreach {
  GuardBreach(this.team, this.guard, this.name, this.msgs, this.at);
  final String team;
  final int guard;
  final String name;
  final int msgs;
  final String at;

  String get id => '$team|$guard';

  factory GuardBreach.fromJson(Map<String, dynamic> j) => GuardBreach(
      j['team'] as String, j['guard'] as int, j['name'] as String, j['msgs'] as int, (j['at'] ?? '') as String);
}
