import 'dart:convert';

import 'package:customer/utils/on_demand_push.dart';

/// Where a tapped push takes the customer (besides `delivery_otp`, which
/// `DeliveryCodePush` handles). [onDemandBooking] is the booking details
/// screen of the push's `orderId`; [onDemandBookings] the bookings list, for
/// a booking push without a usable `orderId`. Spideli Commodities (spec
/// 3.7): [commoditiesItem] the post of the push's `itemId`,
/// [commoditiesPosts] My Commodities' My posts, [commoditiesDeals] its My
/// deals (on the push's `dealId`). Spideli Travel (spec 3.6): [travelTicket]
/// the ticket of the push's `bookingId`, [travelTickets] My bus tickets.
enum PushTapTarget {
  supportChat,
  storeInbox,
  driverInbox,
  providerInbox,
  workerInbox,
  onDemandBooking,
  onDemandBookings,
  propertyRequests,
  rent,
  commoditiesItem,
  commoditiesPosts,
  commoditiesDeals,
  travelTicket,
  travelTickets,
}

/// The pure parts of handling a received push: reading its payload and
/// deciding what to show or open. No Firebase, so it is unit tested.
abstract final class PushTap {
  /// The data map of a local notification's payload (`jsonEncode(message.data)`).
  /// Anything unreadable gives an empty map instead of throwing.
  static Map<String, dynamic> decodePayload(String? payload) {
    if (payload == null || payload.trim().isEmpty) return const {};
    try {
      final Object? decoded = jsonDecode(payload);
      if (decoded is Map) return decoded.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      // Not JSON: nothing to route on.
    }
    return const {};
  }

  /// A string field of a push payload, '' when absent.
  static String field(Map<String, dynamic> data, String key) {
    final Object? value = data[key];
    if (value == null) return '';
    final String text = value.toString().trim();
    return text.toLowerCase() == 'null' ? '' : text;
  }

  /// The Spideli Commodities notices (spec 3.7). The server saves them in
  /// `users/{uid}/notifications` itself; the app sends none.
  static const Set<String> commoditiesTypes = {
    'com_item_published',
    'com_item_refused',
    'com_item_status',
    'com_deal_to_pay',
    'com_deal_paid',
    'com_new_interest',
  };

  /// The Spideli Travel notices (spec 3.6). The server saves them in
  /// `users/{uid}/notifications` itself; the app sends none.
  static const Set<String> travelTypes = {
    'tr_ticket_booked',
    'tr_ticket_changed',
    'tr_departure_cancelled',
  };

  /// Whether [type] is a Spideli Travel notice (`tr_…`: the server saves
  /// every one of them, design T-D10).
  static bool isTravelType(String type) => type.startsWith('tr_');

  /// A document id field of a push payload: '' when absent, or when it is
  /// not a document id (isDocId: a '/' would name another path).
  static String docId(Map<String, dynamic> data, String key) {
    final String id = field(data, key);
    return isDocId(id) ? id : '';
  }

  /// Whether [id] can be a Firestore document id: not empty, no '/', not
  /// '.' or '..', not a reserved `__…__` id (Firestore refuses those, and a
  /// screen would show "could not load" instead of "not available").
  static bool isDocId(String id) =>
      id.isNotEmpty && !id.contains('/') && id != '.' && id != '..' && !(id.length >= 4 && id.startsWith('__') && id.endsWith('__'));

  /// The screen a tap opens, or null for "just open the app".
  static PushTapTarget? targetOf(Map<String, dynamic> data) {
    final String type = field(data, 'type');
    if (type == 'admin_chat') return PushTapTarget.supportChat;
    if (type == 'orderChat' || type == 'chat') {
      switch (field(data, 'chatType').toLowerCase()) {
        case 'vendor':
        case 'store':
        case 'restaurant':
          return PushTapTarget.storeInbox;
        case 'provider':
          return PushTapTarget.providerInbox;
        case 'worker':
          return PushTapTarget.workerInbox;
        default:
          return PushTapTarget.driverInbox;
      }
    }
    // Spideli Real Estate (spec 4.5): a request was moved or answered.
    if (type == 're_request_update') return PushTapTarget.propertyRequests;
    // RE5 3.5: a rent is due soon, or late (data rentId, leaseId).
    if (type == 're_rent_reminder' || type == 're_rent_late') return PushTapTarget.rent;
    // Spideli Commodities (spec 3.7; design D11): a deal opens My deals, a
    // post the post; without a usable id, the list it belongs to.
    if (commoditiesTypes.contains(type)) {
      if (docId(data, 'dealId').isNotEmpty) return PushTapTarget.commoditiesDeals;
      if (docId(data, 'itemId').isNotEmpty) return PushTapTarget.commoditiesItem;
      return type.startsWith('com_deal_') ? PushTapTarget.commoditiesDeals : PushTapTarget.commoditiesPosts;
    }
    // Spideli Travel (spec 3.6; design T-D10): the ticket of `bookingId`,
    // else My bus tickets.
    if (travelTypes.contains(type)) {
      return docId(data, 'bookingId').isNotEmpty ? PushTapTarget.travelTicket : PushTapTarget.travelTickets;
    }
    // On-demand booking (`type: provider_order`, or an on-demand event).
    if (OnDemandPush.isOnDemand(data)) {
      return OnDemandPush.orderIdOf(data) != null ? PushTapTarget.onDemandBooking : PushTapTarget.onDemandBookings;
    }
    return null;
  }

  /// Title and body of a push the app shows itself (Android, foreground):
  /// the notification's own text (from the sender's `dynamic_notification`
  /// template), else `title` / `body` data keys. Null when there is nothing
  /// to show — the app never supplies notification text of its own.
  static ({String? title, String? body})? displayText({
    String? title,
    String? body,
    Map<String, dynamic> data = const {},
  }) {
    String? clean(String? s) => (s == null || s.trim().isEmpty) ? null : s;
    final String? t = clean(title) ?? clean(field(data, 'title'));
    final String? b = clean(body) ?? clean(field(data, 'body'));
    if (t == null && b == null) return null;
    return (title: t, body: b);
  }

  /// A notification id per message, so a second push does not replace the
  /// first one in the shade (they all used id 0).
  static int notificationId(String? messageId, {DateTime? now}) {
    final String id = messageId?.trim() ?? '';
    if (id.isNotEmpty) return id.hashCode & 0x7fffffff;
    return ((now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000) & 0x7fffffff;
  }
}
