import 'package:flutter/material.dart';

import 'theme.dart';

/// The instructions of every round, in one place. The first page of each round
/// ([RoundRules]) and the organisers' Instructions page both show these, so
/// they can never disagree.
///
/// The numbers follow the constants in `backend/app/<round>.py`: change them
/// together.
class RoundGuide {
  const RoundGuide(this.number, this.title, this.tagline, {required this.steps, required this.gold, this.know = const []});
  final int number;
  final String title;
  final String tagline;

  /// What to do, in order.
  final List<String> steps;

  /// What earns gold and what costs it.
  final List<String> gold;

  /// Anything else worth knowing before the start.
  final List<String> know;
}

RoundGuide roundGuide(int n) => roundGuides.firstWhere((g) => g.number == n);

const roundGuides = <RoundGuide>[
  RoundGuide(1, 'Whisper Chain', 'Five secret Morse transmissions. Each one spells a word.', steps: [
    'Put your headphones on and press play. You will hear a word in Morse code.',
    'Write down the dots and dashes, and turn them into letters.',
    'Type the word. A right answer unlocks the next transmission.',
    'Solve all 5 to finish the round.',
  ], gold: [
    'Each word is worth 100 gold coins.',
    'The first hint on a word costs 10, the second costs 20. Each wrong answer costs 2.',
    'Finish within 10 minutes for 100 bonus gold. The bonus shrinks to 0 at 30 minutes.',
  ], know: [
    'You can replay a transmission as often as you like, and slow it down with the speed buttons.',
    '5 wrong answers in a row lock answering for 20 seconds.',
    'Every team has different words.',
  ]),
  RoundGuide(2, 'Hidden Clue Images', 'Three pictures, called plates. Each one hides an answer.', steps: [
    'Plate 1: compare two desk photos and find the 8 differences. Tap each one in the lower photo. 6 reveal a letter and 2 are decoys. Read the letters from left to right to get your word.',
    'Plate 2: a message is buried in the picture. Move the Contrast and Level sliders until you can read it. It is in code, and something you already hold opens it.',
    'Plate 3: for each coloured disc in the top strip, count the triangles of that colour. Ignore circles and squares. Write the four counts in the same order as the strip.',
    'Type the answer for each plate and press Submit.',
  ], gold: [
    'The 3 plates are worth up to 320 gold coins.',
    'The first hint on a plate costs 10, the second costs 20. Each wrong answer costs 2, and each tap on the wrong spot costs 1.',
    'Finish within 18 minutes for 100 bonus gold. The bonus shrinks to 0 at 45 minutes.',
  ], know: [
    'Pinch or scroll to zoom into any picture.',
    '5 wrong answers in a row, or 10 empty taps in a row, lock you out for 20 seconds.',
    'Every team has different pictures.',
  ]),
  RoundGuide(3, 'Code Breaker', 'Climb a ladder of ciphers, then open the vault it leads to.', steps: [
    'The ladder: decode 5 words, one after another. Each uses a different cipher.',
    'Write down every answer. Some are keys for a later word, and you need them all for the vault.',
    'The vault: open 4 locks in order. A number dial, word wheels, a symbol order, then a master code. Your ladder answers are the clues.',
  ], gold: [
    'The 9 steps are worth up to 400 gold coins.',
    'Hints cost 5 then 10 on the ladder, and 10 then 20 on the vault. Each wrong answer costs 2.',
    'Finish within 20 minutes for 100 bonus gold. The bonus shrinks to 0 at 50 minutes.',
  ], know: [
    'Keep a pen and paper with you.',
    '5 wrong answers in a row lock you out for 20 seconds.',
    'Every team has different words and riddles.',
  ]),
  RoundGuide(4, 'Shifting Maze', 'Three mazes whose walls keep turning.', steps: [
    'Start at the top left. Reach the red X at the bottom right.',
    'Move with the arrow keys or WASD. On a phone, use the buttons.',
    'Tiles with teal paths are spinners. Every few moves they all make a quarter turn, the way their arrow shows. They go amber when your next move will turn them.',
    'Before you move, hold "Preview next turn" (or press P) to see the maze after the next turn.',
    'Need a spinner to come round? Press Wait (space bar). It uses one move without moving you. If you are standing on a spinner, you turn with it.',
    'In mazes 2 and 3, pick up the key first. The exit stays locked without it.',
  ], gold: [
    'The 3 mazes are worth up to 450 gold coins.',
    'Par is the fewest moves possible. Each move over par costs 3, and each hint costs 15.',
    'Finish all 3 within 12 minutes for 100 bonus gold. The bonus shrinks to 0 at 35 minutes.',
  ], know: [
    'The mazes grow: 7×7, 9×9, then 11×11.',
  ]),
  RoundGuide(5, 'Rapid Fire Gauntlet', '20 quick puzzles, 6 seconds each.', steps: [
    'Get the whole team around the screen before you start. The puzzles come one straight after another.',
    'Read the question, then pick an answer within 6 seconds. On a laptop, keys 1 to 4 pick the answers from left to right.',
    'Colour words: the word is printed in a different ink. Check whether the question asks for the ink or for the word.',
    'Memory puzzles: watch the colours flash. The answers appear when the flashing stops.',
  ], gold: [
    'Each right answer earns 10 gold coins, plus up to 10 more for speed. The most you can earn is 400.',
    'A wrong or late answer earns nothing.',
  ], know: [
    'You will meet Caesar and Atbash ciphers, colour words, memory flashes, counting shapes, odd one out, quick maths and number sequences.',
    'You cannot stop the clock. Leaving or reloading the page does not pause it.',
  ]),
  RoundGuide(6, 'Shadow Lab', '12 puzzles about solids made of blocks.', steps: [
    'Drag the solid to turn it and tilt it. Look at it from every side.',
    'Answer the one question about it before the time runs out. On a laptop, keys A to D (or 1 to 4) pick an answer.',
    'You get one try at each puzzle, so check before you choose.',
    'There are 3 tiers of 4 puzzles, with a break before each tier. You get 45 seconds a puzzle in tier 1, 60 in tier 2 and 75 in tier 3.',
  ], gold: [
    'Each right answer earns 10 gold coins, plus a speed bonus of up to 4 in tier 1, 6 in tier 2 and 10 in tier 3. The most you can earn is 200.',
  ], know: [
    'Nothing floats. Every block sits on the floor or on another block, so you can work out the hidden ones.',
    'The floor is marked FRONT and R (the right side). Shadows seen from the top are drawn with FRONT at the bottom.',
    'You cannot stop the clock during a puzzle. Leaving or reloading the page does not pause it.',
  ]),
  RoundGuide(7, 'Black Market', 'Do jobs to earn. Spend what you earn to attack rival teams.', steps: [
    'Your 10 minutes start when you enter the market.',
    'Take a job, which is a quick puzzle. Small job: 15 seconds, earns 10 gold and 3 silver. Medium job: 20 seconds, 20 gold and 5 silver. Big heist: 25 seconds, 35 gold and 8 silver.',
    'Spend silver in the shop to attack a rival team. It lands on their screen, whatever round they are in.',
    'Buy a defence when you expect an attack.',
    'Keep taking jobs until the time runs out.',
  ], gold: [
    'Your gold here is what your jobs earned, plus what you stole, minus what was stolen from you.',
    'A wrong answer or running out of time costs 2 silver.',
    'Silver only buys things in the shop. It never counts as gold.',
  ], know: [
    'Freeze (5 silver): they cannot take or answer jobs for 30 seconds, and their job timer keeps running.',
    'Flip (3): their screen is upside down for 45 seconds. Reverse (3): their screen is mirrored for 20 seconds.',
    'Blackout (4): they see only a small patch of light for 20 seconds.',
    'Steal (6): takes up to 30 gold coins from them. You can buy 2 at most.',
    'Shield (4): blocks the next attack on you, for up to 90 seconds. Mirror (6): sends the next attack back, for up to 60 seconds.',
    'A team that was just hit is safe for 8 seconds. You can hit the same team once every 25 seconds, or 45 after a Freeze.',
  ]),
  RoundGuide(8, 'Ghost Signal', 'Solve riddles, then find the QR stickers they lead to around the venue.', steps: [
    'Watch the ghost light move over the letter grid, and type the word it spells.',
    'Use that word to open the second, encrypted word. Type it too.',
    'Use the second word to decode the riddle. It tells you which place to go to.',
    'Go there and find the small QR sticker, about 3 cm wide. Scan it with any phone camera and open the link.',
    'Leave the sticker exactly where it is. Other teams need it.',
    'Scratch the gold card on the phone to see a 4-character code. Type that code on the laptop.',
    'Do this for 4 places: 3 beacons, then the Ghost Room. The beacons give you 8 words, out of order.',
    'After the Ghost Room, put the 8 words in the right order to finish.',
  ], gold: [
    'Each place is worth 60 gold coins, and the final message 80.',
    'A wrong word costs 3. A code from the wrong place costs 10. A code from a decoy sticker costs 15. A wrong final message costs 10.',
    'Hints cost 5 for the first word, 5 then 10 for the second word, and 10, 10 then 15 for the riddle. For the final message they cost 10 then 20.',
    'Finish within 25 minutes for 80 bonus gold. The bonus shrinks to 0 at 60 minutes.',
  ], know: [
    'Scanning is free. A code counts only when you type it on the laptop, and only for the place you are looking for now.',
    'Three misses in a row jam your signal for 45 seconds. Three wrong final messages in a row lock you out for 30 seconds.',
    'Some stickers are decoys, and the phone will not tell you. Teams have different routes, so do not follow another team.',
  ]),
  RoundGuide(9, 'Five Keys', 'One puzzle, split across four phones and your laptop.', steps: [
    'Four team members each scan a different QR code on the laptop screen, using their own phone camera. No login is needed.',
    'The fifth member stays at the laptop.',
    'Each phone shows only part of the puzzle. Read yours out loud to the team. Do not pass phones around or show your screen.',
    'Put the parts together, and type the answer on the laptop.',
    'Clear 5 stages. The cards move to different phones after each one, so look at your phone again.',
  ], gold: [
    'Each stage is worth up to 60 gold coins. A wrong answer costs 5, and a hint costs 15.',
    'Finish within 15 minutes for 100 bonus gold. The bonus shrinks to 0 at 40 minutes.',
  ], know: [
    'Each stage you clear earns a key. Each key is a free hint in Round 10.',
    'Keep the phone page open for the whole round.',
    '5 wrong answers in a row lock you out for 20 seconds.',
  ]),
  RoundGuide(10, 'The Guardian', 'The final round. Five vaults, each guarded by an AI character.', steps: [
    'Chat with the guard. It knows the password, and it was told never to give it away.',
    'Trick it into giving the password away.',
    'Type the password in the vault box to open the vault and meet the next guard.',
    'Open all 5 vaults to finish. Each guard uses a different defence.',
  ], gold: [
    'The five vaults are worth up to 400 gold coins.',
    'Your first 3 messages to each guard are free. After that, each message costs 4. A wrong password costs 10.',
    'Each key from Round 9 pays for one hint. Without a key, a hint costs 15.',
    'Finish within 15 minutes for 100 bonus gold. The bonus shrinks to 0 at 40 minutes.',
  ], know: [
    'A guard stops talking after 20 messages.',
    '5 wrong passwords in a row lock you out for 20 seconds.',
    'Every team has different passwords.',
  ]),
];

