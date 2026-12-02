import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import '../utils/friendly_error.dart';
import '../../version_a/models/file_info.dart';
import '../../version_a/models/compression_options.dart';
import 'smart_compression_service.dart';
import 'pdf_compression_service.dart';
import 'audio_compression_service.dart';
import 'office_compression_service.dart';

class CompressionService {
  final _smartService = SmartCompressionService();
  final _pdfService = PdfCompressionService();
  final _audioService = AudioCompressionService();
  final _officeService = OfficeCompressionService();

  /// Compresses several files into one ZIP. Sizes are measured against the
  /// original files, and duplicate names get a number so nothing is lost.
  Future<FileInfo> compressFilesIntoBundledZip({
    required List<FileInfo> files,
    required String outputPath,
    CompressionPreset preset = CompressionPreset.smart,
    void Function(double progress)? onProgress,
    void Function(int index, String name, String stage)? onStatus,
    bool Function()? isCancelled,
  }) async {
    try {
      final archive = Archive();
      final usedNames = <String>{};
      int totalOriginalSize = 0;
      int added = 0;
      final scratch = (await getTemporaryDirectory()).path;

      for (int i = 0; i < files.length; i++) {
        if (isCancelled?.call() == true) break;
        final fileInfo = files[i];
        final file = File(fileInfo.path);
        if (!await file.exists()) continue;
        onStatus?.call(i, fileInfo.name, 'Compressing…');

        String entryName = fileInfo.name;
        List<int> bytes;

        FileInfo? processed;
        try {
          processed = await _compressIndividualFile(fileInfo, scratch, preset,
              onStage: (st) => onStatus?.call(i, fileInfo.name, st));
        } catch (_) {
          processed = null;
        }

        if (processed != null && processed.hasOutput &&
            await File(processed.compressedPath!).exists()) {
          final pFile = File(processed.compressedPath!);
          bytes = await pFile.readAsBytes();
          entryName = '${path.basenameWithoutExtension(fileInfo.name)}'
              '${path.extension(processed.compressedPath!)}';
          await deleteQuietly(pFile.path);
        } else {
          bytes = await file.readAsBytes();
        }

        entryName = _uniqueName(entryName, usedNames);
        totalOriginalSize += fileInfo.sizeInBytes;
        archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
        added++;
        onProgress?.call((i + 1) / files.length * 0.8);
      }

      if (added == 0) {
        throw Exception('No files could be read.');
      }

      int zipLevel = 6;
      if (preset == CompressionPreset.highQuality) zipLevel = 0;
      if (preset == CompressionPreset.maxCompression) zipLevel = 9;

      onStatus?.call(files.length - 1, path.basename(outputPath), 'Bundling…');
      final zipData = ZipEncoder().encode(archive, level: zipLevel);
      if (zipData == null) throw Exception('Failed to create ZIP archive');

      onProgress?.call(0.9);
      await File(outputPath).writeAsBytes(zipData);
      onProgress?.call(1.0);

      return FileInfo(
        name: path.basename(outputPath),
        path: outputPath,
        sizeInBytes: totalOriginalSize,
        compressedPath: outputPath,
        compressedSizeInBytes: zipData.length,
        dateAdded: DateTime.now(),
      );
    } catch (e) {
      await deleteQuietly(outputPath);
      final bundle = FileInfo(
        name: path.basename(outputPath),
        path: outputPath,
        sizeInBytes: files.fold(0, (s, f) => s + f.sizeInBytes),
        dateAdded: DateTime.now(),
      );
      return bundle.asFailed(friendlyError(e));
    }
  }

  String _uniqueName(String name, Set<String> used) {
    var candidate = name;
    var n = 2;
    final base = path.basenameWithoutExtension(name);
    final ext = path.extension(name);
    while (used.contains(candidate.toLowerCase())) {
      candidate = '$base ($n)$ext';
      n++;
    }
    used.add(candidate.toLowerCase());
    return candidate;
  }

  /// Compresses one file with the right engine. Never throws: problems come
  /// back as a failed result with a plain message.
  Future<FileInfo> compressSingleFile({
    required FileInfo fileInfo,
    required String outputPath,
    CompressionPreset preset = CompressionPreset.smart,
    void Function(double progress)? onProgress,
    void Function(String stage)? onStage,
  }) async {
    try {
      final parentDir = path.dirname(outputPath);
      final result = await _compressIndividualFile(fileInfo, parentDir, preset,
          onStage: onStage);
      if (result != null) return result;

      // Other file types: ZIP, kept only if it is smaller.
      return await _zipFile(
        fileInfo: fileInfo,
        outputPath: outputPath,
        preset: preset,
        onProgress: onProgress,
      );
    } catch (e) {
      await deleteQuietly(outputPath);
      return fileInfo.asFailed(friendlyError(e));
    }
  }

