import 'dart:math';

import 'package:appsflyer_sdk/appsflyer_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Install attribution (AppsFlyer) for Apple Ads and Meta Ads.
///
/// - The tracking prompt (ATT) is shown once, on first launch, before the
///   paywall can appear. AppsFlyer starts only after the user has answered.
/// - Trial starts, purchases and renewals are logged from the app (the same
///   way RF Signal Detector does it). AppsFlyer revenue is for ad attribution
///   only; real money comes from Apple's reports.
class AttributionService {
  AttributionService._();

  static String devKey = '';
  static String appleAppId = '';
  static const _channel = MethodChannel('ca.alohalabs/att');
  static const _userIdKey = 'attribution_user_id';

  static AppsflyerSdk? _sdk;
  static bool _started = false;

  /// Call once from main().
  static Future<void> initialize({required String devKey, required String appleAppId}) async {
    if (_sdk != null) return;
    AttributionService.devKey = devKey;
    AttributionService.appleAppId = appleAppId;
    try {
      final sdk = AppsflyerSdk(AppsFlyerOptions(
        afDevKey: devKey,
        appId: appleAppId,
        showDebug: kDebugMode,
        timeToWaitForATTUserAuthorization: 60,
        manualStart: true,
      ));
      await sdk.initSdk(
        registerConversionDataCallback: true,
        registerOnAppOpenAttributionCallback: false,
        registerOnDeepLinkingCallback: false,
      );
      sdk.setCustomerUserId(await _anonymousUserId());
      _sdk = sdk;
    } catch (e) {
      debugPrint('Attribution init failed: $e');
    }
  }

  /// Shows the tracking prompt if it was never answered, then starts
  /// AppsFlyer. Call while the app is on screen. Safe to call more than once.
  static Future<void> requestConsentAndStart() async {
    final sdk = _sdk;
    if (sdk == null || _started) return;
    _started = true;
    try {
      await _channel.invokeMethod<String>('requestTracking');
    } catch (e) {
      debugPrint('ATT request failed: $e');
    }
    try {
      sdk.startSDK();
    } catch (e) {
      debugPrint('Attribution start failed: $e');
    }
  }

  static void logTrialStarted(String productId) {
    _log('af_start_trial', {'af_content_id': productId});
  }

  static void logPurchase(String productId, double? price, String? currency) {
    _log('af_purchase', {
      'af_content_id': productId,
      if (price != null) 'af_revenue': price,
      if (currency != null) 'af_currency': currency,
    });
  }

  static void _log(String name, Map<String, dynamic> values) {
    final sdk = _sdk;
    if (sdk == null) return;
    sdk.logEvent(name, values).catchError((e) {
      debugPrint('AppsFlyer event $name failed: $e');
      return null;
    });
  }

  /// The same random id is used for analytics (PostHog) and AppsFlyer.
  static Future<String> userId() => _anonymousUserId();

  /// A random id kept on the device, so AppsFlyer can tie events to one install.
  static Future<String> _anonymousUserId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_userIdKey);
    if (id == null) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString(_userIdKey, id);
    }
    return id;
  }
}
