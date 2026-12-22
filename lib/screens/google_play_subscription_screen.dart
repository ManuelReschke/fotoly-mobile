import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_brand.dart';
import '../l10n/l10n_scope.dart';
import '../models/google_play_subscription.dart';
import '../models/upload_size_policy.dart';
import '../services/auth_service.dart';
import '../services/google_play_billing.dart';
import '../services/pixelfox_api_client.dart';

void openGooglePlaySubscriptions(
  BuildContext context, {
  HigherUploadPlan? minimumPlan,
}) {
  final auth = context.read<AuthService>();
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) =>
          GooglePlaySubscriptionScreen(auth: auth, minimumPlan: minimumPlan),
    ),
  );
}

class GooglePlaySubscriptionScreen extends StatefulWidget {
  const GooglePlaySubscriptionScreen({
    super.key,
    required this.auth,
    this.minimumPlan,
  });

  final AuthService auth;
  final HigherUploadPlan? minimumPlan;

  @override
  State<GooglePlaySubscriptionScreen> createState() =>
      _GooglePlaySubscriptionScreenState();
}

class _GooglePlaySubscriptionScreenState
    extends State<GooglePlaySubscriptionScreen> {
  final _billing = const GooglePlayBilling();
  GooglePlayCatalog? _catalog;
  PlayBillingPurchase? _replacement;
  Map<(String, String), String> _prices = {};
  bool _busy = false;
  bool _unavailable = false;
  late final _userId = widget.auth.profile?.id;
  late final _apiKey = widget.auth.apiKey;
  late final _accessToken = widget.auth.accessToken;

  bool get _sameAccount =>
      mounted &&
      _userId != null &&
      widget.auth.profile?.id == _userId &&
      widget.auth.apiKey == _apiKey &&
      widget.auth.accessToken == _accessToken;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _run(Future<void> Function(PixelfoxApiClient) task) async {
    if (_busy || !_sameAccount) return;
    final client = widget.auth.client;
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await task(client);
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load(
    PixelfoxApiClient client, {
    bool showRestoreResult = false,
    Set<GooglePlayPurchaseStatus>? syncedStatus,
  }) async {
    final s = context.l10nRead;
    try {
      final purchases = await _billing.purchases();
      if (!_sameAccount) return;
      final statuses =
          syncedStatus ??
          await _billing.sync(client, purchases, restoring: true);
      if (!_sameAccount) return;
      if (statuses.isNotEmpty) await widget.auth.refreshProfile(silent: true);
      if (!_sameAccount) return;
      final catalog = await client.getGooglePlayCatalog();
      final prices = await _billing.prices(catalog.products);
      if (!_sameAccount) return;
      setState(() {
        _catalog = catalog;
        _prices = prices;
        _replacement = purchases
            .where(
              (purchase) =>
                  purchase.id == catalog.replacementId &&
                  purchase.productIds.length == 1 &&
                  !purchase.pending,
            )
            .firstOrNull;
        _unavailable = false;
      });
      if (showRestoreResult ||
          statuses.contains(GooglePlayPurchaseStatus.pending)) {
        _showResult(statuses, restored: true);
      }
    } catch (_) {
      if (!_sameAccount) return;
      setState(() => _unavailable = true);
      if (showRestoreResult) _message(s.playVerificationFailed);
    }
  }

  Future<void> _buy(GooglePlayProduct product) => _run((client) async {
    final s = context.l10nRead;
    final previousReplacementId = _catalog?.replacementId;
    await _load(client);
    if (!_sameAccount) return;
    if (_unavailable) {
      _message(s.playVerificationFailed);
      return;
    }
    final catalog = _catalog;
    final selectable = catalog?.products.any(
      (candidate) =>
          candidate.productId == product.productId &&
          candidate.basePlanId == product.basePlanId,
    );
    if (catalog == null ||
        selectable != true ||
        catalog.replacementId != previousReplacementId ||
        (catalog.replacementId != null && _replacement == null) ||
        !_prices.containsKey((product.productId, product.basePlanId))) {
      _message(s.playCheckoutChanged);
      return;
    }

    GooglePlayCheckout? checkout;
    var keepCheckout = false;
    var purchased = false;
    try {
      checkout = await client.beginGooglePlayCheckout(
        product,
        replacementId: catalog.replacementId,
      );
      if (!_sameAccount) return;
      final purchases = await _billing.buy(
        checkout,
        product,
        replacement: _replacement,
      );
      if (purchases.isEmpty) return;
      purchased = true;
      if (!_sameAccount) return;
      final statuses = await _billing.sync(client, purchases);
      if (!_sameAccount) return;
      keepCheckout = statuses.contains(GooglePlayPurchaseStatus.pending);
      _showResult(statuses);
      await _load(client, syncedStatus: statuses);
    } on PlatformException catch (error) {
      keepCheckout = purchased;
      if (!_sameAccount) return;
      if (error.code == 'already_owned') {
        await _load(client, showRestoreResult: true);
      } else {
        if (error.code != 'not_started') setState(() => _unavailable = true);
        _message(s.playPurchaseFailed);
      }
    } on PixelfoxApiException catch (error) {
      // A charged purchase whose verification failed must keep the
      // reservation so the next tap cannot start a second Play purchase.
      keepCheckout = purchased;
      if (!_sameAccount) return;
      if (checkout == null && error.statusCode == 409) {
        await _load(client);
        if (_sameAccount) _message(s.playCheckoutChanged);
      } else {
        setState(() => _unavailable = true);
        _message(s.playVerificationFailed);
      }
    } catch (_) {
      keepCheckout = purchased;
      if (!_sameAccount) return;
      setState(() => _unavailable = true);
      _message(s.playVerificationFailed);
    } finally {
      final current = checkout;
      if (current != null && !keepCheckout) {
        await _releaseCheckout(client, current);
      }
    }
  });

  Future<void> _releaseCheckout(
    PixelfoxApiClient client,
    GooglePlayCheckout checkout,
  ) async {
    try {
      await client.releaseGooglePlayCheckout(checkout.id);
    } catch (_) {
      // The server expires abandoned checkout reservations.
    }
  }

  void _showResult(
    Set<GooglePlayPurchaseStatus> statuses, {
    bool restored = false,
  }) {
    final s = context.l10nRead;
    if (statuses.contains(GooglePlayPurchaseStatus.duplicate)) {
      _message(s.playDuplicate);
    } else if (statuses.contains(GooglePlayPurchaseStatus.active)) {
      _message(restored ? s.playRestored : s.playActivated);
    } else if (statuses.contains(GooglePlayPurchaseStatus.pending)) {
      _message(s.playPending);
    } else {
      _message(restored ? s.playNothingToRestore : s.playVerificationFailed);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _manage() async {
    final url = Uri.https('play.google.com', '/store/account/subscriptions', {
      'package': AppBrand.fotoly.androidApplicationId,
    });
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) _message(context.l10nRead.playManageFailed);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final catalog = _catalog;
    final replacementMissing =
        catalog?.replacementId != null && _replacement == null;
    final products = [
      if (!_unavailable && !replacementMissing && catalog != null)
        for (final product in catalog.products)
          if ((widget.minimumPlan != HigherUploadPlan.premiumMax ||
                  product.plan == 'premium_max') &&
              _prices.containsKey((product.productId, product.basePlanId)))
            product,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.playSubscriptions)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_unavailable ||
              replacementMissing ||
              (catalog != null && !catalog.hasSubscription && products.isEmpty))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                replacementMissing ? s.playUpgradeAccount : s.playUnavailable,
              ),
            ),
          for (final plan in ['premium', 'premium_max'])
            if (products.any((product) => product.plan == plan))
              Card(
                child: Column(
                  children: [
                    ListTile(
                      title: Text(
                        plan == 'premium' ? 'Premium' : 'Premium Max',
                      ),
                      subtitle: Text(
                        plan == 'premium'
                            ? s.playPremiumLimits
                            : s.playPremiumMaxLimits,
                      ),
                    ),
                    for (final product in products.where((p) => p.plan == plan))
                      ListTile(
                        title: Text(
                          product.interval == 'year'
                              ? s.playYearly(
                                  _prices[(
                                    product.productId,
                                    product.basePlanId,
                                  )]!,
                                )
                              : s.playMonthly(
                                  _prices[(
                                    product.productId,
                                    product.basePlanId,
                                  )]!,
                                ),
                        ),
                        trailing: FilledButton(
                          onPressed: _busy ? null : () => _buy(product),
                          child: Text(
                            catalog?.replacementId == null
                                ? s.playSubscribe
                                : s.playUpgrade,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          if (products.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(s.playAutoRenew),
          ],
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.restore),
            title: Text(s.playRestore),
            onTap: _busy
                ? null
                : () =>
                      _run((client) => _load(client, showRestoreResult: true)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.open_in_new),
            title: Text(s.playManage),
            onTap: _manage,
          ),
        ],
      ),
    );
  }
}
