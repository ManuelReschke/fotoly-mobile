/// Website checkout for Premium (`fotoly.eu/pricing`, then Stripe).
///
/// Google Play does not allow this app to send people to that payment page.
/// The buttons stay in the source and are shown only when this returns true.
/// Turn them back on by changing this function. Do not read a server flag,
/// a preference, or a `--dart-define` here.
bool externalPremiumCheckoutEnabled() => false;
