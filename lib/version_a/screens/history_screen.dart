import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/responsive.dart';
import '../../core/services/history_service.dart';
import '../../core/services/file_service.dart';
import '../../core/services/analytics_service.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final FileService _fileService = FileService();

  @override
  void initState() {
    super.initState();
    AnalyticsService.screenViewed('history');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final count = context.read<HistoryService>().history.length;
      AnalyticsService.historyViewed(itemCount: count);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'History',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          Consumer<HistoryService>(
            builder: (context, historyService, _) {
              if (historyService.history.isEmpty) return const SizedBox.shrink();

              return IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.error),
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: AppColors.cardBackgroundDark,
                      title: const Text(
                        'Clear History',
                        style: TextStyle(color: AppColors.textPrimaryDark),
                      ),
                      content: const Text(
                        'Are you sure you want to clear all history?',
                        style: TextStyle(color: AppColors.textSecondaryDark),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(color: AppColors.textSecondaryDark),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text(
                            'Clear',
                            style: TextStyle(color: AppColors.error),
                          ),
                        ),
                      ],
                    ),
                  );

                  if (confirm == true) {
                    final count = historyService.history.length;
                    await historyService.clearHistory();
                    AnalyticsService.historyCleared(itemCount: count);
                  }
                },
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Consumer<HistoryService>(
        builder: (context, historyService, _) {
          if (historyService.history.isEmpty) {
            final size = Responsive.emptyStateSize(context);
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: MediaQuery.sizeOf(context).height - 200,
                ),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Image.asset(
                        'assets/icons/empty_state.png',
                        width: size,
                        height: size,
                        errorBuilder: (context, error, stackTrace) {
                          return Icon(
                            Icons.history,
                            size: size * 0.65,
                            color: AppColors.textSecondaryDark,
                          );
                        },
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'No compression history',
                        style: TextStyle(
                          fontSize: Responsive.title(context),
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimaryDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Compressed files will appear here',
                        style: TextStyle(
                          fontSize: Responsive.body(context),
                          color: AppColors.textSecondaryDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
                .animate()
                .fadeIn(duration: 400.ms);
          }

          return ListView.builder(
            padding: const EdgeInsets.all(24),
            itemCount: historyService.history.length,
            itemBuilder: (context, index) {
              final item = historyService.history[index];
              final dateFormat = DateFormat('MMM dd, yyyy • hh:mm a');

              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.cardBackgroundDark,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.shadowDark,
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: AppColors.primaryGradient,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.archive,
                            color: AppColors.textOnPrimary,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.outputPath.split('/').last,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimaryDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                File(item.outputPath).existsSync()
                                    ? dateFormat.format(item.timestamp)
                                    : 'No longer on this device',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondaryDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.share, color: AppColors.primary),
                          onPressed: () async {
                            if (!File(item.outputPath).existsSync()) {
                              await _offerRemoveMissing(context, historyService, item.id);
                              return;
                            }
                            try {
                              await _fileService.shareFile(item.outputPath);
                              AnalyticsService.fileShared(source: 'history');
                            } catch (e) {
                              AnalyticsService.errorOccurred(location: 'history_share', error: '$e');
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Failed to share: $e'),
                                  backgroundColor: AppColors.error,
                                ),
                              );
                            }
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: AppColors.error),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                backgroundColor: AppColors.cardBackgroundDark,
                                title: const Text(
                                  'Delete Item',
                                  style: TextStyle(color: AppColors.textPrimaryDark),
                                ),
                                content: const Text(
                                  'Delete this compressed file from History and from your device? Your original file is not affected.',
                                  style: TextStyle(color: AppColors.textSecondaryDark),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context, false),
                                    child: const Text(
                                      'Cancel',
                                      style: TextStyle(color: AppColors.textSecondaryDark),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.pop(context, true),
                                    child: const Text(
                                      'Delete',
                                      style: TextStyle(color: AppColors.error),
                                    ),
                                  ),
                                ],
                              ),
                            );

                            if (confirm == true) {
                              await historyService.removeFromHistory(item.id, deleteFile: true);
                              AnalyticsService.historyItemDeleted();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('File deleted'),
                                  backgroundColor: AppColors.success,
                                ),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.backgroundDark,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Column(
                            children: [
                              const Text(
                                'Files',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondaryDark,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.files.length}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            width: 1,
                            height: 40,
                            color: AppColors.textSecondaryDark.withOpacity(0.3),
                          ),
                          Column(
                            children: [
                              const Text(
                                'Saved',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondaryDark,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _fileService.formatFileSize(
                                  item.totalOriginalSize - item.totalCompressedSize,
                                ),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            width: 1,
                            height: 40,
                            color: AppColors.textSecondaryDark.withOpacity(0.3),
                          ),
                          Column(
                            children: [
                              const Text(
                                'Ratio',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondaryDark,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.totalCompressionRatio.toStringAsFixed(0)}%',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.accent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
                  .animate()
                  .fadeIn(duration: 300.ms, delay: Duration(milliseconds: index * 50))
                  .slideX(begin: 0.2, end: 0);
            },
          );
        },
      ),
    );
  }

  Future<void> _offerRemoveMissing(
      BuildContext context, HistoryService historyService, String id) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardBackgroundDark,
        title: const Text('File not found',
            style: TextStyle(color: AppColors.textPrimaryDark)),
        content: const Text(
          'This file is no longer on the device. It may have been moved or deleted in the Files app.',
          style: TextStyle(color: AppColors.textSecondaryDark),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep',
                style: TextStyle(color: AppColors.textSecondaryDark)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove from History',
                style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    );
    if (remove == true) await historyService.removeFromHistory(id);
  }
}
