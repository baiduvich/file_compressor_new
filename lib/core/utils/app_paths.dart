import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where compressed files live, and how their paths are stored.
///
/// iOS gives the app a new container path on every update, so a full path
/// saved today points nowhere after the next update. Files in the
/// Compressed folder are therefore stored by name only and rebuilt here.
class AppPaths {
  static String? _documents;

  static Future<void> init() async {
    _documents = (await getApplicationDocumentsDirectory()).path;
  }

  static String get compressedDir => '${_documents ?? ''}/Compressed';

  static const _marker = '/Documents/Compressed/';

  /// Form saved in history: the file name for files in Compressed,
  /// the full path for anything else.
  static String toStored(String fullPath) {
    final i = fullPath.indexOf(_marker);
    if (i >= 0) return fullPath.substring(i + _marker.length);
    return fullPath;
  }

  /// Rebuilds a usable path from what history saved, including full paths
  /// saved by older versions under a container path that no longer exists.
  static String resolve(String stored) {
    if (_documents == null) return stored;
    if (!stored.contains('/')) return p.join(compressedDir, stored);
    final i = stored.indexOf(_marker);
    if (i >= 0) return p.join(compressedDir, stored.substring(i + _marker.length));
    return stored;
  }

  static bool isInCompressed(String fullPath) => fullPath.contains(_marker);
}
