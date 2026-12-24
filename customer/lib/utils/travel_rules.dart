import 'package:customer/models/travel_model.dart';
import 'package:customer/themes/ds/tokens/ds_colors.dart' show DsTone;
import 'package:get/get.dart';

// Spideli Travel (APP-SPEC-TR-TRAVEL; design .qa/specs/TRAVEL-DESIGN.md
// T-D4-T-D8): the pure rules the screens show. No Firestore: the service
// (lib/service/travel_service.dart) reads, these decide. Statuses saved in
// Firestore are never translated: the screens show the code-style keys these
// return (`tr_state_booked` ...), translated where they are drawn.
//
// The customer's region is Commodities' rule (ComRules.customerRegion,
// design T-D2), used by the service: not copied here.
//
// Unit tested in test/travel_rules_test.dart; the keys in three languages in
// test/travel_words_test.dart.

/// The state a ticket shows (spec 2.5, the website's labels).
enum TrState {
  /// Booked, its departure to come.
  booked,

  /// Booked, its departure left without it, still valid: to rebook.
  missed,

  /// Boarded.
  used,

  /// Cancelled by the customer, still valid: to rebook.
  cancelled,

  /// Booked (departure past) or cancelled, and its validity ended.
  expired,

  /// The company cancelled the departure: refunded in full.
  refunded,

  /// A status the app does not know.
  other,
}

/// Why an action is refused or failed: [key] is the sentence to show (a
/// translation key, translated where it is shown).
class TrException implements Exception {
  final String key;

  const TrException(this.key);

  @override
  String toString() => 'TrException($key)';
}

abstract final class TrRules {
  /// How many route shortcuts the home shows (design T-D5).
  static const int maxShortcuts = 6;

  /// How far ahead the day picker goes (design T-D5).
  static const int maxDaysAhead = 60;

  /// How many tickets' copies the phone keeps (design T-D8).
  static const int maxSavedTickets = 20;

  // Sentences the rules, the service and the openers return (keys of lib/lang).
  static const String notOnSaleKey = "This departure is not on sale any more.";
  static const String fullKey = "This departure is full.";
  static const String departureMissingKey = "This departure is not available.";
  static const String ticketMissingKey = "This ticket is not available.";
  static const String cannotCancelKey = "This ticket cannot be cancelled now.";
  static const String cannotChangeKey = "This ticket cannot be changed now.";
  static const String cannotRebookKey = "This ticket cannot be rebooked now.";
  static const String openFailedKey = "Could not open the website. Check your connection and try again.";
  static const String noSectionKey = "Spideli Travel is not open yet.";

  // ---------------------------------------------------------------------------
  // Departures (spec 2.4, 3.1; design T-D4, T-D5)
  // ---------------------------------------------------------------------------

  /// On sale: `scheduled`, leaving after [now], and its company on sale
  /// (only a departure saying `companyOnSale: false` is not). Checked again
  /// at each stream event (a departure stays `scheduled` until the hourly
  /// job).
  static bool onSale(TrDeparture dep, DateTime now) =>
      dep.status == TrDepartureStatus.scheduled && dep.departAt != null && dep.departAt!.isAfter(now) && dep.companyOnSale != false;

  /// The seats left in [classKey] on [dep] (never below 0).
  static int seatsLeft(TrDeparture dep, String classKey) => dep.seatsLeft(classKey);

  /// Whether [dep] can be booked now: on sale and a class with a seat.
  static bool bookable(TrDeparture dep, DateTime now) => onSale(dep, now) && dep.hasSeats;

  /// The arrival of a departure leaving at the local [time] ("07:00") after
  /// [durationMin] minutes: "11:30", and whether it is a later day. Local
  /// times only (no time zone): ('', false) when [time] is not "HH:MM".
  static (String, bool) arrival(String time, int durationMin) {
    final int? total = _arrivalMinutes(time, durationMin);
    if (total == null) return ('', false);
    final int inDay = total % (24 * 60);
    return ('${(inDay ~/ 60).toString().padLeft(2, '0')}:${(inDay % 60).toString().padLeft(2, '0')}', total >= 24 * 60);
  }

