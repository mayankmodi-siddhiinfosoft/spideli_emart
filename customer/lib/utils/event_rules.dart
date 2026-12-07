/// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS): the rules of an Event section's
/// events, as the website and the admin apply them: the status the customer
/// sees (section 2.3, the numbered rule), which events are listed (3.1), the
/// quantity box (3.2), and the event's dates in its own time zone. Pure: unit
/// tested in test/events_test.dart.
library;

import 'package:customer/models/event_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// The Event section (`sections.serviceTypeFlag`, spec 2.1).
abstract final class EventSection {
  static const String flag = 'event-service';

  static bool isEvent(SectionModel? section) => (section?.serviceTypeFlag ?? '').trim().toLowerCase() == flag;
}

/// The status the customer sees (spec 2.3; the admin shows the same).
enum EventStatus {
  canceled('Canceled'),
  postponed('Postponed'),
  ended('Ended'),
  soldOut('Sold out'),
  almostSoldOut('Almost sold out'),
  available('Available');

  const EventStatus(this.label);

  /// Its translation key.
  final String label;

  /// Tickets can be bought (spec 2.3: "only when the status is Available or
  /// Almost sold out").
  bool get canBuy => this == available || this == almostSoldOut;
}

/// What is wrong with a choice of tickets, while Pay stays disabled.
enum EventChoiceProblem {
  /// No ticket chosen yet.
  empty,

  /// More than `maxPerOrder` tickets in all.
  overTotal,

  /// More of a type than are left (the event changed meanwhile).
  overLeft,

  /// A type that is no longer on sale.
  notOnSale,

  /// The event cannot be bought (canceled, postponed, ended, sold out).
  notBuyable,
}

abstract final class EventRules {
  /// Whether [type] is on sale (spec 2.3): `isActive != false` and
  /// `sold < quantity`.
  static bool onSale(EventTicketType type) => type.isActive && type.sold < type.quantity;

  /// Whether [event] is over at [now]: its `endAt`, or its `startAt` when it
  /// has no end, is past. An event without any date is not over.
  static bool isEnded(EventModel event, DateTime now) {
    final DateTime? last = event.endAt ?? event.startAt;
    return last != null && last.isBefore(now);
  }

  /// "Almost sold out" from this many tickets left: max(1, ceil(total x 10 %)),
  /// in whole numbers (30 x 0.1 is 3.0000000000000004 in floating point).
  static int almostSoldOutFrom(int total) {
    final int tenth = total <= 0 ? 0 : (total + 9) ~/ 10;
    return tenth < 1 ? 1 : tenth;
  }

  /// The status of [event] at [now] (spec 2.3, in this order):
  /// 1. canceled, postponed (show `statusNote`);
  /// 2. ended;
  /// 3. over the types with `isActive != false`: none left = sold out; at most
  ///    [almostSoldOutFrom] left = almost sold out; else available.
  static EventStatus status(EventModel event, {required DateTime now}) {
    if (event.status == 'canceled' || event.status == 'cancelled') return EventStatus.canceled;
    if (event.status == 'postponed') return EventStatus.postponed;
    if (isEnded(event, now)) return EventStatus.ended;
    int left = 0, total = 0;
    for (final EventTicketType t in event.ticketTypes) {
      if (!t.isActive) continue;
      left += t.left;
      total += t.quantity < 0 ? 0 : t.quantity;
    }
    if (left == 0) return EventStatus.soldOut;
    if (left <= almostSoldOutFrom(total)) return EventStatus.almostSoldOut;
    return EventStatus.available;
  }

  /// The types shown on the event page: those switched on (a type switched
  /// off is not shown; a sold-out one is, as "Sold out").
  static List<EventTicketType> shownTypes(EventModel event) => event.ticketTypes.where((t) => t.isActive).toList();

  /// The most of [type] the box allows (spec 3.2): the lower of the tickets
  /// left and `maxPerOrder`; 0 when it is not on sale.
  static int maxOf(EventModel event, EventTicketType type) {
    if (!onSale(type)) return 0;
    return type.left < event.maxPerOrder ? type.left : event.maxPerOrder;
  }

  /// [chosen] with [typeId] set to [quantity], kept between 0 and [maxOf].
  static Map<String, int> withQuantity(EventModel event, Map<String, int> chosen, String typeId, int quantity) {
    final EventTicketType? type = event.type(typeId);
    final int max = type == null ? 0 : maxOf(event, type);
    final int q = quantity < 0 ? 0 : (quantity > max ? max : quantity);
    final Map<String, int> out = {...chosen};
    if (q == 0) {
      out.remove(typeId);
    } else {
      out[typeId] = q;
    }
    return out;
  }

  /// The tickets chosen in all.
  static int count(Map<String, int> chosen) => chosen.values.fold(0, (a, b) => a + (b < 0 ? 0 : b));

  /// What is wrong with [chosen] for [event] at [now], or null when it can be
  /// paid (spec 3.2; the server checks the same again).
  static EventChoiceProblem? problem(EventModel event, Map<String, int> chosen, {required DateTime now}) {
    if (!status(event, now: now).canBuy) return EventChoiceProblem.notBuyable;
    final int n = count(chosen);
    if (n == 0) return EventChoiceProblem.empty;
    for (final MapEntry<String, int> e in chosen.entries) {
      if (e.value <= 0) continue;
      final EventTicketType? type = event.type(e.key);
      if (type == null || !onSale(type)) return EventChoiceProblem.notOnSale;
      if (e.value > type.left) return EventChoiceProblem.overLeft;
    }
    if (n > event.maxPerOrder) return EventChoiceProblem.overTotal;
    return null;
  }

