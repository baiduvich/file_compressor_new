import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import '../../version_a/models/compression_options.dart';
import '../../version_a/models/file_info.dart';
import '../utils/friendly_error.dart';

class PdfCompressionService {
  static const String _baseUrl = 'https://pdfcompress.odtdoceditor.com';
  static const int _maxRetries = 3;

  static int _levelForPreset(CompressionPreset preset) {
    switch (preset) {
      case CompressionPreset.highQuality:
        return 1;
      case CompressionPreset.smart:
        return 3;
      case CompressionPreset.maxCompression:
        return 5;
    }
  }

  Future<FileInfo> compressPdf(
    FileInfo fileInfo,
    String outputDirectory,
    CompressionPreset preset, {
    void Function(String stage)? onStage,
  }) async {
    final int level = _levelForPreset(preset);
    final String fileName = path.basenameWithoutExtension(fileInfo.name);
    // Saved next to the other results, so Open, Share, History and the
    // Files app all see it.
    final String localOutputPath =
        '$outputDirectory/${fileName}_compressed_${DateTime.now().millisecondsSinceEpoch}.pdf';

    if (!await File(fileInfo.path).exists()) {
      return fileInfo.asFailed('This file could not be read. Please pick it again.');
    }

    try {
      // ── Step 1: upload file to backend (with retry on 503) ─────────────
      onStage?.call('Uploading…');
      // Debug builds only: --dart-define=TEST_OFFLINE=true acts as no internet.
      if (kDebugMode && const bool.fromEnvironment('TEST_OFFLINE')) {
        throw const SocketException('test offline');
      }
      late String responseBody;
      for (int attempt = 0; attempt <= _maxRetries; attempt++) {
        final uri = Uri.parse('$_baseUrl/compress');
        final request = http.MultipartRequest('POST', uri)
          ..fields['level'] = level.toString()
          ..files.add(await http.MultipartFile.fromPath(
            'file',
            fileInfo.path,
            filename: fileInfo.name,
          ));

        final streamedResponse = await request.send().timeout(
          const Duration(minutes: 3),
          onTimeout: () =>
              throw Exception('Upload timed out after 3 minutes'),
        );

        if (streamedResponse.statusCode == 503 && attempt < _maxRetries) {
          await streamedResponse.stream.drain();
          await Future.delayed(Duration(seconds: (attempt + 1) * 3));
          continue;
        }

        if (streamedResponse.statusCode != 200) {
          final body = await streamedResponse.stream.bytesToString();
          throw Exception(
              'Server error ${streamedResponse.statusCode}: $body');
        }

        onStage?.call('Compressing…');
        responseBody = await streamedResponse.stream.bytesToString();
        break;
      }

      // ── Step 2: parse compressed_url from JSON response ──────────────────
      final compressedUrl = _parseCompressedUrl(responseBody);
      if (compressedUrl == null) {
        throw Exception('No compressed_url in response: $responseBody');
      }

      // ── Step 3: download compressed file ─────────────────────────────────
      onStage?.call('Downloading…');
      final downloadResponse = await http
          .get(Uri.parse(compressedUrl))
          .timeout(const Duration(minutes: 2));

      if (downloadResponse.statusCode != 200) {
        throw Exception('Download failed: HTTP ${downloadResponse.statusCode}');
      }

      // ── Step 4: save to temp directory ───────────────────────────────────
      final outFile = File(localOutputPath);
      await outFile.writeAsBytes(downloadResponse.bodyBytes);

      final int compressedSize = await outFile.length();

      if (compressedSize >= fileInfo.sizeInBytes) {
        await deleteQuietly(localOutputPath);
        return fileInfo.asOptimized();
      }

      return FileInfo(
        name: path.basename(localOutputPath),
        path: localOutputPath,
        sizeInBytes: fileInfo.sizeInBytes,
        compressedPath: localOutputPath,
        compressedSizeInBytes: compressedSize,
        dateAdded: DateTime.now(),
      );
    } catch (e) {
      await deleteQuietly(localOutputPath);
      return fileInfo.asFailed(friendlyError(e));
    }
  }

  /// Parses {"compressed_url": "...", "success": true} without adding dart:convert
  /// (keeps the dependency footprint minimal). Falls back to a simple string search.
  String? _parseCompressedUrl(String json) {
    // Look for "compressed_url":"<value>" allowing spaces and both quote styles
    final exp = RegExp(r'"compressed_url"\s*:\s*"([^"]+)"');
    final match = exp.firstMatch(json);
    return match?.group(1);
  }
}
