class GooglePlayProduct {
  GooglePlayProduct.fromJson(Map<String, dynamic> json)
    : productId = json['product_id'] as String,
      basePlanId = json['base_plan_id'] as String,
      plan = json['plan'] as String,
      interval = json['interval'] as String;

  final String productId;
  final String basePlanId;
  final String plan;
  final String interval;

  String get billingPeriod => interval == 'year' ? 'P1Y' : 'P1M';
}

class GooglePlayCatalog {
  GooglePlayCatalog.fromJson(Map<String, dynamic> json)
    : accountId = json['account_id'] as String,
      hasSubscription = json['has_subscription'] as bool,
      replacementId = json['replacement_id'] as String?,
      products = (json['products'] as List)
          .map(
            (item) => GooglePlayProduct.fromJson(item as Map<String, dynamic>),
          )
          .toList();

  final String accountId;
  final bool hasSubscription;
  final String? replacementId;
  final List<GooglePlayProduct> products;
}

class GooglePlayCheckout {
  GooglePlayCheckout.fromJson(Map<String, dynamic> json)
    : id = json['checkout_id'] as String,
      accountId = json['account_id'] as String;

  final String id;
  final String accountId;
}

enum GooglePlayPurchaseStatus { active, pending, inactive, duplicate }
