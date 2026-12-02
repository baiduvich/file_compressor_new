import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import '../../version_a/models/file_info.dart';
import '../../version_a/models/compression_options.dart';
import '../utils/friendly_error.dart';

/// Compresses Microsoft Office files (DOCX, PPTX, XLSX) by opening their
/// internal ZIP structure, finding embedded images, compressing them, and
/// repacking the archive. Typically achieves 50–80% reduction on
/// presentation/document files with photo-heavy content.
class OfficeCompressionService {
  static const List<String> officeExtensions = [
    '.docx', '.docm',
    '.pptx', '.pptm',
    '.xlsx', '.xlsm',
  ];

  bool isOfficeFile(String filePath) {
    final ext = path.extension(filePath).toLowerCase();
    return officeExtensions.contains(ext);
  }

  Future<FileInfo> compressOffice({
    required FileInfo fileInfo,
    required String outputDirectory,
    required CompressionPreset preset,
  }) async {
    try {
      return await _compressOffice(fileInfo, outputDirectory, preset);
    } catch (e) {
      return fileInfo.asFailed(friendlyError(e));
    }
  }

  Future<FileInfo> _compressOffice(
    FileInfo fileInfo,
    String outputDirectory,
    CompressionPreset preset,
  ) async {
    final File file = File(fileInfo.path);
    if (!await file.exists()) {
      return fileInfo.asFailed('This file could not be read. Please pick it again.');
    }

    final Uint8List bytes = await file.readAsBytes();
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      return fileInfo.asFailed(
          'This file could not be opened. It may be damaged or password-protected.');
    }

    // Scratch files go to the temp folder, never next to the user's results.
    final String scratch = (await getTemporaryDirectory()).path;

    int imageQuality;
    switch (preset) {
      case CompressionPreset.smart:
        imageQuality = 75;
        break;
      case CompressionPreset.highQuality:
        imageQuality = 88;
        break;
      case CompressionPreset.maxCompression:
        imageQuality = 55;
        break;
    }

    final Archive outputArchive = Archive();
    int imagesCompressed = 0;
    int tempIndex = 0;

    for (final ArchiveFile entry in archive) {
      if (!entry.isFile) {
        outputArchive.addFile(ArchiveFile(entry.name, 0, <int>[]));
        continue;
      }

      final String entryLower = entry.name.toLowerCase();

      // Embedded images live in media/ folders inside Office documents
      final bool isEmbeddedImage = _isMediaImage(entryLower);

      if (isEmbeddedImage) {
        final List<int> originalBytes = entry.content as List<int>;
        List<int> finalBytes = originalBytes;

        try {
          final String tempIn = '$scratch/fc_office_in_$tempIndex.jpg';
          final String tempOut = '$scratch/fc_office_out_$tempIndex.jpg';
          tempIndex++;

          await File(tempIn).writeAsBytes(originalBytes);

          // JPEG stays JPEG, so the bytes always match the entry's name and
          // content type and Word, PowerPoint and Excel open the file.
          final XFile? compressed = await FlutterImageCompress.compressAndGetFile(
            tempIn,
            tempOut,
            quality: imageQuality,
            format: CompressFormat.jpeg,
          );

          if (compressed != null) {
            final List<int> compressedBytes = await File(compressed.path).readAsBytes();
            if (compressedBytes.length < originalBytes.length) {
              finalBytes = compressedBytes;
              imagesCompressed++;
            }
          }
          await deleteQuietly(tempOut);
          await deleteQuietly(tempIn);
        } catch (_) {
          // Keep original bytes if compression fails
        }

        outputArchive.addFile(ArchiveFile(entry.name, finalBytes.length, finalBytes));
      } else {
        outputArchive.addFile(ArchiveFile(entry.name, entry.size, entry.content));
      }
    }

    final int zipLevel = preset == CompressionPreset.maxCompression ? 9 : 6;
    final List<int>? newZipBytes = ZipEncoder().encode(outputArchive, level: zipLevel);

    if (newZipBytes == null) {
      return fileInfo.asFailed('This file could not be compressed.');
    }

    if (newZipBytes.length >= fileInfo.sizeInBytes) {
      return fileInfo.asOptimized();
    }

    final String fileName = path.basenameWithoutExtension(fileInfo.name);
    final String ext = path.extension(fileInfo.name);
    final String timestamp = DateTime.now().millisecondsSinceEpoch.toString();
    final String outputPath = '$outputDirectory/${fileName}_compressed_$timestamp$ext';

    await File(outputPath).writeAsBytes(newZipBytes);

    return FileInfo(
      name: path.basename(outputPath),
      path: outputPath,
      sizeInBytes: fileInfo.sizeInBytes,
      compressedPath: outputPath,
      compressedSizeInBytes: newZipBytes.length,
      dateAdded: DateTime.now(),
      formatNote: imagesCompressed > 0
          ? 'Compressed $imagesCompressed embedded image${imagesCompressed == 1 ? '' : 's'}'
          : null,
    );
  }

  bool _isMediaImage(String entryPath) {
    // Match media folders in Office ZIP structures
    final bool inMediaFolder = entryPath.contains('/media/') ||
        entryPath.contains('\\media\\') ||
        entryPath.startsWith('media/');
    if (!inMediaFolder) return false;

    // Only JPEG photos are re-encoded. PNG, BMP and TIFF stay untouched:
    // changing their format inside the file is what damaged documents before.
    return entryPath.endsWith('.jpg') || entryPath.endsWith('.jpeg');
  }
}
