import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'audio_player.dart';
import 'rival_news.dart';
import 'store.dart';

/// Short synthesised stings for the rival banners.
class RivalSound {
  static const _key = 'hunt_rival_muted';
  static const rate = 11025;

  static bool? _muted;
  static HuntAudio? _audio;
  static final Map<RivalTone, String> _uris = {};

  static bool get muted => _muted ??= storeGet(_key) == '1';

  static set muted(bool value) {
    _muted = value;
    storeSet(_key, value ? '1' : '0');
  }

  static void play(RivalTone tone) {
    try {
      if (muted) return;
      final audio = _audio ??= HuntAudio();
      if (!audio.supported) return;
      audio.load(_uris[tone] ??= 'data:audio/wav;base64,${base64Encode(wav(tone))}');
      audio.play();
    } catch (_) {
      // A sound is never worth breaking the screen for.
    }
  }

  /// The tone as a 16-bit mono WAV file.
  static Uint8List wav(RivalTone tone) {
    final samples = switch (tone) {
      RivalTone.rival => _horn(const [392, 523], const [0.22, 0.4]),
      RivalTone.first || RivalTone.mine => _horn(const [392, 523, 659], const [0.18, 0.18, 0.42]),
      RivalTone.overtaken => _drum(2),
      RivalTone.finale => _drum(3),
    };
    final data = ByteData(44 + samples.length * 2);
    void text(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    data.setUint32(4, 36 + samples.length * 2, Endian.little);
    text(8, 'WAVEfmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, rate, Endian.little);
    data.setUint32(28, rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    text(36, 'data');
    data.setUint32(40, samples.length * 2, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(44 + i * 2, (samples[i] * 32767).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }

  /// Fade in over [attack] seconds and out over [release], so nothing clicks.
  static double _fade(int i, int length, double attack, double release) =>
      min(1.0, min(i / (attack * rate), (length - 1 - i) / (release * rate)));

  static List<double> _horn(List<double> notes, List<double> seconds) => [
        for (var n = 0; n < notes.length; n++)
          for (var i = 0, len = (seconds[n] * rate).round(); i < len; i++)
            () {
              final w = 2 * pi * notes[n] * i / rate;
              // Weights sum to 1, so the peak stays at or below 0.25.
              return 0.25 * _fade(i, len, 0.02, 0.06) * (0.6 * sin(w) + 0.25 * sin(2 * w) + 0.15 * sin(3 * w));
            }(),
      ];

  static List<double> _drum(int beats) {
    final len = (0.28 * rate).round();
    return [
      for (var b = 0; b < beats; b++)
        for (var i = 0; i < len; i++)
          () {
            final t = i / rate;
            // Pitch drops from 150 Hz to 70 Hz as the skin settles.
            final phase = 2 * pi * (70 * t + 80 * (1 - exp(-t * 20)) / 20);
            return 0.25 * _fade(i, len, 0.005, 0.05) * exp(-t * 9) * sin(phase);
          }(),
    ];
  }
}
