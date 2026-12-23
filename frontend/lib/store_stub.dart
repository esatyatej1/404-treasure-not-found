/// Non-web fallback: nothing is remembered between runs.
String? storeGet(String key) => null;
void storeSet(String key, String value) {}
void storeRemove(String key) {}

/// Saves bytes as a file download (web only).
void downloadFile(String name, List<int> bytes, String mime) {}

/// Opens an address in a new browser tab (web only).
void openInNewTab(String url) {}
