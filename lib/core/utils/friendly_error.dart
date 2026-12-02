import 'dart:async';
import 'dart:io';

/// Plain words for why a file could not be compressed.
String friendlyError(Object e) {
  if (e is SocketException || e is HandshakeException) {
    return 'No internet connection. PDFs need internet to compress.';
  }
  if (e is TimeoutException) {
    return 'The connection was too slow. Please try again.';
  }
  final s = e.toString().toLowerCase();
  if (s.contains('no space') || s.contains('errno = 28') || s.contains('disk full')) {
    return 'Your device is out of storage space.';
  }
  if (s.contains('not found') || s.contains('errno = 2')) {
    return 'This file could not be read. Please pick it again.';
  }
  if (s.contains('timed out') || s.contains('timeout')) {
    return 'The connection was too slow. Please try again.';
  }
  if (s.contains('server error') || s.contains('download failed')) {
    return 'The PDF service is busy right now. Please try again.';
  }
  return 'This file could not be compressed. It may be damaged or protected.';
}

Future<void> deleteQuietly(String p) async {
  try {
    final f = File(p);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}