  /// The message (a translation key; `@max` is `maxPerOrder`) shown for
  /// [problem]; null for none.
  static String? message(EventChoiceProblem? problem) => switch (problem) {
        null => null,
        EventChoiceProblem.empty => 'Choose at least one ticket.',
        EventChoiceProblem.overTotal => 'At most @max tickets per purchase.',
        EventChoiceProblem.overLeft => 'Fewer tickets are left than you chose.',
        EventChoiceProblem.notOnSale => 'A ticket type you chose is no longer on sale.',
        EventChoiceProblem.notBuyable => 'Tickets for this event cannot be bought.',
      };

  /// What [chosen] costs, for the customer to read only: the server prices
  /// the request itself and the app never sends an amount.
  static num total(EventModel event, Map<String, int> chosen) {
    num sum = 0;
    chosen.forEach((id, q) {
      final EventTicketType? t = event.type(id);
      if (t != null && q > 0) sum += t.price * q;
    });
    return sum;
  }

  /// The "from" price: `fromPrice`, else the lowest price still on sale
  /// (an event saved before the admin wrote it); null when none is.
  static num? fromPrice(EventModel event) {
    if (event.fromPrice != null) return event.fromPrice;
    num? low;
    for (final EventTicketType t in event.ticketTypes) {
      if (onSale(t) && (low == null || t.price < low)) low = t.price;
    }
    return low;
  }

  /// Whether [event] is listed on the Events home (spec 3.1): of the section
  /// [sectionId], published, in one of the customer's regions
  /// [customerRegions] (none known: every region, as the app's other lists),
  /// and not ended at [now].
  static bool listed(EventModel event, {required String sectionId, required List<String> customerRegions, required DateTime now}) =>
      event.sectionId == sectionId &&
      event.isPublished &&
      (customerRegions.isEmpty || customerRegions.contains(event.regionId)) &&
      !isEnded(event, now);

  /// By `startAt` (the undated last), then title, then id.
  static int byStart(EventModel a, EventModel b) {
    final DateTime? x = a.startAt, y = b.startAt;
    if (x == null && y != null) return 1;
    if (x != null && y == null) return -1;
    final int byTime = x == null || y == null ? 0 : x.compareTo(y);
    if (byTime != 0) return byTime;
    final int byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  }

  /// The events matching the category chip [categoryId] (null: all) and the
  /// search [query] (title or venue, any case).
  static bool matches(EventModel event, {String? categoryId, String query = ''}) {
    if (categoryId != null && event.categoryId != categoryId) return false;
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return event.title.toLowerCase().contains(q) || event.venueName.toLowerCase().contains(q) || event.venueAddress.toLowerCase().contains(q);
  }

  /// Up to [limit] events like [event] (spec 3.2): same category, published,
  /// not ended, not this one, among [candidates] (those of the same
  /// category); the section and regions of the lists.
  static List<EventModel> similar(EventModel event, List<EventModel> candidates, {required List<String> customerRegions, required DateTime now, int limit = 6}) {
    if (event.categoryId.isEmpty) return const [];
    final List<EventModel> out = candidates
        .where((e) => e.id != event.id && e.categoryId == event.categoryId && listed(e, sectionId: event.sectionId, customerRegions: customerRegions, now: now))
        .toList()
      ..sort(byStart);
    return out.take(limit).toList();
  }
}

/// An event's dates in its own `timezone` (IANA, e.g. "Africa/Douala"): the
/// admin typed them in that local time, so a customer abroad reads the time
/// printed on the poster. An unknown or missing zone reads as the phone's
/// own time.
abstract final class EventTime {
  static bool _loaded = false;

  /// Loads the time zone database once.
  static void _ensureLoaded() {
    if (_loaded) return;
    tz_data.initializeTimeZones();
    _loaded = true;
  }

  /// [when] as the wall clock of [zone] reads it; the phone's own time when
  /// [zone] is unknown.
  static DateTime inZone(DateTime when, String? zone) {
    final String name = (zone ?? '').trim();
    if (name.isNotEmpty) {
      try {
        _ensureLoaded();
        final tz.TZDateTime t = tz.TZDateTime.from(when, tz.getLocation(name));
        // That wall clock as a UTC DateTime, for DateFormat: never rebuilt in
        // the phone's own zone (a daylight-saving gap there would shift it).
        return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute, t.second);
      } catch (_) {
        // An unknown zone name: the phone's time, below.
      }
    }
    return when.toLocal();
  }

  /// "Thu 24 Dec 2026 · 20:00" in [zone]; '' without a date.
  static String dateTime(DateTime? when, String? zone) => when == null ? '' : DateFormat('EEE d MMM yyyy · HH:mm').format(inZone(when, zone));

  /// "Thu 24 Dec 2026" in [zone]; '' without a date.
  static String date(DateTime? when, String? zone) => when == null ? '' : DateFormat('EEE d MMM yyyy').format(inZone(when, zone));

  /// "20:00" in [zone]; '' without a date.
  static String time(DateTime? when, String? zone) => when == null ? '' : DateFormat('HH:mm').format(inZone(when, zone));

  /// The event's start, and its end when it has one: "Thu 24 Dec 2026 ·
  /// 20:00 - 23:00" (the same day), or both dates in full.
  static String range(DateTime? start, DateTime? end, String? zone) {
    if (start == null) return '';
    final String from = dateTime(start, zone);
    if (end == null || !end.isAfter(start)) return from;
    final DateTime a = inZone(start, zone), b = inZone(end, zone);
    final bool sameDay = a.year == b.year && a.month == b.month && a.day == b.day;
    return sameDay ? '$from - ${time(end, zone)}' : '$from - ${dateTime(end, zone)}';
  }
}
