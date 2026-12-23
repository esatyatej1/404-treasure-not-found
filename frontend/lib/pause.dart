import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';

/// What the organisers are telling everyone right now. An announcement always
/// pauses the game too; both last until the organisers resume.
class Broadcast {
  const Broadcast({
    this.id = 0,
    this.paused = false,
    this.kind = '',
    this.title = '',
    this.message = '',
    this.pausedMs = 0,
    this.totalPausedMs = 0,
  });

  final int id; // goes up with every new pause or announcement
  final bool paused;
  final String kind; // pause | announcement | '' (running)
  final String title;
  final String message;
  final int pausedMs; // how long the current pause has lasted
  final int totalPausedMs; // all pauses so far, this one included

  bool get isAnnouncement => paused && kind == 'announcement';

  factory Broadcast.fromJson(Map<String, dynamic> j) => Broadcast(
        id: (j['id'] as int?) ?? 0,
        paused: (j['paused'] as bool?) ?? false,
        kind: (j['kind'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        message: (j['message'] as String?) ?? '',
        pausedMs: (j['paused_ms'] as int?) ?? 0,
        totalPausedMs: (j['total_paused_ms'] as int?) ?? 0,
      );
}

/// The one place the app knows whether the game is paused. `PauseLayer` (around
/// the whole app) polls [refresh]; screens read [state] and use [now] for every
/// countdown, so their clocks stand still together with the server's.
class HuntPause {
  HuntPause._();

  static final state = ValueNotifier<Broadcast>(const Broadcast());
  static bool get paused => state.value.paused;

  static int? _base; // total paused time when this page opened
  static int _lastTotal = 0;
  static Duration _offset = Duration.zero;
  static DateTime? _frozen;
  static DateTime? _floor; // where the clock last stood still

  /// Game time on this device: stands still while the game is paused, and for
  /// the moment after a resume that the server gives every screen to come back
  /// (it counts that moment in totalPausedMs at once, so the clock waits here).
  static DateTime now() => _frozen ?? _running();

  static DateTime _running() {
    final t = DateTime.now().subtract(_offset);
    final f = _floor;
    return f != null && t.isBefore(f) ? f : t;
  }

  /// Takes in what the server said (also used for admin replies and tests).
  static void apply(Broadcast b) {
    if (_base == null || b.totalPausedMs < _lastTotal) {
      _base = b.totalPausedMs - _offset.inMilliseconds;
    }
    _lastTotal = b.totalPausedMs;
    _offset = Duration(milliseconds: b.totalPausedMs - _base!);
    // Keep the first frozen instant, so network jitter can't move the clock.
    if (b.paused) {
      _frozen ??= _running();
    } else if (_frozen != null) {
      _floor = _frozen;
      _frozen = null;
    }
    final old = state.value;
    if (old.id != b.id || old.paused != b.paused || old.kind != b.kind || old.title != b.title || old.message != b.message) {
      state.value = b;
    }
  }

  /// Asks the server. Offline or an old server: keep what we know.
  static Future<void> refresh(HuntApi api) async {
    try {
      apply(await api.broadcast());
    } catch (_) {}
  }

  /// Completes once the game is running (at once if it already is).
  static Future<void> whenRunning() {
    if (!paused) return Future.value();
    final done = Completer<void>();
    void check() {
      if (paused || done.isCompleted) return;
      state.removeListener(check);
      done.complete();
    }

    state.addListener(check);
    return done.future;
  }

  @visibleForTesting
  static void reset() {
    _base = null;
    _lastTotal = 0;
    _offset = Duration.zero;
    _frozen = null;
    _floor = null;
    state.value = const Broadcast();
  }
}
