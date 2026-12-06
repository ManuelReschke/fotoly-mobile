import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../models/google_play_subscription.dart';
import 'pixelfox_api_client.dart';

class PlayBillingPurchase {
  PlayBillingPurchase.fromChannel(Map<Object?, Object?> payload)
    : token = payload['token'] as String,
      productIds = (payload['productIds'] as List).cast<String>(),
      pending = payload['pending'] as bool;

  final String token;
  final List<String> productIds;
  final bool pending;

  String get id => sha256.convert(utf8.encode(token)).toString();
}

class GooglePlayBilling {
  const GooglePlayBilling();

  static const _channel = MethodChannel('eu.fotoly/google_play_billing');
  static const _updates = MethodChannel('eu.fotoly/google_play_updates');

  void listenForPurchaseUpdates(void Function()? listener) {
    _updates.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method == 'purchasesUpdated') listener();
            },
    );
  }

  Future<Map<(String, String), String>> prices(
    List<GooglePlayProduct> products,
  ) async {
    if (products.isEmpty) return {};
    final result = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'products',
      {
        'productIds': products
            .map((product) => product.productId)
            .toSet()
            .toList(),
      },
    );
    final expected = {
      for (final product in products)
        (product.productId, product.basePlanId): product.billingPeriod,
    };
    final prices = <(String, String), String>{};
    for (final item in result ?? const []) {
      final id = (item['productId'] as String, item['basePlanId'] as String);
      final period = expected[id];
      if (period != null && period == item['billingPeriod']) {
        prices[id] = item['price'] as String;
      }
    }
    return prices;
  }

  Future<List<PlayBillingPurchase>> purchases() => _purchases('purchases');

  Future<List<PlayBillingPurchase>> buy(
    GooglePlayCheckout checkout,
    GooglePlayProduct product, {
    PlayBillingPurchase? replacement,
  }) => _purchases('buy', {
    'accountId': checkout.accountId,
    'productId': product.productId,
    'basePlanId': product.basePlanId,
    'billingPeriod': product.billingPeriod,
    if (replacement != null) ...{
      'replacementToken': replacement.token,
      'replacementProductId': replacement.productIds.single,
    },
  });

  Future<List<PlayBillingPurchase>> _purchases(
    String method, [
    Map<String, String>? arguments,
  ]) async {
    final result = await _channel.invokeListMethod<Map<Object?, Object?>>(
      method,
      arguments,
    );
    return (result ?? const []).map(PlayBillingPurchase.fromChannel).toList();
  }

  Future<Set<GooglePlayPurchaseStatus>> sync(
    PixelfoxApiClient client,
    List<PlayBillingPurchase> purchases, {
    bool restoring = false,
  }) async {
    final statuses = <GooglePlayPurchaseStatus>{};
    for (final purchase in purchases) {
      try {
        statuses.add(await client.verifyGooglePlayPurchase(purchase.token));
      } on PixelfoxApiException catch (error) {
        // Restoring scans the current Play account, which may contain a
        // subscription for another Fotoly account or an older product.
        if (!restoring || !{400, 403}.contains(error.statusCode)) rethrow;
      }
    }
    return statuses;
  }
}
