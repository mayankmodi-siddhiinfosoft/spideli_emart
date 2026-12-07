/// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3.3; the user's decisions
/// of 1 Dec 2026): tickets are bought on the website, the F14 / #114 way.
/// The app writes `event_checkouts/{id}` as a request (the event, the
/// customer, the method, and per ticket type the quantity and one holder
/// name per ticket, never a price, an amount or a commission), opens the
/// website's page for it in the in-app browser with the customer's Firebase
/// ID token, and follows the request's status. The website's server prices
/// it, takes the payment (the main wallet at once, or a #92 gateway) and
/// writes the order, the tickets and the wallet lines in one transaction.
/// Unit tested in test/events_test.dart.
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/event_model.dart';
import 'package:customer/utils/provider_subscription_rules.dart';

export 'package:customer/utils/provider_subscription_rules.dart' show CheckoutNext;

/// A checkout's status, as the website writes it (spec 3.3).
enum EventCheckoutStatus {
  /// Made by the app, not opened yet.
  created('created'),

  /// At the gateway.
  paying('paying'),

  /// The order and the tickets are written.
  completed('completed'),

  /// A type sold out while the gateway payment ran: no order, the amount is
  /// in the customer's main wallet (`wallet/refund_event_{checkoutId}`).
  refundedSoldOut('refunded_sold_out'),

  /// Not paid (`failureReason`); the customer was not charged.
  failed('failed'),

  /// Paid, but the tickets could not be written: the team finishes it.
  paidNotCredited('paid_not_credited');

  const EventCheckoutStatus(this.key);

  final String key;

  static EventCheckoutStatus? of(Object? key) => values.where((s) => s.key == key).firstOrNull;

  /// Nothing more will happen on the website: the browser can close.
  bool get isFinal => this == completed || this == refundedSoldOut || this == failed || this == paidNotCredited;
}

abstract final class EventCheckouts {
  /// The main wallet (`users.wallet_amount`), which the website's server debits.
  static const String wallet = ProviderSubscriptionCheckouts.wallet;

  /// Every method a request may name, in the order the screen lists them:
  /// the wallet, then the #92 gateways the website runs (as #114).
  static const List<String> methods = ProviderSubscriptionCheckouts.methods;

  static bool isMethod(String? method) => methods.contains(method);

  /// A request's id: `evc_` and a Firestore auto id.
  static const String idPrefix = 'evc_';

  static String newId(String autoId) => '$idPrefix$autoId';

  /// The request's `source`: made in the app.
  static const String source = 'app';

  /// The longest holder name kept (a name printed on a ticket).
  static const int holderNameMax = 80;

  /// The holder names of [quantity] tickets: [names] as typed, trimmed,
  /// cut to [holderNameMax]; one per ticket, [fallback] (the buyer's name)
  /// for a ticket without one.
  static List<String> holderNames(List<String>? names, int quantity, {required String fallback}) => [
        for (int i = 0; i < quantity; i++) _name(names != null && i < names.length ? names[i] : '', fallback),
      ];

  static String _name(String typed, String fallback) {
    final String t = typed.trim().isEmpty ? fallback.trim() : typed.trim();
    return t.length > holderNameMax ? t.substring(0, holderNameMax) : t;
  }

  /// The `items` of a request: one per type of [chosen] with a quantity, in
  /// the event's order of types, with its holder names ([names] by type id,
  /// one per ticket, [holderNames]). Never a name or price of the type: the
  /// server reads them from the event.
  static List<Map<String, dynamic>> items(EventModel event, Map<String, int> chosen, Map<String, List<String>> names, {required String buyerName}) => [
        for (final EventTicketType t in event.ticketTypes)
          if ((chosen[t.id] ?? 0) > 0)
            {
              'ticketTypeId': t.id,
              'quantity': chosen[t.id]!,
              'holderNames': holderNames(names[t.id], chosen[t.id]!, fallback: buyerName),
            },
      ];

  /// The request the app creates (decision of 1 Dec 2026): exactly these
  /// fields. Never a price, an amount, a currency or a commission: the
  /// server re-prices the request from the event.
  static Map<String, dynamic> request({
    required String id,
    required EventModel event,
    required String customerId,
    required String method,
    required Map<String, int> chosen,
    required Map<String, List<String>> names,
    required String buyerName,
  }) {
    assert(id.startsWith(idPrefix), 'an evc_ id');
    assert(isMethod(method), 'the wallet or a website gateway');
    final List<Map<String, dynamic>> list = items(event, chosen, names, buyerName: buyerName);
    return {
      'id': id,
      'eventId': event.id,
      'customerId': customerId,
      'method': method,
      'items': list,
      'quantity': list.fold<int>(0, (n, i) => n + (i['quantity'] as int)),
      'regionId': event.regionId,
      'sectionId': event.sectionId,
      'source': source,
      'status': EventCheckoutStatus.created.key,
      'createdAt': FieldValue.serverTimestamp(),
    };
  }

