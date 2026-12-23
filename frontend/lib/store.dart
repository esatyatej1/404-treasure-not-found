// Small browser storage + download helpers. The web build keeps the team's
// login in localStorage (so a reload or a new tab is still logged in); other
// platforms get a stub.
export 'store_stub.dart' if (dart.library.js_interop) 'store_web.dart';
