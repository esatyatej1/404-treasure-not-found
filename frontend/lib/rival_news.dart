import 'final_call.dart';

/// What the server says about rivals finishing rounds (GET /api/rivals).
class RivalFinish {
  const RivalFinish({
    required this.code,
    required this.name,
    required this.round,
    required this.place,
    required this.at,
    this.reachedFinal = false,
    this.huntDone = false,
  });

  final String code, name;
  final int round;
  final int place; // 1 = first team to clear this round
  final String at; // finish time, ISO
  final bool reachedFinal; // this finish opened the last round for them
  final bool huntDone; // this was the last round

  String get key => '$code/$round/$at';

  factory RivalFinish.fromJson(Map<String, dynamic> j) => RivalFinish(
        code: j['code'] as String,
        name: j['name'] as String,
        round: j['round'] as int,
        place: j['place'] as int,
        at: (j['at'] as String?) ?? '',
        reachedFinal: (j['reached_final'] as bool?) ?? false,
        huntDone: (j['hunt_done'] as bool?) ?? false,
      );
}

class RivalNews {
  const RivalNews({required this.myCode, this.myRound, this.ranks = const {}, this.finishes = const [], this.finalCall});

  final String myCode;
  final int? myRound; // the round this team is playing right now
  final Map<String, int> ranks; // team code -> place on the leaderboard
  final List<RivalFinish> finishes; // every finish so far, oldest first
  final FinalCall? finalCall; // the countdown after the first team is done

  factory RivalNews.fromJson(Map<String, dynamic> j) => RivalNews(
        myCode: j['my_code'] as String,
        myRound: j['my_round'] as int?,
        ranks: (j['ranks'] as Map<String, dynamic>).map((k, v) => MapEntry(k, v as int)),
        finishes: [for (final f in j['finishes'] as List) RivalFinish.fromJson(f as Map<String, dynamic>)],
        finalCall: FinalCall.fromJson(j['final_call'] as Map<String, dynamic>?),
      );
}

enum RivalTone { rival, overtaken, first, mine, finale }

/// One banner, ready to show.
class RivalBanner {
  const RivalBanner({required this.tone, required this.title, required this.line, this.quiet = false});

  final RivalTone tone;
  final String title; // short, big
  final String line; // one sentence
  final bool quiet; // timed or audio round: thin strip, no sound, no shake
}