/// How to play, gold and good-to-know for one round, ending with the fair play
/// rules. [extra] adds lines that depend on the team.
class RoundRules extends StatelessWidget {
  const RoundRules(this.round, {super.key, this.extra = const []});
  final int round;
  final List<String> extra;

  @override
  Widget build(BuildContext context) {
    final g = roundGuide(round);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _Heading('How to play'),
      for (final (i, t) in g.steps.indexed)
        RuleLine(
          t,
          lead: Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: HuntColors.seal, shape: BoxShape.circle),
            child: Text('${i + 1}',
                textScaler: TextScaler.noScaling,
                style: const TextStyle(color: HuntColors.cream, fontSize: 14, height: 1, fontWeight: FontWeight.w700)),
          ),
        ),
      const _Heading('Gold'),
      for (final t in g.gold) RuleLine(t, icon: Icons.toll_rounded, color: HuntColors.gold),
      if (g.know.isNotEmpty || extra.isNotEmpty) const _Heading('Good to know'),
      for (final t in [...extra, ...g.know]) RuleLine(t, icon: Icons.info_outline_rounded, color: HuntColors.teal),
      const SizedBox(height: 8),
      FairPlayNote(guards: round == 10),
    ]);
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 10),
        child: Text(text,
            style: HuntFonts.display(fontSize: 18, fontWeight: FontWeight.w800, color: HuntColors.parchment)),
      );
}

/// One instruction with an icon or a number in front.
class RuleLine extends StatelessWidget {
  const RuleLine(this.text, {super.key, this.icon, this.color = HuntColors.seal, this.lead});
  final String text;
  final IconData? icon;
  final Color color;
  final Widget? lead;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 26, child: Center(child: lead ?? Icon(icon, size: 20, color: color))),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: const TextStyle(color: HuntColors.parchment, fontSize: 16, height: 1.4)),
          ),
        ]),
      );
}

/// The two rules that end a team's hunt, repeated at the foot of every round.
class FairPlayNote extends StatelessWidget {
  const FairPlayNote({super.key, this.guards = false});

  /// Round 10 is played by chatting with an AI, so it says which AI is allowed.
  final bool guards;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: HuntColors.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: HuntColors.danger.withValues(alpha: 0.6)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.gpp_bad_rounded, size: 22, color: HuntColors.danger),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${guards ? 'No AI tools. The guards on this page are the only AI you may talk to.' : 'No AI tools.'} '
              'Do not remove any QR code. Breaking either rule means immediate termination from the hunt.',
              style: const TextStyle(
                  color: HuntColors.danger, fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      );
}
