/// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS sections 3.5 and
/// 4.2): how a customer pays for a provider's plan. The website's server
/// prices it, takes the payment (the main wallet at once, or a #92 gateway)
/// and writes the subscription, the payment, the provider's credit and the
/// wallet lines in one transaction: the app never writes
/// `provider_subscriptions`, `provider_subscription_payments`, `wallet` or
/// `wallet_amount`.
///
/// 23 Dec 2026 (the client): the app does not open a spideli.com page to pay
/// (the F14 way of question 2, built here on 20 Nov, is gone): it will call
/// the website's server API, which the web team builds once we confirm it
/// (.qa/specs/APP-PAYMENT-API-PROPOSAL.md). Until it is wired,
/// [ProviderSubscriptionPay.available] is false: Subscribe shows the plan
/// and says paying in the app is coming soon; nothing is written or charged.
/// Unit tested in test/provider_subscriptions_test.dart.
library;

import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';

/// What the subscribe screen does once the customer read the result.
enum CheckoutNext {
  /// Subscribed: on to My provider subscriptions, where it now shows.
  showMine,

  /// Paid, or perhaps paying: back to the provider's page, never "try
  /// again" here (that could pay twice).
  close,

  /// Not paid (failed, or never started): the customer may try again.
  stay,
}

/// The payment methods of a plan and what a purchase's status means. The
/// website's server writes a purchase's statuses on its checkout (spec 3.5:
/// created, paying, completed, failed, paid_not_credited), the statuses of
/// F14's top-ups, so [TopupStatus] reads them.
abstract final class ProviderSubscriptionCheckouts {
  /// The main wallet (`users.wallet_amount`), which the website's server debits.
  static const String wallet = 'wallet';

  /// The ids of the server's checkouts start with it (spec 3.5), and so do
  /// the wallet lines it writes with them (`psc_…_c`, `psc_…_p`).
  static const String checkoutPrefix = 'psc_';

  /// Every method a request may name (spec 3.3 and 3.5), in the order the
  /// screen lists them: the wallet, then the #92 gateways the website runs
  /// (the keys of F14's top-ups).
  static const List<String> methods = [
    wallet,
    FinanceGateways.myCoolPay,
    FinanceGateways.myPvit,
    FinanceGateways.sebpayCm,
    FinanceGateways.sebpayGn,
    FinanceGateways.pispi,
  ];

  static bool isMethod(String? method) => methods.contains(method);

  /// Whether the website takes a plan's payment by the #92 gateway [method]
  /// in the plan's region [regionId] and currency [currency] (spec section 2:
  /// "each #92 gateway on for the plan's region and taking its currency"),
  /// from the gateway's settings document [settings] (`settings/
  /// mycoolpay_settings`…, read whole). The rule of F14's top-ups, which the
  /// same website runs: switched on, `regionIds` empty or naming the region
  /// (FinanceTopups.offeredIn), and the currency one the gateway takes. The
  /// app's own limits on calling a gateway itself (PI-SPI sandbox only) do
  /// not apply.
  static bool gatewayOffered(String method, Map<String, dynamic>? settings, {required String? regionId, required String? currency}) {
    if (!FinanceTopups.isWebsite(method)) return false;
    final FinanceGateway? gateway = FinanceGateways.of(method);
    final String code = (currency ?? '').trim().toUpperCase();
    return gateway != null && FinanceTopups.offeredIn(settings, regionId) && FinanceTopups.takesRegionCurrency(gateway, code.isEmpty ? null : code);
  }

  /// The methods the customer may choose, in order (spec section 2): the
  /// wallet whenever they are signed in, then each of [gateways]
  /// ([gatewayOffered]). A guest gets none: they are asked to sign in first.
  static List<String> available({required bool signedIn, required Set<String> gateways}) => [
        if (signedIn) ...[
          wallet,
          for (final String m in methods)
            if (m != wallet && gateways.contains(m)) m,
        ],
      ];

  /// Whether a wallet holding [balance] can pay [price]. The website's
  /// server refuses a short balance (spec 3.4): the screen greys the wallet
  /// out instead of sending the customer there for nothing.
  static bool walletCovers(num? balance, double price) => (balance ?? 0) >= price;

