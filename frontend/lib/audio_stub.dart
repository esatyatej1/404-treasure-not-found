/// Non-web fallback: nothing plays, `supported` is false.
class HuntAudio {
  bool get supported => false;
  void load(String url) {}
  Future<void> play() async {}
  void pause() {}
  void seek(double seconds) {}
  set speed(double v) {}
  double get position => 0;
  double get duration => 0;
  bool get playing => false;
  bool get failed => false;
  void dispose() {}
}
