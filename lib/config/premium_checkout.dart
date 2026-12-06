import 'package:flutter/foundation.dart';

import 'app_brand.dart';

bool googlePlayCheckoutSupported() =>
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.android &&
    AppBrand.current.id == AppBrand.fotoly.id;
