import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/wallet_transaction_model.dart';

/// Spideli F5 (event tickets), APP-SPEC-F5 section 2.5: one ticket of a
/// purchase, `event_tickets/{ticketId}`, written only by the website's
/// purchase (never by the app). Read tolerantly: a missing or odd field never
/// throws.
class EventTicket {
  final String id;
  final String orderId;
  final String eventId;
  final String ticketTypeId;
  final String ticketTypeName;
  final double price;
  final String userId;
  final String holderName;
  final String code;
  final String qrValue;

  /// "valid", "used", "refunded" or "canceled" (lower case, trimmed; empty
  /// reads as "valid").
  final String status;
  final DateTime? usedAt;
  final String usedBy;
  final DateTime? createdAt;

  const EventTicket({
    required this.id,
    this.orderId = '',
    this.eventId = '',
    this.ticketTypeId = '',
    this.ticketTypeName = '',
    this.price = 0,
    this.userId = '',
    this.holderName = '',
    this.code = '',
    this.qrValue = '',
    this.status = 'valid',
    this.usedAt,
    this.usedBy = '',
    this.createdAt,
  });

  factory EventTicket.fromJson(Map<String, dynamic> json, {String? id}) {
    final String ownId = EventData.str(json['id']);
    final String status = EventData.str(json['status']).toLowerCase();
    return EventTicket(
      id: ownId.isNotEmpty ? ownId : (id ?? ''),
      orderId: EventData.str(json['orderId']),
      eventId: EventData.str(json['eventId']),
      ticketTypeId: EventData.str(json['ticketTypeId']),
      ticketTypeName: EventData.str(json['ticketTypeName']),
      price: EventData.number(json['price']),
      userId: EventData.str(json['userId']),
      holderName: EventData.str(json['holderName']),
      code: EventData.str(json['code']),
      qrValue: EventData.str(json['qrValue']),
      status: status.isEmpty ? 'valid' : status,
      usedAt: EventData.date(json['usedAt']),
      usedBy: EventData.str(json['usedBy']),
      createdAt: EventData.date(json['createdAt']),
    );
  }

  /// What the QR code holds: `qrValue`, or the same text built from the id
  /// and the code ("SPDEVT:" + id + ":" + code, section 2.5) when a ticket
  /// carries no `qrValue`. Empty when there is nothing to scan.
  String get scanValue {
    if (qrValue.isNotEmpty) return qrValue;
    if (id.isEmpty || code.isEmpty) return '';
    return 'SPDEVT:$id:$code';
  }
}

/// The fields of `events/{eventId}` a ticket shows (section 2.3).
class TicketEventInfo {
  final String id;
  final String title;
  final DateTime? startAt;
  final DateTime? endAt;
  final String venueName;
  final String venueAddress;

  /// IANA zone the dates were typed in ("Africa/Douala").
  final String timezone;

  /// "XAF": the event's prices are in it.
  final String currency;
  final String regionId;

  /// "active" (scheduled), "postponed" or "canceled".
  final String status;
  final String statusNote;

  /// Read from the tickets' order (`event_orders/{orderId}`) because the
  /// event itself could not be read (unpublished, so refused, or deleted):
  /// a title, currency and region only, no date, venue or status.
  final bool fromOrder;

  const TicketEventInfo({
    required this.id,
    this.title = '',
    this.startAt,
    this.endAt,
    this.venueName = '',
    this.venueAddress = '',
    this.timezone = '',
    this.currency = '',
    this.regionId = '',
    this.status = 'active',
    this.statusNote = '',
    this.fromOrder = false,
  });

  /// What an order knows of its event (section 2.5: `eventTitle`,
  /// `currency`, `regionId`), for an event that could not be read.
  factory TicketEventInfo.fromOrder(Map<String, dynamic> order, {required String eventId}) {
    final String id = eventId.isNotEmpty ? eventId : EventData.str(order['eventId']);
    return TicketEventInfo(
      id: id,
      title: EventData.str(order['eventTitle']),
      currency: EventData.str(order['currency']).toUpperCase(),
      regionId: EventData.str(order['regionId']),
      fromOrder: true,
    );
  }