  /// How many days after the departure's day it arrives: 0 the same day,
  /// 1 the next, 2 the day after… (0 when [time] is not "HH:MM").
  static int arrivalDays(String time, int durationMin) => (_arrivalMinutes(time, durationMin) ?? 0) ~/ (24 * 60);

  /// Minutes from the departure day's midnight to the arrival.
  static int? _arrivalMinutes(String time, int durationMin) {
    final RegExpMatch? m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time.trim());
    if (m == null) return null;
    final int h = int.parse(m[1]!);
    final int min = int.parse(m[2]!);
    if (h > 23 || min > 59) return null;
    return h * 60 + min + (durationMin < 0 ? 0 : durationMin);
  }

  /// A duration as the app's language writes it: "5 h 30", "5 h", "45 min"
  /// ('' for none).
  static String durationLabel(int minutes) {
    if (minutes <= 0) return '';
    final int h = minutes ~/ 60;
    final int m = minutes % 60;
    if (h == 0) return '@minutes min'.trParams({'minutes': '$m'});
    if (m == 0) return '@hours h'.trParams({'hours': '$h'});
    return '@hours h @minutes'.trParams({'hours': '$h', 'minutes': m.toString().padLeft(2, '0')});
  }

  /// A city as it is compared: trimmed, one space between words, lower
  /// case, accents folded, a hyphen read as a space ("  Yaoundé " ->
  /// "yaounde", "Saint-Louis" -> "saint louis").
  static String cityKey(String city) {
    final StringBuffer out = StringBuffer();
    for (final int r in city.toLowerCase().runes) {
      // A combining accent (a decomposed "é") is dropped.
      if (r >= 0x300 && r <= 0x36f) continue;
      final String c = String.fromCharCode(r);
      out.write(_folded[c] ?? c);
    }
    return out.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  static const Map<String, String> _folded = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae',
    'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i',
    'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o',
    'ö': 'o', 'ø': 'o', 'œ': 'oe', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'ý': 'y', 'ÿ': 'y', 'ß': 'ss', '’': "'", '‘': "'", '-': ' ',
  };

  /// Whether [a] and [b] are one city ([cityKey]).
  static bool sameCity(String a, String b) => cityKey(a) == cityKey(b);

  /// The order of cities: by [cityKey] (case and accents ignored), then as
  /// written.
  static int compareCities(String a, String b) {
    final int byKey = cityKey(a).compareTo(cityKey(b));
    return byKey != 0 ? byKey : a.compareTo(b);
  }

  /// The routes the search uses: active (`active != false`) and in the
  /// customer's region [regionId] (null or '': every region).
  static Iterable<TrRoute> searchRoutes(Iterable<TrRoute> routes, String? regionId) {
    final String region = (regionId ?? '').trim();
    return routes.where((r) => r.active && (region.isEmpty || r.regionId == region));
  }

  /// The cities of [routes] (active, in [regionId]): where one leaves from
  /// and where one goes to, each once (case and accents ignored, the first
  /// spelling kept), sorted ([compareCities]).
  static ({List<String> from, List<String> to}) cities(Iterable<TrRoute> routes, String? regionId) {
    final Map<String, String> from = {};
    final Map<String, String> to = {};
    for (final TrRoute r in searchRoutes(routes, regionId)) {
      if (r.from.city.isNotEmpty) from.putIfAbsent(cityKey(r.from.city), () => r.from.city);
      if (r.to.city.isNotEmpty) to.putIfAbsent(cityKey(r.to.city), () => r.to.city);
    }
    return (from: from.values.toList()..sort(compareCities), to: to.values.toList()..sort(compareCities));
  }

  /// The routes served, as shortcuts "Yaounde → Douala": each pair of cities
  /// once (case and accents ignored), sorted by the city left from, then
  /// the one gone to; at most [maxShortcuts].
  static List<({String from, String to})> shortcuts(Iterable<TrRoute> routes, String? regionId) {
    final Map<String, ({String from, String to})> pairs = {};
    for (final TrRoute r in searchRoutes(routes, regionId)) {
      if (r.from.city.isEmpty || r.to.city.isEmpty || sameCity(r.from.city, r.to.city)) continue;
      pairs.putIfAbsent('${cityKey(r.from.city)}\n${cityKey(r.to.city)}', () => (from: r.from.city, to: r.to.city));
    }
    final List<({String from, String to})> list = pairs.values.toList()
      ..sort((a, b) {
        final int byFrom = compareCities(a.from, b.from);
        return byFrom != 0 ? byFrom : compareCities(a.to, b.to);
      });
    return list.length > maxShortcuts ? list.sublist(0, maxShortcuts) : list;
  }

  /// A day as the departures' `date` holds it ("2026-12-23").
  static String dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  /// The day of a `date` ("2026-12-23"), null when it is not one.
  static DateTime? dayOf(String date) {
    final RegExpMatch? m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date.trim());
    if (m == null) return null;
    final DateTime d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    return dayKey(d) == date.trim() ? d : null;
  }

  /// The days the search offers: [today] (the phone's date) to
  /// [maxDaysAhead] days later.
  static ({DateTime first, DateTime last}) searchDays(DateTime today) {
    final DateTime first = DateTime(today.year, today.month, today.day);
    return (first: first, last: DateTime(first.year, first.month, first.day + maxDaysAhead));
  }

  /// The results of a search (spec 3.1; design T-D5): of [departures] (one
  /// day of the section), the ones in [regionId] (null or '': every
  /// region), from [from] to [to] (null or '': any; case and accents
  /// ignored), on sale at [now]; by `departAt`, then id.
  static List<TrDeparture> results(Iterable<TrDeparture> departures, {String? regionId, String? from, String? to, required DateTime now}) {
    final String region = (regionId ?? '').trim();
    final String a = cityKey(from ?? '');
    final String b = cityKey(to ?? '');
    return [
      for (final TrDeparture d in departures)
        if ((region.isEmpty || d.regionId == region) && (a.isEmpty || cityKey(d.from.city) == a) && (b.isEmpty || cityKey(d.to.city) == b) && onSale(d, now)) d,
    ]..sort(byDeparture);
  }

  /// By `departAt` (undated last), then id.
  static int byDeparture(TrDeparture a, TrDeparture b) {
    final DateTime? x = a.departAt;
    final DateTime? y = b.departAt;
    if (x != null && y != null && x != y) return x.compareTo(y);
    if (x == null && y != null) return 1;
    if (x != null && y == null) return -1;
    return a.id.compareTo(b.id);
  }

  /// The key of a departure's seats left in a class: "@n left", or the
  /// class's full label (`tr_class_full`); and its parameters.
  static (String, Map<String, String>) seatsLeftLabel(int n) {
    if (n <= 0) return ('tr_class_full', const {});
    return ('@n left', {'n': '$n'});
  }

  // ---------------------------------------------------------------------------
  // Tickets (spec 2.5, 3.3, 3.4; design T-D7, T-D8)
  // ---------------------------------------------------------------------------

  /// Whether [b] is still valid at [now] (no `validUntil`, or one after
  /// [now]).
  static bool valid(TrBooking b, DateTime now) => b.validUntil == null || b.validUntil!.isAfter(now);

  /// Whether the departure of [b] is still to come at [now] (an undated
  /// one is taken as to come).
  static bool departureToCome(TrBooking b, DateTime now) => b.departAt == null || b.departAt!.isAfter(now);

  /// The state [b] shows at [now] (spec 2.5, as the website):
  /// booked + departure to come → booked; booked + departure past → missed
  /// while valid, else expired; boarded → used; open → cancelled while
  /// valid, else expired; refunded → refunded; anything else → other.
  static TrState displayState(TrBooking b, DateTime now) {
    switch (b.status) {
      case TrBookingStatus.booked:
        if (departureToCome(b, now)) return TrState.booked;
        return valid(b, now) ? TrState.missed : TrState.expired;
      case TrBookingStatus.boarded:
        return TrState.used;
      case TrBookingStatus.open:
        return valid(b, now) ? TrState.cancelled : TrState.expired;
      case TrBookingStatus.refunded:
        return TrState.refunded;
      default:
        return TrState.other;
    }
  }

  /// The label key of a state (spec 2.5; translated where it is shown).
  static String stateKey(TrState s) => switch (s) {
        TrState.booked => 'tr_state_booked',
        TrState.missed => 'tr_state_missed',
        TrState.used => 'tr_state_used',
        TrState.cancelled => 'tr_state_cancelled',
        TrState.expired => 'tr_state_expired',
        TrState.refunded => 'tr_state_refunded',
        TrState.other => 'tr_state_other',
      };

  /// The tone of a state.
  static DsTone stateTone(TrState s) => switch (s) {
        TrState.booked => DsTone.success,
        TrState.missed => DsTone.warning,
        TrState.used => DsTone.brand,
        TrState.cancelled => DsTone.warning,
        TrState.expired => DsTone.neutral,
        TrState.refunded => DsTone.info,
        TrState.other => DsTone.neutral,
      };

  /// The note under a ticket in the state [s] (spec 3.4; design T-D8), null
  /// for none.
  static String? stateNoteKey(TrState s) => switch (s) {
        TrState.missed => "This departure left without your ticket being used: you can rebook it until the end of its validity (the company's rebooking fee applies).",
        TrState.cancelled => "This ticket was cancelled: rebook it on another departure until the end of its validity.",
        TrState.refunded => "The company cancelled this departure. The full amount was refunded to your Spideli wallet.",
        TrState.expired => "This ticket's validity has ended.",
        _ => null,
      };

  /// Whether a ticket in the state [s] shows its QR code (as the event
  /// tickets): a used, refunded or expired ticket cannot board any more, so
  /// its state shows instead; a booked, missed or cancelled one keeps it
  /// (the latter two are rebooked with the same code).
  static bool showsQr(TrState s) => !const {TrState.used, TrState.refunded, TrState.expired}.contains(s);

  /// Change the departure: a booked ticket whose departure is to come,
  /// while valid (spec 3.4, 2.6).
  static bool canChange(TrBooking b, DateTime now) => b.status == TrBookingStatus.booked && departureToCome(b, now) && valid(b, now);

  /// Rebook: a cancelled or missed ticket, while valid (spec 3.4, 2.6).
  static bool canRebook(TrBooking b, DateTime now) => const {TrState.cancelled, TrState.missed}.contains(displayState(b, now));

  /// Cancel the ticket: booked, departure to come, while valid (spec 3.4).
  static bool canCancel(TrBooking b, DateTime now) => canChange(b, now);

  /// My bus tickets' order (design T-D7): the latest departure first
  /// (undated last), then by code.
  static int latestFirst(TrBooking a, TrBooking b) {
    final DateTime? x = a.departAt;
    final DateTime? y = b.departAt;
    if (x != null && y != null && x != y) return y.compareTo(x);
    if (x == null && y != null) return 1;
    if (x != null && y == null) return -1;
    return a.code.compareTo(b.code);
  }

  /// [tickets] sorted as My bus tickets shows them ([latestFirst]).
  static List<TrBooking> sortTickets(Iterable<TrBooking> tickets) => tickets.toList()..sort(latestFirst);

  /// The label key of a change of the ticket (spec 3.4: Cancelled, Rebooked,
  /// Departure changed).
  static String historyKey(String kind) => switch (kind) {
        TrHistoryKind.cancel => 'tr_history_cancel',
        TrHistoryKind.rebook => 'tr_history_rebook',
        TrHistoryKind.reschedule => 'tr_history_reschedule',
        _ => 'tr_history_other',
      };

  /// The changes of [b], latest first (undated last, then as stored).
  static List<TrHistory> historyLatestFirst(TrBooking b) {
    final List<({int i, TrHistory h})> indexed = [for (int i = 0; i < b.history.length; i++) (i: i, h: b.history[i])];
    indexed.sort((p, q) {
      final DateTime? x = p.h.at;
      final DateTime? y = q.h.at;
      if (x != null && y != null && x != y) return y.compareTo(x);
      if (x == null && y != null) return 1;
      if (x != null && y == null) return -1;
      return q.i.compareTo(p.i);
    });
    return [for (final e in indexed) e.h];
  }

  /// The passengers count's key and parameters ("1 passenger", "@n
  /// passengers").
  static (String, Map<String, String>) passengersLabel(int n) => n == 1 ? ('1 passenger', const {}) : ('@n passengers', {'n': '$n'});

  /// What a change or rebook page follows (design T-D1): the ticket's
  /// status, departure and number of changes.
  static Map<String, dynamic>? changeData(TrBooking? b) =>
      b == null ? null : {'status': b.status, 'departureId': b.departureId, 'history': b.history.length};

  /// Whether a change or rebook is done: [now] differs from [before] (the
  /// departure changed, `open` went `booked`, or the history grew).
  static bool changed(Map<String, dynamic> before, Map<String, dynamic>? now) {
    if (now == null) return false;
    if ((now['departureId'] ?? '') != (before['departureId'] ?? '')) return true;
    if (before['status'] == TrBookingStatus.open && now['status'] == TrBookingStatus.booked) return true;
    final Object? h0 = before['history'];
    final Object? h1 = now['history'];
    return h0 is int && h1 is int && h1 > h0;
  }

  /// The customer's first ticket not in [before] (a new booking, design
  /// T-D1), as `{code, status}`; null while there is none. [tickets] are
  /// the customer's, latest departure first.
  static Map<String, dynamic>? newTicketOf(Iterable<TrBooking> tickets, Set<String> before) {
    for (final TrBooking b in tickets) {
      if (b.code.isNotEmpty && !before.contains(b.code)) return {'code': b.code, 'status': b.status};
    }
    return null;
  }
}

/// The website's Travel pages (spec 3.5; design T-D1). The app writes
/// nothing of a ticket: these pages do, signed in with the app's account.
abstract final class TrWebsite {
  static const String siteBase = 'https://spideli.com';

  /// [base] without its trailing slashes ([siteBase] when empty).
  static String _root(String base) {
    final String b = base.trim().replaceFirst(RegExp(r'/+$'), '');
    return b.isEmpty ? siteBase : b;
  }

  static String _id(String id) => Uri.encodeComponent(id.trim());

  static Uri _page(String base, String path) => Uri.parse('${_root(base)}$path');

  /// A departure's page: book and pay (ends on the ticket's page).
  static Uri departurePage(String departureId, {String base = siteBase}) => _page(base, '/travel/departure/${_id(departureId)}');

  /// My bus tickets on the website.
  static Uri myTickets({String base = siteBase}) => _page(base, '/travel/my-tickets');

  /// A ticket's page (its QR code, Cancel).
  static Uri ticketPage(String code, {String base = siteBase}) => _page(base, '/travel/my-tickets/${_id(code)}');

  /// Changing the departure of a ticket, or rebooking it.
  static Uri changePage(String code, {String base = siteBase}) => _page(base, '/travel/my-tickets/${_id(code)}/change');
}
