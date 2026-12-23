import 'package:cipher_hunt/api.dart';

const _names = [
  'Whisper Chain', 'Hidden Clue Images', 'Code Breaker', 'Shifting Maze', 'Rapid Fire Gauntlet',
  'Shadow Lab', 'Black Market', 'Ghost Signal', 'Five Keys', 'The Guardian', //
];
const _steps = [5, 3, 4, 3, 10, 12, 10, 9, 5, 5];

class FakeTeam {
  FakeTeam(this.name, this.gold, [this.done = 0, this.bank = 0, this.seconds = 0]);
  final String name;
  final List<int> gold; // one entry per finished round
  int done; // steps finished in the round being played
  int bank; // gold so far in that round
  int seconds;
  int get total => gold.fold(bank, (a, b) => a + b);
  bool get finished => gold.length == _names.length;

  void step({int gold = 40, bool finish = false}) {
    if (finished) return;
    done++;
    bank += gold;
    if (finish || done >= _steps[this.gold.length]) {
      this.gold.add(bank);
      done = bank = 0;
    }
  }
}

List<FakeTeam> sampleTeams() => [
      FakeTeam('Pixel Pirates', [592, 416, 498, 530, 254, 142, 450, 380, 372, 456], 0, 0, 9017),
      FakeTeam('Code Crusaders', [580, 405, 489, 532, 260, 151, 545, 393], 3, 175, 8175),
      FakeTeam('Test Team 1', [598, 414, 500, 395, 146, 87], 4, 980, 1944),
      FakeTeam('Clue Hunters', [540, 400, 453, 532, 165, 113, 410], 4, 115, 7257),
      FakeTeam('Map Mavericks', [570, 393, 474, 537, 200], 7, 70, 5196),
      FakeTeam('Lost Compass', [547, 369, 453], 1, 64, 4211),
      FakeTeam('Treasure Titans', [565], 1, 120, 1332),
      FakeTeam('Test Team 2', []),
      FakeTeam('Test Team 3', []),
      FakeTeam('Test Team 4', []),
    ];

/// A hunt server that lives in memory, for board tests and the board demo.
class FakeApi extends HuntApi {
  FakeApi(this.crew);
  final List<FakeTeam> crew;

  @override
  Future<Dashboard> dashboard() async {
    final sorted = [...crew]..sort((a, b) =>
        a.finished != b.finished ? (a.finished ? -1 : 1) : b.total.compareTo(a.total));
    final far = crew.fold(0, (a, t) => t.gold.length > a ? t.gold.length : a);
    return Dashboard([
      for (var i = 0; i < _names.length; i++)
        RoundInfo(i + 1, _names[i], '', i == 0 || i == 7 ? 'live' : 'upcoming', revealed: i <= far),
    ], [
      for (final (i, t) in sorted.indexed)
        TeamStanding(
          code: t.name,
          teamName: t.name,
          leader: '',
          size: 5,
          completed: t.gold.length,
          totalScore: t.total,
          rank: i > 0 && sorted[i - 1].total == t.total ? sorted.indexWhere((x) => x.total == t.total) + 1 : i + 1,
          finished: t.finished,
          clock: GameClock(started: t.seconds > 0, running: !t.finished, seconds: t.seconds),
          rounds: [
            for (var r = 0; r < _names.length; r++)
              r < t.gold.length
                  ? RoundProgress(r + 1, 'completed', t.gold[r], access: 'done')
                  : r == t.gold.length && t.seconds > 0
                      ? RoundProgress(r + 1, 'in_progress', t.bank,
                          done: t.done, total: _steps[r], access: 'playing', setNo: 1 + i % 9)
                      : RoundProgress(r + 1, 'pending', 0),
          ],
        ),
    ], 10, hunt: GameClock());
  }
}