  /// The name a method is shown with: "Wallet" (a translation key), else
  /// the gateway's brand (never translated).
  static String label(String method) => method == wallet ? 'Wallet' : (FinanceGateways.of(method)?.label ?? method);

  /// The logo a method is shown with, as the app's other checkouts show it.
  static String logo(String method) => method == wallet ? 'assets/images/ic_wallet.png' : (FinanceGateways.of(method)?.logo ?? 'assets/images/ic_wallet.png');

  /// The result's title once the purchase is over (translation keys).
  static String title(TopupStatus? status) => switch (status) {
        TopupStatus.completed => 'Subscribed successfully',
        TopupStatus.failed || TopupStatus.created => 'Payment not completed',
        TopupStatus.paidNotCredited => 'Payment received',
        TopupStatus.paying => 'Payment in progress',
        null => 'Payment not confirmed',
      };

  /// What [status] means for the customer (translation keys; a failure's
  /// `failureReason`, when the website writes one, is shown apart).
  /// `created`: the website never started the payment. `paying`, or no
  /// status read: it may still complete, so the customer is told how.
  static String message(TopupStatus? status) => switch (status) {
        TopupStatus.completed => 'Your subscription is active. You will find it in My provider subscriptions.',
        TopupStatus.failed => 'The payment did not go through. You were not charged.',
        TopupStatus.paidNotCredited => 'We received your payment; our team is recording your subscription.',
        TopupStatus.created => 'The payment was not started.',
        _ => 'If you paid, your subscription starts once the payment is confirmed.',
      };

  /// Where the customer goes once they read the result.
  static CheckoutNext next(TopupStatus? status) => switch (status) {
        TopupStatus.completed => CheckoutNext.showMine,
        TopupStatus.failed || TopupStatus.created => CheckoutNext.stay,
        _ => CheckoutNext.close,
      };
}

/// Paying for a provider's plan in the app (spec 4.2.2), through the
/// website's server API (.qa/specs/APP-PAYMENT-API-PROPOSAL.md). One switch
/// and one call, so wiring the API is a small change: set [available] and
/// [start]. While [available] is false (23 Dec 2026: the API is not built
/// yet) Subscribe shows the plan and "coming soon", and nothing is written
/// or charged.
abstract final class ProviderSubscriptionPay {
  /// Whether the customer can pay for a plan in the app.
  static bool available = false;

  /// Pays [plan] by [method] (a [ProviderSubscriptionCheckouts.methods] key)
  /// through the server API, and returns the purchase's data once it is over
  /// or the customer left it: at least its `status` (spec 3.5), and its
  /// `failureReason` when the server gives one; null when not known yet.
  /// Throws only when the purchase could not be started: nothing was charged.
  /// The API is not wired yet: this throws [UnsupportedError].
  static Future<Map<String, dynamic>?> Function({required ProviderSubscriptionPlan plan, required String method}) start = notWired;

  /// [start] until the API is wired.
  static Future<Map<String, dynamic>?> notWired({required ProviderSubscriptionPlan plan, required String method}) async =>
      throw UnsupportedError('provider_subscription_pay_not_available');

  /// The line the "coming soon" sheet shows (a translation key).
  static const String comingSoon = 'Paying for this subscription in the app is coming soon. Nothing has been charged.';
}

/// The customer's wallet line of a plan paid from the main wallet (spec 3.4):
/// `wallet/psc_…_c`, note "Provider subscription", no `order_id`. It reads
/// "Provider subscription" in the app's language and opens My provider
/// subscriptions, never an order.
abstract final class ProviderSubscriptionWalletLine {
  /// The note the website's server writes, and the line's translation key.
  static const String note = 'Provider subscription';

  static bool isSubscription(WalletTransactionModel line) {
    if ((line.note ?? '').trim() == note) return true;
    final String id = (line.id ?? '').trim();
    return id.startsWith(ProviderSubscriptionCheckouts.checkoutPrefix) && id.endsWith('_c');
  }
}