  factory TicketEventInfo.fromJson(Map<String, dynamic> json, {String? id}) {
    final String ownId = EventData.str(json['id']);
    final String status = EventData.str(json['status']).toLowerCase();
    return TicketEventInfo(
      id: ownId.isNotEmpty ? ownId : (id ?? ''),
      title: EventData.str(json['title']),
      startAt: EventData.date(json['startAt']),
      endAt: EventData.date(json['endAt']),
      venueName: EventData.str(json['venueName']),
      venueAddress: EventData.str(json['venueAddress']),
      timezone: EventData.str(json['timezone']),
      currency: EventData.str(json['currency']).toUpperCase(),
      regionId: EventData.str(json['regionId']),
      status: status.isEmpty ? 'active' : status,
      statusNote: EventData.str(json['statusNote']),
    );
  }

  bool get isCanceled => status == 'canceled' || status == 'cancelled';
  bool get isPostponed => status == 'postponed';

  /// "Venue name, address" (either alone when the other is empty).
  String get venue => [venueName, venueAddress].where((s) => s.isNotEmpty).join(', ');
}

/// How a ticket shows (section 3.4).
enum EventTicketState { valid, used, refunded, canceled, eventCanceled, other }

/// The display rules of one ticket: a valid ticket shows its QR code and its
/// code; a used one "Used" with the time; a refunded or canceled one its
/// status; every ticket of a canceled event "Canceled - refunded to your
/// wallet" (the admin refunds every paid order when it cancels). A
/// postponed event keeps its tickets valid and shows the event's note.
class EventTicketView {
  final EventTicketState state;

  /// The language key of the status ("Valid", "Used", ...); for a status the
  /// app does not know, that status as written.
  final String statusKey;

  /// The event is postponed: the note shows, the ticket stays valid.
  final bool postponed;

  /// The event's `statusNote` (empty when there is none).
  final String note;

  const EventTicketView._(this.state, this.statusKey, {this.postponed = false, this.note = ''});

  static const String canceledEventKey = 'Canceled - refunded to your wallet';

  /// A QR code and the code show only for a valid ticket.
  bool get showQr => state == EventTicketState.valid;

  factory EventTicketView.of(EventTicket ticket, TicketEventInfo? event) {
    final String note = event?.statusNote ?? '';
    if (event != null && event.isCanceled) return EventTicketView._(EventTicketState.eventCanceled, canceledEventKey, note: note);
    final bool postponed = event?.isPostponed ?? false;
    switch (ticket.status) {
      case 'valid':
        return EventTicketView._(EventTicketState.valid, 'Valid', postponed: postponed, note: note);
      case 'used':
        return EventTicketView._(EventTicketState.used, 'Used', postponed: postponed, note: note);
      case 'refunded':
        return EventTicketView._(EventTicketState.refunded, 'Refunded', note: note);
      case 'canceled':
      case 'cancelled':
        return EventTicketView._(EventTicketState.canceled, 'Canceled', note: note);
      default:
        final String s = ticket.status;
        return EventTicketView._(EventTicketState.other, s.isEmpty ? s : s[0].toUpperCase() + s.substring(1), note: note);
    }
  }
}

/// The tickets of one event, as My tickets lists them.
class EventTicketGroup {
  final String eventId;

  /// `events/{eventId}`; when that could not be read (unpublished, so
  /// refused; deleted; offline) what the tickets' order knows
  /// (TicketEventInfo.fromOrder); null when neither could be read.
  final TicketEventInfo? event;
  final List<EventTicket> tickets;

  const EventTicketGroup({required this.eventId, required this.event, required this.tickets});

  /// The event's title; empty for an event that could not be read.
  String get title => event?.title ?? '';

  /// The newest event first: by the event's start, then (an event not read,
  /// or without a date) by its newest ticket, after the dated events. Within an event, the newest
  /// purchase first and a purchase's tickets in their order (`evt_x_1`,
  /// `evt_x_2`, ... `evt_x_10`).
  static List<EventTicketGroup> group(List<EventTicket> tickets, Map<String, TicketEventInfo?> events) {
    final Map<String, List<EventTicket>> byEvent = {};
    for (final EventTicket t in tickets) {
      byEvent.putIfAbsent(t.eventId, () => []).add(t);
    }
    final List<EventTicketGroup> groups = [
      for (final MapEntry<String, List<EventTicket>> e in byEvent.entries) EventTicketGroup(eventId: e.key, event: events[e.key], tickets: e.value..sort(_ticketOrder)),
    ];
    groups.sort(_groupOrder);
    return groups;
  }

