import 'dart:async';
import 'package:support_chat/support_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'core/services/revenue_cat_service.dart';
import 'core/services/attribution_service.dart';
import 'core/utils/app_paths.dart';
import 'core/services/paywall_config_service.dart';
import 'core/services/analytics_service.dart';
import 'version_a/main_a.dart';

void main() {
  runZonedGuarded<Future<void>>(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Before history loads: rebuilds saved file paths for this install.
    await AppPaths.init();

    // Initialize PostHog FIRST so we can capture early errors / lifecycle.
    await AnalyticsService.init();

    // Purchases straight from Apple (StoreKit 2).
    await RevenueCatService.init();

    // Install attribution. Starts only after the tracking prompt (splash).
    await AttributionService.initialize(
        devKey: '77jCQJaFcYUFoDimkcQtoF', appleAppId: '6657987552');

    // Fetch paywall config when app opens (fire and forget)
    PaywallConfigService.fetch();

    // Catch any framework errors that slipped past PostHog autocapture.
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      AnalyticsService.exceptionCaptured(details.exception, details.stack);
    };

    // In-app support: an AI answers from this app's knowledge pack in
    // seconds, and anything it escalates reaches a human in the same thread.
    // Dark palette to match the app, which pins itself to ThemeMode.dark in
    // main_a.dart. This was configured light on the assumption the app was
    // light-themed, so the chat opened as a white sheet inside a dark app.
    // Values are AppColors' own dark set.
    SupportConfig.configure(const SupportConfig(
      baseUrl: 'https://rfsupport.odtdoceditor.com',
      appSecret: 'compressor_f8ceda254604e65cf30932bc',
      palette: SupportPalette(
        accent: Color(0xFF2196F3),
        onAccent: Color(0xFFFFFFFF),
        background: Color(0xFF121212),
        surface: Color(0xFF1E1E1E),
        textPrimary: Color(0xFFE0E0E0),
        textMuted: Color(0xFFB0B0B0),
      ),
    ));
    runApp(const MyApp());
  }, (error, stack) {
    if (kDebugMode) {
      debugPrint('Uncaught zone error: $error\n$stack');
    }
    AnalyticsService.exceptionCaptured(error, stack);
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const VersionAApp();
  }
}
