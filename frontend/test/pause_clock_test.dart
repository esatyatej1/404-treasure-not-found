import 'package:flutter_test/flutter_test.dart';
import 'package:cipher_hunt/pause.dart';

void main() {
  setUp(HuntPause.reset);

  test('the clock takes back what ran on before the pause was noticed, and waits out the restart', () async {
    HuntPause.apply(const Broadcast());
    final before = HuntPause.now();
    // Noticed 2 s late: the clock goes back to when the server stopped.
    HuntPause.apply(const Broadcast(id: 1, paused: true, kind: 'pause', pausedMs: 2000, totalPausedMs: 2000));
    final frozen = HuntPause.now();
    expect(before.difference(frozen).inMilliseconds, closeTo(2000, 100));
    // Resumed: the server counts 400 ms more, in which nothing moves.
    HuntPause.apply(const Broadcast(id: 2, totalPausedMs: 2400));
    expect(HuntPause.now(), frozen);
    // A second pause within that moment starts from the same instant.
    HuntPause.apply(const Broadcast(id: 3, paused: true, kind: 'pause', totalPausedMs: 2400));
    expect(HuntPause.now(), frozen);
    HuntPause.apply(const Broadcast(id: 4, totalPausedMs: 2400));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(HuntPause.now().difference(frozen).inMilliseconds, inInclusiveRange(350, 700));
  });
}
