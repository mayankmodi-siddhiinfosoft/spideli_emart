import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/event_ticket_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/foundation.dart';

/// Spideli F5 (event tickets), APP-SPEC-F5 section 3.4: the signed-in
/// customer's tickets and the events they belong to. Reads only: the
/// tickets, orders and wallet lines are written by the website's purchase
/// and the admin (section 4), never by the app.
///
/// Firestore reads:
/// - `event_tickets` where `userId == uid` (one equality filter, live);
/// - `events/{eventId}`, once per event while the cache lives (refused once
///   the event is unpublished: then the tickets' order stands in for it);
/// - `event_orders/{orderId}`, once per order: for an event that could not
///   be read (its `eventTitle`, `currency`, `regionId`), and for the region
///   (currency) of a wallet line of an event purchase or refund that carries
///   no `regionId`.
abstract final class EventTicketService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  static const String ticketsCollection = 'event_tickets';
  static const String eventsCollection = 'events';
  static const String ordersCollection = 'event_orders';

  /// The signed-in customer's uid, empty for a guest (tests give their own).
  @visibleForTesting
  static String Function() uidSource = _signedInUid;

  static String _signedInUid() {
    try {
      return FireStoreUtils.getCurrentUid();
    } catch (_) {
      return '';
    }
  }

  static final Map<String, Future<TicketEventInfo?>> _events = {};
  static final Map<String, Future<Map<String, dynamic>?>> _orders = {};

  /// Forget the events and orders read so far (My tickets opens or is
  /// pulled to refresh), so a postponed or canceled event reads as it is now
  /// and a refused or failed read is tried again.
  static void clearCache() {
    _events.clear();
    _orders.clear();
  }

  /// The customer's tickets, live (`event_tickets` where `userId == uid`).
  /// None for a guest.
  static Stream<List<EventTicket>> myTickets() {
    final String uid = uidSource();
    if (uid.isEmpty) return Stream.value(const []);
    return _db.collection(ticketsCollection).where('userId', isEqualTo: uid).snapshots().map((snap) => [for (final d in snap.docs) EventTicket.fromJson(d.data(), id: d.id)]);
  }

  /// `events/{eventId}`, read once and kept until [clearCache]; null when it
  /// is missing or cannot be read. The rules let a customer read an event
  /// only while it is published, so an unpublished event with sold tickets
  /// is refused (permission-denied): that is an unknown event, never an
  /// error, and it is not asked again until the cache is cleared.
  static Future<TicketEventInfo?> eventOf(String eventId) {
    if (eventId.isEmpty) return Future.value(null);
    return _events.putIfAbsent(eventId, () async {
      try {
        final DocumentSnapshot<Map<String, dynamic>> doc = await _db.collection(eventsCollection).doc(eventId).get();
        final Map<String, dynamic>? data = doc.data();
        return data == null ? null : TicketEventInfo.fromJson(data, id: doc.id);
      } catch (e) {
        debugPrint('event tickets: event $eventId not read: ${e is FirebaseException ? e.code : e.runtimeType}');
        return null;
      }
    });
  }

  /// `event_orders/{orderId}` (the buyer may read their own), read once and
  /// kept until [clearCache]; null when it is missing or cannot be read.
  static Future<Map<String, dynamic>?> orderOf(String orderId) {
    final String id = orderId.trim();
    if (!_isOrderId(id)) return Future.value(null);
    return _orders.putIfAbsent(id, () async {
      try {
        return (await _db.collection(ordersCollection).doc(id).get()).data();
      } catch (e) {
        debugPrint('event tickets: order $id not read: ${e is FirebaseException ? e.code : e.runtimeType}');
        return null;
      }
    });
  }

  /// The event of [tickets] (all of one event): `events/{eventId}`, else -
  /// refused (unpublished) or missing - what the tickets' order knows
  /// (`eventTitle`, `currency`, `regionId`; TicketEventInfo.fromOrder: no
  /// date, venue or status), else null.
  static Future<TicketEventInfo?> eventOrOrderOf(String eventId, List<EventTicket> tickets) async {
    final TicketEventInfo? event = await eventOf(eventId);
    if (event != null) return event;
    for (final String orderId in {for (final EventTicket t in tickets) t.orderId}) {
      final Map<String, dynamic>? order = await orderOf(orderId);
      if (order != null) return TicketEventInfo.fromOrder(order, eventId: eventId);
    }
    return null;
  }

  /// The customer's tickets grouped by event, the newest event first
  /// (EventTicketGroup.group), each event read once.
  static Stream<List<EventTicketGroup>> myTicketGroups() {
    return myTickets().asyncMap((tickets) async {
      try {
        // The prices show in the event's region currency.
        await RegionService.ensureLoaded();
      } catch (_) {}
      final Map<String, List<EventTicket>> byEvent = {};
      for (final EventTicket t in tickets) {
        byEvent.putIfAbsent(t.eventId, () => []).add(t);
      }
      final Map<String, TicketEventInfo?> events = {};
      await Future.wait([for (final MapEntry<String, List<EventTicket>> e in byEvent.entries) eventOrOrderOf(e.key, e.value).then((info) => events[e.key] = info)]);
      return EventTicketGroup.group(tickets, events);
    });
  }

  /// The currency of [event]'s prices: its region's when that is the event's
  /// `currency` (or the event names none), else the global one when that is
  /// it, else one made from the code alone ("20000 XAF").
  static CurrencyModel? currencyOf(TicketEventInfo? event) {
    if (event == null) return RegionService.globalCurrency;
    final String code = event.currency;
    final CurrencyModel? region = RegionService.currencyForRegion(event.regionId);
    if (region != null && (code.isEmpty || region.code.toUpperCase() == code)) return region;
    final CurrencyModel? global = RegionService.globalCurrency;
    if (code.isEmpty) return region ?? global;
    if (global != null && global.code.toUpperCase() == code) return global;
    return CurrencyModel(code: code, symbol: code, decimal: _zeroDecimal.contains(code) ? 0 : 2, symbolatright: true, isactive: true);
  }

  /// Currencies shown without decimals.
  static const Set<String> _zeroDecimal = {'XAF', 'XOF', 'GNF', 'RWF', 'UGX', 'KMF', 'BIF', 'DJF', 'JPY', 'KRW', 'VND', 'CLP', 'PYG', 'MGA'};

  /// orderId -> regionId of the event wallet lines in [lines] that carry no
  /// `regionId` (`event_orders/{orderId}`, read once each). A line whose
  /// order id is a checkout (`refund_event_{checkoutId}`) or unreadable is
  /// left out, so it keeps the wallet's usual currency.
  static Future<Map<String, String>> walletOrderRegions(Iterable<WalletTransactionModel> lines) async {
    final Set<String> ids = {
      for (final WalletTransactionModel l in lines)
        if ((l.regionId ?? '').isEmpty && EventWalletLine.isEvent(l) && _isOrderId(l.orderId)) l.orderId!.trim(),
    };
    final Map<String, String> out = {};
    await Future.wait([
      for (final String id in ids)
        orderOf(id).then((data) {
          final String region = EventData.str(data?['regionId']);
          if (region.isNotEmpty) out[id] = region;
        }),
    ]);
    return out;
  }

  /// An event order id: not empty, and not a checkout (`evc_...`, which has
  /// no order: a sold-out refund).
  static bool _isOrderId(String? id) {
    final String v = (id ?? '').trim();
    return v.isNotEmpty && v != 'null' && !v.startsWith('evc_');
  }

  @visibleForTesting
  static void resetForTest() {
    clearCache();
    uidSource = _signedInUid;
  }
}
