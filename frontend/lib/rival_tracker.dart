import 'rival_news.dart';

/// Turns successive [RivalNews] polls into the banners that still need showing.
class RivalTracker {
  static const _quietRounds = {1, 5, 6, 7}; // 1 is audio, 5-7 are timed

  String? _code;
  Set<String>? _keys;
  Map<String, int> _before = const {}; // ranks at the last fresh finish

  void reset() {
    _code = null;
    _keys = null;
    _before = const {};
  }

  List<RivalBanner> take(RivalNews news) {
    final known = _keys;
    final sameTeam = _code == news.myCode;
    _code = news.myCode;
    _keys = {for (final f in news.finishes) f.key};
    if (known == null || !sameTeam) {
      _before = Map.of(news.ranks);
      return [];
    }
    final fresh = [for (final f in news.finishes) if (!known.contains(f.key)) f];
    if (fresh.isEmpty) return [];

    final me = news.myCode;
    final myRank = news.ranks[me];
    final quiet = _quietRounds.contains(news.myRound);
    // A team that is done hears no more about the others: the outcome is for the TV.
    final iAmDone = news.finishes.any((f) => f.code == me && f.huntDone);
    final rivals = [for (final f in fresh) if (f.code != me && !iAmDone) f];

    // Only a rival's latest fresh finish carries the "passed you" news.
    final latest = {for (final f in rivals) f.code: f};
    bool overtook(RivalFinish f) {
      final wasMine = _before[me], was = _before[f.code], now = news.ranks[f.code];
      if (wasMine == null || was == null || now == null || myRank == null) return false;
      return identical(latest[f.code], f) && was >= wasMine && now < myRank;
    }

    final byRound = <int, List<RivalFinish>>{};
    for (final f in rivals) {
      (byRound[f.round] ??= []).add(f);
    }
    bool mergeable(List<RivalFinish> group) =>
        group.length >= 2 && !group.any((f) => f.reachedFinal || f.huntDone || f.place == 1 || overtook(f));

    // Several at once were never played: the organisers moved this test team on.
    final mine = [for (final f in fresh) if (f.code == me) f];
    final out = <RivalBanner>[if (mine.length == 1) _mine(mine.single, quiet)];
    for (final f in rivals) {
      final group = byRound[f.round]!;
      if (!mergeable(group)) {
        out.add(_rival(f, news.myRound, overtook(f) ? myRank : null, quiet));
      } else if (identical(group.first, f)) {
        out.add(_merged(group, news.myRound, quiet));
      }
    }
    _before = Map.of(news.ranks);
    return out;
  }

  RivalBanner _mine(RivalFinish f, bool quiet) {
    final line = f.huntDone
        ? 'You finished every round.'
        : f.place == 1
            ? "You're the first team to clear it!"
            : '${_ordinal(f.place)} team to clear it.';
    return RivalBanner(
        tone: RivalTone.mine, title: f.huntDone ? 'Hunt complete!' : 'Round ${f.round} done!', line: line, quiet: quiet);
  }

  /// [passedTo] is my new place when this finish overtook me, otherwise null.
  RivalBanner _rival(RivalFinish f, int? myRound, int? passedTo, bool quiet) {
    RivalBanner banner(RivalTone tone, String title, String line) =>
        RivalBanner(tone: tone, title: title, line: line, quiet: quiet);
    final x = f.name, n = f.round;
    if (f.huntDone) {
      return banner(RivalTone.finale, '$x finished the hunt!', 'Every round cleared. Can you catch them?');
    }
    if (f.reachedFinal) {
      return banner(RivalTone.finale, '$x reached the final round!', 'They are facing The Guardian now.');
    }
    if (f.place == 1) {
      final passed = passedTo == null ? '' : " You're now #$passedTo.";
      return banner(RivalTone.first, 'FIRST! $x', 'First team to clear Round $n.$passed');
    }
    if (passedTo != null) {
      return banner(RivalTone.overtaken, '$x passed you!', "They cleared Round $n. You're now #$passedTo.");
    }
    if (myRound == n) return banner(RivalTone.rival, '$x escaped Round $n!', "You're still inside. Hurry!");
    return banner(RivalTone.rival, '$x cleared Round $n', 'Team number ${f.place} to do it.');
  }

  RivalBanner _merged(List<RivalFinish> group, int? myRound, bool quiet) {
    final names = [for (final f in group) f.name];
    final list = names.length == 2
        ? '${names[0]} and ${names[1]}'
        : '${names[0]}, ${names[1]} and ${names.length - 2} more';
    final n = group.first.round;
    return RivalBanner(
        tone: RivalTone.rival,
        title: '${group.length} teams cleared Round $n',
        line: myRound == n ? "$list. You're still inside!" : '$list.',
        quiet: quiet);
  }

  static String _ordinal(int n) {
    final suffix = (n % 100 >= 11 && n % 100 <= 13) ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th';
    return '$n$suffix';
  }
}
