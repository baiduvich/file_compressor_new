import 'dart:io';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:video_compress/video_compress.dart';
import 'package:path/path.dart' as path;
import '../../version_a/models/file_info.dart';
import '../../version_a/models/compression_options.dart';
import '../utils/friendly_error.dart';

class SmartCompressionService {
  /// Compresses a photo and keeps its format: JPEG stays JPEG, PNG stays PNG,
  /// WebP stays WebP, HEIC stays HEIC. If the result is not smaller, nothing
  /// is written and the file is reported as already optimized.
  Future<FileInfo> compressImage({
    required FileInfo fileInfo,
    required String outputDirectory,
    required CompressionPreset preset,
  }) async {
    if (!await File(fileInfo.path).exists()) {
      return fileInfo.asFailed('This file could not be read. Please pick it again.');
    }

    final baseName = path.basenameWithoutExtension(fileInfo.name);
    final ext = path.extension(fileInfo.path).toLowerCase();

    final attempts = <(CompressFormat, String)>[];
    switch (ext) {
      case '.png':
        attempts.add((CompressFormat.png, '.png'));
        break;
      case '.webp':
        attempts.add((CompressFormat.webp, '.webp'));
        break;
      case '.heic':
      case '.heif':
        attempts.add((CompressFormat.heic, ext));
        // Older devices without a HEIC encoder: JPEG keeps it opening everywhere.
        attempts.add((CompressFormat.jpeg, '.jpg'));
        break;
      default:
        attempts.add((CompressFormat.jpeg, ext == '.jpeg' ? '.jpeg' : '.jpg'));
    }

    final int quality;
    switch (preset) {
      case CompressionPreset.smart:
        quality = 75;
        break;
      case CompressionPreset.highQuality:
        quality = 88;
        break;
      case CompressionPreset.maxCompression:
        quality = 50;
        break;
    }

    try {
      for (final (format, targetExt) in attempts) {
        final targetPath =
            '$outputDirectory/${baseName}_compressed_${DateTime.now().millisecondsSinceEpoch}$targetExt';
        XFile? result;
        try {
          result = await FlutterImageCompress.compressAndGetFile(
            fileInfo.path,
            targetPath,
            quality: quality,
            format: format,
            keepExif: false,
          );
        } catch (_) {
          result = null;
        }
        // Some encoders (HEIC on devices without one) report success
        // without writing anything: then try the next format.
        final out = File(targetPath);
        if (result == null || !await out.exists() || await out.length() == 0) {
          await deleteQuietly(targetPath);
          continue;
        }
        final size = await out.length();
        if (size >= fileInfo.sizeInBytes) {
          await deleteQuietly(targetPath);
          return fileInfo.asOptimized();
        }
        final converted = format == CompressFormat.jpeg && (ext == '.heic' || ext == '.heif');
        return FileInfo(
          name: path.basename(targetPath),
          path: targetPath,
          sizeInBytes: fileInfo.sizeInBytes,
          compressedPath: targetPath,
          compressedSizeInBytes: size,
          dateAdded: DateTime.now(),
          formatNote: converted ? 'HEIC → JPEG' : null,
        );
      }
      return fileInfo.asFailed(
          'This photo could not be compressed. It may be damaged.');
    } catch (e) {
      return fileInfo.asFailed(friendlyError(e));
    }
  }

  /// Re-encodes a video to MP4. If the result is not smaller, nothing is
  /// written and the file is reported as already optimized.
  Future<FileInfo> compressVideo({
    required FileInfo fileInfo,
    required String outputDirectory,
    required CompressionPreset preset,
  }) async {
    if (!await File(fileInfo.path).exists()) {
      return fileInfo.asFailed('This file could not be read. Please pick it again.');
    }

    VideoQuality videoQuality;
    switch (preset) {
      case CompressionPreset.smart:
        videoQuality = VideoQuality.MediumQuality; // 720p
        break;
      case CompressionPreset.highQuality:
        videoQuality = VideoQuality.HighestQuality;
        break;
      case CompressionPreset.maxCompression:
        videoQuality = VideoQuality.LowQuality; // 360p
        break;
    }

    try {
      await VideoCompress.deleteAllCache();

      final MediaInfo? mediaInfo = await VideoCompress.compressVideo(
        fileInfo.path,
        quality: videoQuality,
        deleteOrigin: false,
        includeAudio: true,
      );

      if (mediaInfo == null || mediaInfo.file == null) {
        // null also means the user cancelled.
        return fileInfo.asFailed('This video could not be compressed.');
      }

      final compressedFile = mediaInfo.file!;
      final compressedSize = await compressedFile.length();

      if (compressedSize >= fileInfo.sizeInBytes) {
        await deleteQuietly(compressedFile.path);
        return fileInfo.asOptimized();
      }

      final baseName = path.basenameWithoutExtension(fileInfo.name);
      final finalPath =
          '$outputDirectory/${baseName}_compressed_${DateTime.now().millisecondsSinceEpoch}.mp4';

      await compressedFile.copy(finalPath);
      await deleteQuietly(compressedFile.path);

      return FileInfo(
        name: path.basename(finalPath),
        path: finalPath,
        sizeInBytes: fileInfo.sizeInBytes,
        compressedPath: finalPath,
        compressedSizeInBytes: await File(finalPath).length(),
        dateAdded: DateTime.now(),
      );
    } catch (e) {
      return fileInfo.asFailed(friendlyError(e));
    }
  }

  bool isImage(String filePath) {
    final ext = filePath.toLowerCase();
    return ext.endsWith('.jpg') ||
        ext.endsWith('.jpeg') ||
        ext.endsWith('.png') ||
        ext.endsWith('.heic') ||
        ext.endsWith('.heif') ||
        ext.endsWith('.webp');
  }

  bool isVideo(String filePath) {
    final ext = filePath.toLowerCase();
    return ext.endsWith('.mp4') ||
        ext.endsWith('.mov') ||
        ext.endsWith('.avi') ||
        ext.endsWith('.m4v') ||
        ext.endsWith('.mkv');
  }
}
