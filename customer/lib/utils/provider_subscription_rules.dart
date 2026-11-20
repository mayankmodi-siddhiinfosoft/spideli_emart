/// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS sections 3.5 and
/// 4.2; question 2 answered yes): a customer buys a provider's plan on the
/// website, the F14 way. The app writes `provider_subscription_checkouts/
/// {id}` as a request (the plan, the customer and the payment method, never
/// an amount), opens the website's page for it in the in-app browser F14's
/// top-ups use, and follows the request's status. The website's server
/// prices it, takes the payment (the main wallet at once, or a #92 gateway)
/// and writes the subscription, the payment, the provider's credit and the
/// wallet lines in one transaction: the app never writes
/// `provider_subscriptions`, `provider_subscription_payments`, `wallet` or
/// `wallet_amount`. Unit tested in test/provider_subscriptions_test.dart.
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/provider_subscription_model.dart';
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

/// The checkout request and its status. The website writes the statuses of
/// F14's top-ups (spec 3.5: created, paying, completed, failed,
/// paid_not_credited), so [TopupStatus] reads them.
abstract final class ProviderSubscriptionCheckouts {
  /// The main wallet (`users.wallet_amount`), which the website's server debits.
  static const String wallet = 'wallet';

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

  /// A request's id: `psc_` and a Firestore auto id (spec 3.5).
  static const String idPrefix = 'psc_';

  static String newId(String autoId) => '$idPrefix$autoId';

  /// The request's `source`: made in the app.
  static const String source = 'app';

  /// The request the app creates: exactly these fields. The plan, the
  /// provider, the customer and the method; `regionId` and `sectionId` from
  /// the plan. Never an amount, a currency or a commission: the server works
  /// them out from the plan.
  static Map<String, dynamic> request({required String id, required ProviderSubscriptionPlan plan, required String customerId, required String method}) {
    assert(id.startsWith(idPrefix), 'a psc_ id');
    assert(isMethod(method), 'the wallet or a website gateway');
    return {
      'id': id,
      'planId': plan.id,
      'providerId': plan.providerId,
      'customerId': customerId,
      'method': method,
      'regionId': plan.regionId,
      'sectionId': plan.sectionId,
      'source': source,
      'status': TopupStatus.created.key,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }

  /// The website's page of the request [id] (spec question 2): no website
  /// sign-in, the server checks the request as it checks F14's top-ups.
  static const String pageBase = 'https://spideli.com/provider-subscription/app/';

  static Uri page(String id) => Uri.parse('$pageBase${Uri.encodeComponent(id)}');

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

  /// What "Leave the payment?" says in the browser (a translation key).
  static const String leaveMessage = 'If you already paid, your subscription starts once the payment is confirmed, even if you leave.';

  /// The result's title once the browser closed (translation keys).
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
