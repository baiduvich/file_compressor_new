import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'attribution_service.dart';

/// One product from the App Store, as the paywall needs it.
class StoreProduct {
  StoreProduct(Map m)
      : id = m['id'] as String,
        displayPrice = m['displayPrice'] as String,
        price = (m['price'] as num).toDouble(),
        currency = m['currency'] as String,
        kind = m['kind'] as String,
        trialEligible = m['trialEligible'] == true,
        trialDays = m['trialDays'] as int?;

  final String id;
  final String displayPrice;
  final double price;
  final String currency;
  final String kind; // subscription | nonConsumable | consumable
  final bool trialEligible;
  final int? trialDays;
}

enum PurchaseResult { purchased, cancelled, pending, failed }

/// Apple's own in-app purchases (StoreKit 2 through a small native bridge in
/// AppDelegate.swift). Replaces RevenueCat. Product IDs and prices are the
/// same as before, and Apple already knows every existing buyer, so current
/// subscribers and lifetime owners are recognised without doing anything.
class StoreService {
  StoreService._();

  static const _channel = MethodChannel('ca.alohalabs/store');
  static const _proCacheKey = 'store_is_pro';
  static const _loggedKey = 'store_logged_transactions';

  /// Product IDs that unlock Pro. Set once in main().
  static Set<String> proProductIds = {};

  static final ValueNotifier<bool> isPro = ValueNotifier(false);
  static final Map<String, StoreProduct> _products = {};
  static bool _started = false;

  static Future<void> initialize(Set<String> proIds) async {
    if (_started) return;
    _started = true;
    proProductIds = proIds;
    // Last known state first, so a paying user is never locked out while
    // the device is offline or the App Store is slow.
    final prefs = await SharedPreferences.getInstance();
    isPro.value = prefs.getBool(_proCacheKey) ?? false;
    _channel.setMethodCallHandler(_onNative);
    await refresh();
  }

  static Future<List<StoreProduct>> products(List<String> ids) async {
    try {
      final raw = await _channel.invokeMethod<List>('products', {'ids': ids}) ?? [];
      for (final m in raw) {
        final p = StoreProduct(m as Map);
        _products[p.id] = p;
      }
    } catch (e) {
      debugPrint('Store products failed: $e');
    }
    return ids.where(_products.containsKey).map((id) => _products[id]!).toList();
  }

  static Future<PurchaseResult> purchase(String id) async {
    try {
      final r = Map<String, dynamic>.from(
          await _channel.invokeMethod<Map>('purchase', {'id': id}) ?? {});
      switch (r['status']) {
        case 'purchased':
          await _markLogged(r['id'] as String?);
          if (r['introductory'] == true) {
            AttributionService.logTrialStarted(id);
          } else {
            AttributionService.logPurchase(
                id, (r['price'] as num?)?.toDouble(), r['currency'] as String?);
          }
          await refresh();
          return PurchaseResult.purchased;
        case 'cancelled':
          return PurchaseResult.cancelled;
        case 'pending':
          return PurchaseResult.pending;
        default:
          debugPrint('Purchase failed: ${r['error']}');
          return PurchaseResult.failed;
      }
    } catch (e) {
      debugPrint('Purchase failed: $e');
      return PurchaseResult.failed;
    }
  }

  /// Restore = sync with the App Store, then re-read what the user owns.
  static Future<bool> restore() async {
    try {
      final owned = await _channel.invokeMethod<List>('restore') ?? [];
      await _setPro(owned.cast<String>());
    } catch (e) {
      debugPrint('Restore failed: $e');
    }
    return isPro.value;
  }

  static Future<bool> refresh() async {
    try {
      final owned = await _channel.invokeMethod<List>('entitlements');
      if (owned != null) await _setPro(owned.cast<String>());
    } catch (e) {
      debugPrint('Entitlements failed: $e');
    }
    return isPro.value;
  }

  static Future<void> _setPro(List<String> owned) async {
    final pro = owned.any(proProductIds.contains);
    isPro.value = pro;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_proCacheKey, pro);
  }

  /// Charges Apple makes outside the app (first paid week after a trial,
  /// renewals) and refunds arrive here the next time the app runs. Each one is
  /// sent to AppsFlyer once.
  static Future<dynamic> _onNative(MethodCall call) async {
    if (call.method != 'transactionUpdate') return null;
    final t = Map<String, dynamic>.from(call.arguments as Map);
    final id = t['id'] as String?;
    final revoked = t['revoked'] == true;
    final renewal = id != t['originalId'] && t['introductory'] != true;
    if (!revoked && renewal && !await _alreadyLogged(id)) {
      await _markLogged(id);
      AttributionService.logPurchase(t['productId'] as String,
          (t['price'] as num?)?.toDouble(), t['currency'] as String?);
    }
    await refresh();
    return null;
  }

  static Future<bool> _alreadyLogged(String? id) async {
    if (id == null) return true;
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_loggedKey) ?? const []).contains(id);
  }

  static Future<void> _markLogged(String? id) async {
    if (id == null) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_loggedKey) ?? <String>[];
    if (list.contains(id)) return;
    list.add(id);
    await prefs.setStringList(
        _loggedKey, list.length > 100 ? list.sublist(list.length - 100) : list);
  }
}
