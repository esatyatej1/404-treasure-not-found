// Small browser storage + page-address helpers. The web build keeps the team's
// login in localStorage (so a QR scan that opens a new tab is still logged in)
// and reads ?scan=CODE from the address; other platforms get a stub.
export 'store_stub.dart' if (dart.library.js_interop) 'store_web.dart';
