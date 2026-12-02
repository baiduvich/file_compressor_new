import '../../core/utils/app_paths.dart';

class FileInfo {
  final String name;
  final String path;
  final int sizeInBytes;
  final String? compressedPath;
  final int? compressedSizeInBytes;
  final DateTime dateAdded;
  // Human-readable note about format conversion, e.g. "PNG → WebP", "WAV → M4A (AAC)"
  final String? formatNote;
  /// null = compressed file produced; 'optimized' = nothing could be saved,
  /// no output; 'failed' = could not be processed, see [message].
  final String? outcome;
  final String? message;

  FileInfo({
    required this.name,
    required this.path,
    required this.sizeInBytes,
    this.compressedPath,
    this.compressedSizeInBytes,
    required this.dateAdded,
    this.formatNote,
    this.outcome,
    this.message,
  });

  bool get isOptimized => outcome == 'optimized';
  bool get isFailed => outcome == 'failed';
  /// A compressed file was written. (Results store the new file in both
  /// [path] and [compressedPath], so the two being equal is normal.)
  bool get hasOutput => outcome == null && compressedPath != null;

  /// The original file, nothing written: the app says "Already optimized".
  FileInfo asOptimized([String? note]) => FileInfo(
        name: name,
        path: path,
        sizeInBytes: sizeInBytes,
        dateAdded: dateAdded,
        outcome: 'optimized',
        message: note,
      );

  /// The original file could not be processed; [why] is shown to the user.
  FileInfo asFailed(String why) => FileInfo(
        name: name,
        path: path,
        sizeInBytes: sizeInBytes,
        dateAdded: dateAdded,
        outcome: 'failed',
        message: why,
      );

  double get sizeInMB => sizeInBytes / (1024 * 1024);
  double? get compressedSizeInMB =>
      compressedSizeInBytes != null ? compressedSizeInBytes! / (1024 * 1024) : null;

  double? get compressionRatio {
    if (compressedSizeInBytes == null || sizeInBytes == 0) return null;
    return ((sizeInBytes - compressedSizeInBytes!) / sizeInBytes) * 100;
  }

  bool get wasAlreadyOptimized {
    if (compressedSizeInBytes == null) return false;
    return compressedSizeInBytes! >= (sizeInBytes * 0.97).round();
  }

  String get extension {
    final parts = name.split('.');
    return parts.length > 1 ? parts.last.toLowerCase() : 'unknown';
  }

  FileInfo copyWith({
    String? name,
    String? path,
    int? sizeInBytes,
    String? compressedPath,
    int? compressedSizeInBytes,
    DateTime? dateAdded,
    String? formatNote,
  }) {
    return FileInfo(
      name: name ?? this.name,
      path: path ?? this.path,
      sizeInBytes: sizeInBytes ?? this.sizeInBytes,
      compressedPath: compressedPath ?? this.compressedPath,
      compressedSizeInBytes: compressedSizeInBytes ?? this.compressedSizeInBytes,
      dateAdded: dateAdded ?? this.dateAdded,
      formatNote: formatNote ?? this.formatNote,
      outcome: outcome,
      message: message,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'path': AppPaths.toStored(path),
      'sizeInBytes': sizeInBytes,
      'compressedPath':
          compressedPath == null ? null : AppPaths.toStored(compressedPath!),
      'compressedSizeInBytes': compressedSizeInBytes,
      'dateAdded': dateAdded.toIso8601String(),
      'formatNote': formatNote,
    };
  }

  factory FileInfo.fromJson(Map<String, dynamic> json) {
    return FileInfo(
      name: json['name'],
      path: AppPaths.resolve(json['path']),
      sizeInBytes: json['sizeInBytes'],
      compressedPath: json['compressedPath'] == null
          ? null
          : AppPaths.resolve(json['compressedPath']),
      compressedSizeInBytes: json['compressedSizeInBytes'],
      dateAdded: DateTime.parse(json['dateAdded']),
      formatNote: json['formatNote'],
    );
  }
}