  DateTime? get _newestTicket {
    DateTime? newest;
    for (final EventTicket t in tickets) {
      final DateTime? c = t.createdAt;
      if (c != null && (newest == null || c.isAfter(newest))) newest = c;
    }
    return newest;
  }

  static int _groupOrder(EventTicketGroup a, EventTicketGroup b) {
    final DateTime? sa = a.event?.startAt, sb = b.event?.startAt;
    if (sa != null && sb != null && sa != sb) return sb.compareTo(sa);
    if (sa != null && sb == null) return -1;
    if (sa == null && sb != null) return 1;
    final DateTime? na = a._newestTicket, nb = b._newestTicket;
    if (na != null && nb != null && na != nb) return nb.compareTo(na);
    if (na != null && nb == null) return -1;
    if (na == null && nb != null) return 1;
    return a.eventId.compareTo(b.eventId);
  }

  static int _ticketOrder(EventTicket a, EventTicket b) {
    final DateTime? ca = a.createdAt, cb = b.createdAt;
    if (ca != null && cb != null && ca != cb) return cb.compareTo(ca);
    if (a.orderId != b.orderId) return b.orderId.compareTo(a.orderId);
    return _naturalCompare(a.id, b.id);
  }

  /// "evt_x_2" before "evt_x_10".
  static int _naturalCompare(String a, String b) {
    final RegExp tail = RegExp(r'^(.*?)(\d+)$');
    final RegExpMatch? ma = tail.firstMatch(a), mb = tail.firstMatch(b);
    if (ma != null && mb != null && ma.group(1) == mb.group(1)) {
      final int na = int.parse(ma.group(2)!), nb = int.parse(mb.group(2)!);
      if (na != nb) return na.compareTo(nb);
    }
    return a.compareTo(b);
  }
}

/// The main wallet's event lines (sections 2.5 and 3.3): "Event tickets" (a
/// purchase by wallet: isTopUp false, `order_id` the event order) and "Event
/// tickets refunded" (isTopUp true, serviceType "event-service", id
/// `refund_event_{orderId}` or `refund_event_{checkoutId}`). Their order ids
/// are event orders or checkouts, never a food, store, ride or parcel order.
abstract final class EventWalletLine {
  static const String purchaseKey = 'Event tickets';
  static const String refundKey = 'Event tickets refunded';
  static const String serviceType = 'event-service';

  /// A line of an event purchase or refund.
  static bool isEvent(WalletTransactionModel line) {
    if ((line.serviceType ?? '').trim().toLowerCase() == serviceType) return true;
    if ((line.id ?? '').startsWith('refund_event_')) return true;
    final String note = (line.note ?? '').trim();
    if (note == purchaseKey || note == refundKey) return true;
    final String orderId = (line.orderId ?? '').trim();
    return orderId.startsWith('evo_') || orderId.startsWith('evc_');
  }

  /// The language key of an event line's title, null for any other line
  /// (which keeps its own note).
  static String? labelKey(WalletTransactionModel line) {
    if (!isEvent(line)) return null;
    return line.isTopup == true ? refundKey : purchaseKey;
  }

  /// The title of any wallet line, before translation: an event line's own
  /// label, else the line's note as it always read.
  static String titleKey(WalletTransactionModel line) => labelKey(line) ?? line.note.toString();
}

/// Tolerant readers for the event documents.
abstract final class EventData {
  static String str(Object? v) => v == null ? '' : v.toString().trim();

  static double number(Object? v) {
    if (v is num) return v.toDouble();
    if (v == null) return 0;
    final String s = v.toString().replaceAll(RegExp(r'[\s  ,]'), '');
    return double.tryParse(s) ?? 0;
  }

  /// A Timestamp, a DateTime, milliseconds, an ISO text or `{_seconds}` /
  /// `{seconds}` (a timestamp as JSON); null for anything else.
  static DateTime? date(Object? v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
    if (v is String) return DateTime.tryParse(v.trim());
    if (v is Map) {
      final Object? s = v['_seconds'] ?? v['seconds'];
      if (s is num) return DateTime.fromMillisecondsSinceEpoch((s * 1000).toInt());
    }
    return null;
  }
}