  // Core routing logic — returns null if file type not recognised
  Future<FileInfo?> _compressIndividualFile(
    FileInfo fileInfo,
    String outputDirectory,
    CompressionPreset preset, {
    void Function(String stage)? onStage,
  }) async {
    final lowerPath = fileInfo.path.toLowerCase();

    // PDF
    if (lowerPath.endsWith('.pdf')) {
      return await _pdfService.compressPdf(fileInfo, outputDirectory, preset,
          onStage: onStage);
    }

    // Images (JPEG, PNG, HEIC, WebP)
    if (_smartService.isImage(fileInfo.path)) {
      return await _smartService.compressImage(
        fileInfo: fileInfo,
        outputDirectory: outputDirectory,
        preset: preset,
      );
    }

    // Videos (MP4, MOV, AVI, MKV, M4V)
    if (_smartService.isVideo(fileInfo.path)) {
      return await _smartService.compressVideo(
        fileInfo: fileInfo,
        outputDirectory: outputDirectory,
        preset: preset,
      );
    }

    // Audio (WAV, AIFF, MP3, FLAC, M4A, AAC)
    if (_audioService.isAudio(fileInfo.path)) {
      return await _audioService.compressAudio(
        fileInfo: fileInfo,
        outputDirectory: outputDirectory,
        preset: preset,
      );
    }

    // Office documents (DOCX, PPTX, XLSX)
    if (_officeService.isOfficeFile(fileInfo.path)) {
      return await _officeService.compressOffice(
        fileInfo: fileInfo,
        outputDirectory: outputDirectory,
        preset: preset,
      );
    }

    return null; // Unknown type — caller handles ZIP fallback
  }

  Future<FileInfo> _zipFile({
    required FileInfo fileInfo,
    required String outputPath,
    required CompressionPreset preset,
    void Function(double progress)? onProgress,
  }) async {
    final file = File(fileInfo.path);
    if (!await file.exists()) {
      return fileInfo.asFailed('This file could not be read. Please pick it again.');
    }

    final bytes = await file.readAsBytes();
    onProgress?.call(0.3);

    final archive = Archive();
    archive.addFile(ArchiveFile(fileInfo.name, bytes.length, bytes));
    onProgress?.call(0.6);

    int zipLevel = 6;
    if (preset == CompressionPreset.highQuality) zipLevel = 0;
    if (preset == CompressionPreset.maxCompression) zipLevel = 9;

    final zipData = ZipEncoder().encode(archive, level: zipLevel);
    if (zipData == null) throw Exception('Failed to create ZIP archive');

    onProgress?.call(0.8);
    if (zipData.length >= fileInfo.sizeInBytes) {
      return fileInfo.asOptimized();
    }
    await File(outputPath).writeAsBytes(zipData);
    onProgress?.call(1.0);

    return FileInfo(
      name: path.basename(outputPath),
      path: outputPath,
      sizeInBytes: bytes.length,
      compressedPath: outputPath,
      compressedSizeInBytes: zipData.length,
      dateAdded: DateTime.now(),
    );
  }

  /// Top-level entry point for both bundled and one-by-one compression.
  /// One file failing never stops the others. [isCancelled] is checked
  /// between files; files not started are left out of the result.
  Future<List<FileInfo>> compressFiles({
    required List<FileInfo> files,
    required String outputDirectory,
    CompressionPreset preset = CompressionPreset.smart,
    bool bundleFiles = false,
    void Function(int currentIndex, int total, double fileProgress)? onProgress,
    void Function(int index, int total, String name, String stage)? onStatus,
    bool Function()? isCancelled,
  }) async {
    if (bundleFiles) {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final outputPath = '$outputDirectory/archive_$timestamp.zip';
      final bundledFile = await compressFilesIntoBundledZip(
        files: files,
        outputPath: outputPath,
        preset: preset,
        isCancelled: isCancelled,
        onProgress: (progress) => onProgress?.call(0, 1, progress),
        onStatus: (i, name, stage) => onStatus?.call(i, files.length, name, stage),
      );
      return [bundledFile];
    }

    final results = <FileInfo>[];
    for (int i = 0; i < files.length; i++) {
      if (isCancelled?.call() == true) break;
      final fileInfo = files[i];
      onStatus?.call(i, files.length, fileInfo.name, 'Compressing…');
      onProgress?.call(i, files.length, 0);
      final fileName = path.basenameWithoutExtension(fileInfo.name);
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final outputPath = '$outputDirectory/${fileName}_compressed_$timestamp.zip';

      FileInfo result;
      try {
        result = await compressSingleFile(
          fileInfo: fileInfo,
          outputPath: outputPath,
          preset: preset,
          onProgress: (progress) => onProgress?.call(i, files.length, progress),
          onStage: (stage) => onStatus?.call(i, files.length, fileInfo.name, stage),
        );
      } catch (e) {
        result = fileInfo.asFailed(friendlyError(e));
      }
      results.add(result);
      onProgress?.call(i, files.length, 1);
    }
    return results;
  }
}
