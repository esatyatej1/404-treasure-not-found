import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Thin wrapper over an HTML <audio> element.
class HuntAudio {
  final web.HTMLAudioElement _a = web.HTMLAudioElement()..preload = 'auto';
  double _speed = 1;
  bool _failed = false;

  bool get supported => true;
  bool get failed => _failed;

  void load(String url) {
    _failed = false;
    _a.pause();
    _a.src = url;
    _a.defaultPlaybackRate = _speed;
    _a.load();
    _a.playbackRate = _speed;
  }

  Future<void> play() async {
    try {
      await _a.play().toDart;
      _failed = false;
    } catch (_) {
      _failed = true;
    }
  }

  void pause() => _a.pause();

  void seek(double seconds) => _a.currentTime = seconds;

  set speed(double v) {
    _speed = v;
    _a.defaultPlaybackRate = v;
    _a.playbackRate = v;
  }

  double get position => _a.currentTime;

  double get duration {
    final d = _a.duration;
    return d.isNaN || d.isInfinite ? 0 : d;
  }

  bool get playing => !_a.paused && !_a.ended;

  void dispose() {
    _a.pause();
    _a.removeAttribute('src');
    _a.load();
  }
}
