import 'package:flutter/foundation.dart';

import 'store_service.dart';

/// Pro status, now straight from Apple (StoreKit 2 via StoreService).
/// The class keeps its old name so the rest of the app did not change.
/// Product IDs and prices are the same as before; existing subscribers and
/// lifetime owners are recognised by Apple without doing anything.
class RevenueCatService {
  static const String weeklyId = 'file_compressor_weekly_499';
  static const String lifetimeId = 'file_compressor_lifetime';
  static const String lifetimeAltId = 'lifetime_1499';
  static const Set<String> proProductIds = {weeklyId, lifetimeId, lifetimeAltId};

  /// Debug-only switch for simulator tests: --dart-define=TEST_PRO=true.
  static const bool testPro = kDebugMode && bool.fromEnvironment('TEST_PRO');

  static Future<void> init() async {
    await StoreService.initialize(proProductIds);
  }

  static Future<bool> isPro() async {
    if (testPro) return true;
    if (StoreService.isPro.value) return true;
    return StoreService.refresh();
  }

  static Future<bool> restorePurchases() => StoreService.restore();
}
