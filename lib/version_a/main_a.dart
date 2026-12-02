import '../core/services/attribution_service.dart';
import 'package:flutter/material.dart';
import 'package:support_chat/support_chat.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/constants/app_colors.dart';
import '../../core/services/revenue_cat_service.dart';
import '../../core/services/history_service.dart';
import '../../core/services/analytics_service.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/paywall_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VersionAApp extends StatefulWidget {
  const VersionAApp({super.key});

  @override
  State<VersionAApp> createState() => _VersionAAppState();
}

class _VersionAAppState extends State<VersionAApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      AnalyticsService.appBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      AnalyticsService.appResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => HistoryService(),
      child: MaterialApp(
        title: 'File Compressor',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        navigatorObservers: [PosthogObserver()],
        // Text still grows with the user's setting, up to the size every
        // screen was laid out for; beyond that, layouts broke into one
        // letter per line on small phones.
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: child!,
        ),
        home: const _InitialScreen(),
        routes: {
          '/home': (context) => const SupportOverlay(child: HomeScreen()),
          '/onboarding': (context) => const OnboardingScreen(),
        },
      ),
    );
  }
}

class _InitialScreen extends StatefulWidget {
  const _InitialScreen();

  @override
  State<_InitialScreen> createState() => _InitialScreenState();
}

class _InitialScreenState extends State<_InitialScreen> {
  bool _isLoading = true;
  bool _isPro = false;
  bool _onboardingSeen = false;

  @override
  void initState() {
    super.initState();
    _checkPremiumStatus();
  }

  Future<void> _checkPremiumStatus() async {
    // Apple's tracking prompt comes first, before onboarding or any paywall.
    await AttributionService.requestConsentAndStart();
    final isPro = await RevenueCatService.isPro();
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getBool('onboarding_seen') ?? false;
    if (mounted) {
      setState(() {
        _isPro = isPro;
        _onboardingSeen = seen;
        _isLoading = false;
      });
      AnalyticsService.appOpened(isPro: isPro);
      AnalyticsService.setUserProperties(
        isPro: isPro,
        totalCompressions: 0,
        totalSavingsMB: 0,
        planType: isPro ? 'pro' : 'free',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(
            color: AppColors.primary,
          ),
        ),
      );
    }

    if (_isPro) return const SupportOverlay(child: HomeScreen());
    // Free users see the intro once; afterwards the paywall (closeable) only.
    return _onboardingSeen
        ? const PaywallScreen(source: 'launch')
        : const OnboardingScreen();
  }
}