  /// The website's page of the request [id] (decision of 1 Dec 2026; the web
  /// team builds it, with the ID token check).
  static const String pageBase = 'https://spideli.com/events/app/';

  static Uri page(String id) => Uri.parse('$pageBase${Uri.encodeComponent(id)}');

  /// Whether the website takes an event's payment by the #92 gateway
  /// [method] in the event's region [regionId] and currency [currency]: the
  /// rule of #114 (ProviderSubscriptionCheckouts.gatewayOffered).
  static bool gatewayOffered(String method, Map<String, dynamic>? settings, {required String? regionId, required String? currency}) =>
      ProviderSubscriptionCheckouts.gatewayOffered(method, settings, regionId: regionId, currency: currency);

  /// The methods the customer may choose, in order: the wallet whenever
  /// they are signed in, then each of [gateways]. A guest gets none: they
  /// are asked to sign in first (as #114).
  static List<String> available({required bool signedIn, required Set<String> gateways}) => ProviderSubscriptionCheckouts.available(signedIn: signedIn, gateways: gateways);

  /// Whether a wallet holding [balance] can pay [total] (the server refuses
  /// a short balance: the screen greys the wallet out instead).
  static bool walletCovers(num? balance, num total) => (balance ?? 0) >= total;

  /// The name a method is shown with (as #114).
  static String label(String method) => ProviderSubscriptionCheckouts.label(method);

  static String logo(String method) => ProviderSubscriptionCheckouts.logo(method);

  /// What "Leave the payment?" says in the browser (a translation key).
  static const String leaveMessage = 'If you already paid, your tickets are issued once the payment is confirmed, even if you leave.';

  /// The browser closes on these statuses (FinanceTopupScreen.isFinal).
  static bool isFinalData(Map<String, dynamic>? data) => EventCheckoutStatus.of(data?['status'])?.isFinal == true;

  /// The result's title once the browser closed (translation keys).
  static String title(EventCheckoutStatus? status) => switch (status) {
        EventCheckoutStatus.completed => 'Tickets booked',
        EventCheckoutStatus.refundedSoldOut => 'Sold out meanwhile',
        EventCheckoutStatus.failed || EventCheckoutStatus.created => 'Payment not completed',
        EventCheckoutStatus.paidNotCredited => 'Payment received',
        EventCheckoutStatus.paying => 'Payment in progress',
        null => 'Payment not confirmed',
      };

  /// What [status] means for the customer (translation keys; a failure's
  /// `failureReason`, when the website writes one, is shown apart).
  static String message(EventCheckoutStatus? status) => switch (status) {
        EventCheckoutStatus.completed => 'Your tickets are ready. You will find them in My tickets.',
        EventCheckoutStatus.refundedSoldOut => 'These tickets sold out meanwhile: the amount is back in your wallet.',
        EventCheckoutStatus.failed => 'The payment did not go through. You were not charged.',
        EventCheckoutStatus.paidNotCredited => 'We received your payment; our team is issuing your tickets.',
        EventCheckoutStatus.created => 'The payment was not started.',
        _ => 'If you paid, your tickets will appear in My tickets once the payment is confirmed.',
      };

  /// Where the customer goes once they read the result: My tickets, back to
  /// the event (paid or perhaps paying: never "try again" here, that could
  /// pay twice; read again), or stay on the checkout (not paid).
  static CheckoutNext next(EventCheckoutStatus? status) => switch (status) {
        EventCheckoutStatus.completed => CheckoutNext.showMine,
        EventCheckoutStatus.failed || EventCheckoutStatus.created => CheckoutNext.stay,
        _ => CheckoutNext.close,
      };

  /// The website's reason of a failed checkout, trimmed; null otherwise.
  static String? failureReason(Map<String, dynamic>? data) {
    if (EventCheckoutStatus.of(data?['status']) != EventCheckoutStatus.failed) return null;
    final String r = (data?['failureReason'] ?? '').toString().trim();
    return r.isEmpty ? null : r;
  }
}
