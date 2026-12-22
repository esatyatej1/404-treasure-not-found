// Audio playback for the Whisper Chain round. The web build uses a real
// <audio> element; other platforms get a silent stub so the app still compiles.
export 'audio_stub.dart' if (dart.library.js_interop) 'audio_web.dart';
