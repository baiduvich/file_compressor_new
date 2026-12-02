import 'package:flutter/material.dart';
import 'package:support_chat/support_chat.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/services/store_service.dart';
import '../../core/services/revenue_cat_service.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/responsive.dart';
import '../../core/services/paywall_config_service.dart';
import '../../core/services/analytics_service.dart';
import 'home_screen.dart';

enum Plan { lifetime, weekly }


class PaywallScreen extends StatefulWidget {
  final String source;
  const PaywallScreen({super.key, this.source = 'onboarding'});

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen>
    with SingleTickerProviderStateMixin {
  Plan selected = Plan.weekly;
  bool showCloseButton = false;

  StoreProduct? _subPackage;
  StoreProduct? _lifetimePackage;
  bool _succeeded = false;

  /// Only promise a free trial to people Apple will actually give one to.
  bool get _trialOffered => _subPackage?.trialEligible == true;
  int get _trialDays => _subPackage?.trialDays ?? 3;
  /// Opened from Open/Share on a result: close and success go back there.
  bool get _fromGate => widget.source == 'feature_gate';
  bool _loading = true;
  late final DateTime _openTime;

  bool get isWeekly => selected == Plan.weekly;
  bool get freeTrialEnabled => isWeekly;

  String get _selectedPlanName => selected == Plan.lifetime ? 'lifetime' : 'weekly';

  @override
  void initState() {
    super.initState();
    AnalyticsService.screenViewed('paywall');
    _openTime = DateTime.now();
    AnalyticsService.paywallViewed(
      source: widget.source,
      version: PaywallConfigService.version,
    );
    _loadOfferings();
    StoreService.isPro.addListener(_onProChanged);
    // Show close button immediately — no fake loading delay
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => showCloseButton = true);
    });
  }

  @override
  void dispose() {
    StoreService.isPro.removeListener(_onProChanged);
    super.dispose();
  }

  void _onProChanged() {
    if (StoreService.isPro.value && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _goSuccess();
      });
    }
  }

  Future<void> _loadOfferings() async {
    setState(() {
      _loading = true;
    });
    try {
      final products = await StoreService.products([
        RevenueCatService.weeklyId,
        RevenueCatService.lifetimeId,
        RevenueCatService.lifetimeAltId,
      ]);
      StoreProduct? find(String id) {
        for (final p in products) {
          if (p.id == id) return p;
        }
        return null;
      }
      if (!mounted) return;
      setState(() {
        _subPackage = find(RevenueCatService.weeklyId);
        _lifetimePackage = find(RevenueCatService.lifetimeId) ??
            find(RevenueCatService.lifetimeAltId);
      });
      final count = (_subPackage != null ? 1 : 0) + (_lifetimePackage != null ? 1 : 0);
      AnalyticsService.paywallOfferingsLoaded(productCount: count);
    } catch (e) {
      AnalyticsService.paywallOfferingsFailed(error: '$e');
      _showError('Failed to load products: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buySelected() async {
    final pkg = (selected == Plan.lifetime) ? _lifetimePackage : _subPackage;
    if (pkg == null) {
      _showError('Selected product unavailable. Please try again later.');
      return;
    }
    AnalyticsService.paywallPurchaseTapped(plan: _selectedPlanName);
    setState(() => _loading = true);
    try {
      final result = await StoreService.purchase(pkg.id);
      if (!mounted) return;
      switch (result) {
        case PurchaseResult.purchased:
          AnalyticsService.paywallPurchaseCompleted(plan: _selectedPlanName);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _goSuccess();
          });
          break;
        case PurchaseResult.cancelled:
          AnalyticsService.paywallPurchaseCancelled(plan: _selectedPlanName);
          break;
        case PurchaseResult.pending:
          _showSnack('Purchase pending…');
          break;
        case PurchaseResult.failed:
          AnalyticsService.paywallPurchaseFailed(plan: _selectedPlanName, error: 'failed');
          _showError('Purchase failed. Please try again.');
          break;
      }
    } catch (e) {
      AnalyticsService.paywallPurchaseFailed(plan: _selectedPlanName, error: '$e');
      _showError('Purchase failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restore() async {
    AnalyticsService.paywallRestoreTapped();
    setState(() => _loading = true);
    try {
      final isPro = await StoreService.restore();
      if (!mounted) return;
      if (isPro) {
        AnalyticsService.paywallRestoreSucceeded();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _goSuccess();
        });
      } else {
        AnalyticsService.paywallRestoreEmpty();
        _showSnack('No previous purchases found.');
      }
    } catch (e) {
      AnalyticsService.paywallRestoreFailed(error: '$e');
      _showError('Restore failed: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _goSuccess() {
    if (_succeeded) return;
    _succeeded = true;
    if (_fromGate && Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
      return;
    }
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'home'),
        builder: (_) => const SupportOverlay(child: HomeScreen()),
      ),
      (route) => false,
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _showError(String msg) {
    _showSnack(msg);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final bool canBuyWeekly = _subPackage != null && !_loading;
    final bool canBuyLifetime = _lifetimePackage != null && !_loading;
    final bool ctaEnabled =
        (selected == Plan.weekly) ? canBuyWeekly : canBuyLifetime;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                bottom: MediaQuery.paddingOf(context).bottom + 24,
              ),
              child: Column(
                children: [
                  const SizedBox(height: 50),
                  Image.asset(
                    'assets/images/paywall_banner.png',
                    height: Responsive.fontSize(context, ratio: 0.18, min: 60, max: 100),
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) {
                      return Icon(
                        Icons.compress,
                        size: Responsive.fontSize(context, ratio: 0.18, min: 60, max: 100),
                        color: AppColors.primary,
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: Responsive.display(context),
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                      children: [
                        const TextSpan(
                          text: 'Compress ',
                          style: TextStyle(
                            color: Colors.white,
                          ),
                        ),
                        const TextSpan(
                          text: 'Any File. No Limits. High Quality.',
                          style: TextStyle(
                            color: Colors.yellow,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),

                  // Fixed Feature Bullets
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const _FeatureRow(
                            icon: Icons.all_inclusive,
                            rich: TextSpan(
                              style:
                                  TextStyle(color: Colors.white, fontSize: 16),
                              children: [
                                TextSpan(text: 'Compress '),
                                TextSpan(
                                  text: 'UNLIMITED',
                                  style: TextStyle(
                                      color: Colors.yellow,
                                      fontWeight: FontWeight.w800),
                                ),
                                TextSpan(text: ' files — no size stress!'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          const _FeatureRow(
                            icon: Icons.high_quality,
                            rich: TextSpan(
                              style:
                                  TextStyle(color: Colors.white, fontSize: 16),
                              children: [
                                TextSpan(text: 'Preserve '),
                                TextSpan(
                                  text: 'QUALITY',
                                  style: TextStyle(
                                      color: Colors.yellow,
                                      fontWeight: FontWeight.w800),
                                ),
                                TextSpan(text: ' without a big size!'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          const _FeatureRow(
                            icon: Icons.tune,
                            rich: TextSpan(
                              style:
                                  TextStyle(color: Colors.white, fontSize: 16),
                              children: [
                                TextSpan(text: 'Choose the compression level that '),
                                TextSpan(
                                  text: 'FITS YOUR NEEDS!',
                                  style: TextStyle(
                                      color: Colors.yellow,
                                      fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                          // Only when a free trial is really offered.
                          if (isWeekly && _trialOffered) ...[
                          const SizedBox(height: 12),
                          const _FeatureRow(
                            icon: Icons.verified_user,
                            rich: TextSpan(
                              style:
                                  TextStyle(color: Colors.white, fontSize: 16),
                              children: [
                                TextSpan(text: 'Try it '),
                                TextSpan(
                                  text: 'FOR FREE',
                                  style: TextStyle(
                                      color: Colors.yellow,
                                      fontWeight: FontWeight.w800),
                                ),
                                TextSpan(text: '. Cancel anytime — '),
                                TextSpan(
                                  text: 'NO RISK AT ALL!',
                                  style: TextStyle(
                                      color: Colors.yellow,
                                      fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Plans (fixed in the binary)
                  _PlanCard(
                    title: PaywallConfigService.version == 'v2' ? PaywallConfigService.v2LifetimeTitle : 'Lifetime Plan',
                    subtitle: _lifetimePackage != null
                        ? '${_lifetimePackage!.displayPrice} for lifetime access'
                        : (PaywallConfigService.version == 'v2' ? PaywallConfigService.v2LifetimeSubtitle : '\$14.99 for lifetime access'),
                    selected: selected == Plan.lifetime,
                    chipText: null,
                    onTap: () {
                      setState(() => selected = Plan.lifetime);
                      AnalyticsService.paywallPlanSelected(plan: 'lifetime');
                    },
                  ),
                  const SizedBox(height: 12),
                  _PlanCard(
                    title: _trialOffered ? '$_trialDays-Day Free Trial' : 'Weekly Plan',
                    subtitle: _subPackage != null
                        ? (_trialOffered
                            ? 'then ${_subPackage!.displayPrice} per week'
                            : '${_subPackage!.displayPrice} per week')
                        : 'Weekly subscription',
                    selected: selected == Plan.weekly,
                    onTap: () {
                      setState(() => selected = Plan.weekly);
                      AnalyticsService.paywallPlanSelected(plan: 'weekly');
                    },
                  ),




                  const SizedBox(height: 20),
                  SizedBox(
                    width: width,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: ctaEnabled ? _buySelected : null,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            selected == Plan.lifetime
                              ? (PaywallConfigService.version == 'v2' ? PaywallConfigService.v2LifetimeButtonText : 'Unlock Now')
                              : (_trialOffered ? 'Start $_trialDays-Day Free Trial' : 'Continue'),
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_right_alt_rounded, size: 35),
                        ],
                      ),
                    ),
                  ),
                  if (selected == Plan.weekly && _trialOffered)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        '✅ NO PAYMENT NOW',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (selected == Plan.weekly && _subPackage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        _trialOffered
                            ? 'After the $_trialDays-day free trial, ${_subPackage!.displayPrice} per week. '
                                'Renews automatically until cancelled. Cancel anytime in Settings › Apple ID › Subscriptions.'
                            : '${_subPackage!.displayPrice} per week. Renews automatically until cancelled. '
                                'Cancel anytime in Settings › Apple ID › Subscriptions.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            TextButton(
                              onPressed: _loading ? null : _restore,
                              child: const Text('Restore',
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 12)),
                            ),
                            const SizedBox(width: 20),
                            TextButton(
                              onPressed: () {
                                AnalyticsService.paywallTermsTapped(type: 'eula');
                                _openUrl('https://sites.google.com/view/xmleula/home');
                              },
                              child: const Text('Terms of Use EULA',
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 12)),
                            ),
                            const SizedBox(width: 20),
                            TextButton(
                              onPressed: () {
                                AnalyticsService.paywallTermsTapped(type: 'privacy');
                                _openUrl('https://alohalabs.ca/privacy.html');
                              },
                              child: const Text('Privacy Policy',
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),

            // Close button — always visible
            if (showCloseButton)
              Padding(
                padding: const EdgeInsets.only(top: 8.0, right: 8.0),
                child: IconButton(
                  onPressed: _loading
                      ? null
                      : () {
                          final timeOnPaywallSec = DateTime.now().difference(_openTime).inSeconds;
                          AnalyticsService.paywallClosed(
                            timeOnPaywallSec: timeOnPaywallSec,
                            selectedPlan: _selectedPlanName,
                            source: widget.source,
                          );
                          if (_fromGate && Navigator.of(context).canPop()) {
                            Navigator.of(context).pop(false);
                            return;
                          }
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(
                              settings: const RouteSettings(name: 'home'),
                              builder: (_) => const SupportOverlay(child: HomeScreen()),
                            ),
                            (route) => false,
                          );
                        },
                  icon: Icon(
                    Icons.cancel_rounded,
                    color: Colors.white.withOpacity(0.85),
                    size: 28,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String? text; // legacy usage
  final InlineSpan? rich; // new rich text with bold/yellow parts
  const _FeatureRow({required this.icon, this.text, this.rich})
      : assert(text != null || rich != null);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 28,
          child: Icon(icon, color: AppColors.primary, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: (rich != null)
              ? Text.rich(rich!)
              : Text(
                  text!,
                  textAlign: TextAlign.left,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String? chipText;
  final bool selected;
  final VoidCallback onTap;
  const _PlanCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.chipText,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = selected ? AppColors.primary : Colors.white.withOpacity(0.18);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: ShapeDecoration(
          color: selected ? Colors.white.withOpacity(0.04) : Colors.transparent,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: borderColor, width: 2),
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          children: [
            // Title + subtitle
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.7), fontSize: 14)),
                ],
              ),
            ),
            if (chipText != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    color: AppColors.primary, borderRadius: BorderRadius.circular(6)),
                child: Text(chipText!,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 12, height: 1)),
              ),
              const SizedBox(width: 10),
            ],
            Icon(selected ? Icons.check_circle : Icons.circle_outlined,
                color: selected ? AppColors.primary : Colors.grey, size: 24),
          ],
        ),
      ),
    );
  }
}
