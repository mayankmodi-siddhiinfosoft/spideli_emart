import 'package:customer/models/commodities_model.dart' show comBool, comDate, comInt, comNum, comText;

// Spideli Travel (APP-SPEC-TR-TRAVEL section 2; the app's design is
// .qa/specs/TRAVEL-DESIGN.md): bus tickets sold by transport companies. The
// companies keep their routes in the Store panel, the server makes the
// departures from them, and the website's server books, cancels and changes
// the tickets (it takes the seats and moves the money in one transaction).
// The app only reads: the departures, the routes and the customer's own
// tickets (spec 3.5; design T-D1). It never writes a `tr_*` document, a wallet
// line nor `wallet_amount`.
//
// Every field is named as the spec names it. The models read leniently
// (numbers from int, double or text; dates from Timestamps, milliseconds or
// ISO text; out-of-range numbers are no number) and never throw: the
// helpers are Commodities' (commodities_model.dart), imported, not copied.
//
// Unit tested in test/travel_rules_test.dart and test/travel_service_test.dart.

/// The Travel section's `serviceTypeFlag` (spec 2.1).
const String travelFlag = 'travel-service';

/// Whether a section's flag [flag] is the Travel one.
bool isTravelFlag(String? flag) => (flag ?? '').trim().toLowerCase() == travelFlag;

/// The Travel collections the app reads (spec 2.3-2.5). `tr_companies`,
/// `tr_checkouts`, `tr_settings` and `tr_withdrawals` are closed to the app
/// (spec 4): never read.
abstract final class TrCollections {
  static const String routes = 'tr_routes';
  static const String departures = 'tr_departures';
  static const String bookings = 'tr_bookings';
}

/// A ticket's `status` (spec 2.5): `booked`, `boarded` (used), `open`
/// (cancelled, to rebook), `refunded` (the company cancelled the departure).
abstract final class TrBookingStatus {
  static const String booked = 'booked';
  static const String boarded = 'boarded';
  static const String open = 'open';
  static const String refunded = 'refunded';

  static const List<String> all = [booked, boarded, open, refunded];
}

/// A departure's `status` (spec 2.4): `scheduled` (on sale while it is to
/// come), `cancelled` (by the company), `departed` (the hourly job).
abstract final class TrDepartureStatus {
  static const String scheduled = 'scheduled';
  static const String cancelled = 'cancelled';
  static const String departed = 'departed';

  static const List<String> all = [scheduled, cancelled, departed];
}

/// A ticket's `history[].kind` (spec 2.5).
abstract final class TrHistoryKind {
  static const String cancel = 'cancel';
  static const String rebook = 'rebook';
  static const String reschedule = 'reschedule';
}

/// A city and its place (`from`, `to`: `{city, place}`, spec 2.3). Text
/// alone reads as the city.
class TrPlace {
  final String city;
  final String place;

  const TrPlace({this.city = '', this.place = ''});

  factory TrPlace.fromJson(Object? value) {
    if (value is Map) return TrPlace(city: comText(value['city']), place: comText(value['place']));
    return TrPlace(city: comText(value));
  }

  Map<String, dynamic> toJson() => {'city': city, 'place': place};

  /// "Yaounde, Mvan" (the city alone without a place; '' for neither).
  String get label => [city, place].where((s) => s.isNotEmpty).join(', ');

  @override
  bool operator ==(Object other) => other is TrPlace && other.city == city && other.place == place;

  @override
  int get hashCode => Object.hash(city, place);
}

/// A class of a route or a departure (`classes[]`, spec 2.3, 2.4): its key,
/// name, price per passenger and seats per departure.
class TrClass {
  final String key;
  final String name;
  final num? price;
  final int seats;

  const TrClass({this.key = '', this.name = '', this.price, this.seats = 0});

  factory TrClass.fromJson(Object? value) {
    if (value is! Map) return const TrClass();
    final String key = comText(value['key']);
    final String name = comText(value['name']);
    return TrClass(key: key, name: name.isEmpty ? key : name, price: comNum(value['price']), seats: _count(value['seats']));
  }

  /// The classes of a list ([value] not a list: none; entries without a key
  /// are dropped).
  static List<TrClass> listOf(Object? value) => [
        for (final Object? c in (value is List ? value : const []))
          if (TrClass.fromJson(c).key.isNotEmpty) TrClass.fromJson(c),
      ];
}

/// A route (`tr_routes/{id}`, spec 2.3): the search's cities and shortcuts.
class TrRoute {
  final String id;
  final String companyId;
  final String sectionId;
  final String regionId;
  final String currency;
  final TrPlace from;
  final TrPlace to;
  final int durationMin;
  final List<TrClass> classes;

  /// `active`: only `false` closes a route (missing = active).
  final bool active;

  const TrRoute({
    required this.id,
    this.companyId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.from = const TrPlace(),
    this.to = const TrPlace(),
    this.durationMin = 0,
    this.classes = const [],
    this.active = true,
  });

  factory TrRoute.fromJson(Map<String, dynamic> json, {required String id}) => TrRoute(
        id: id,
        companyId: comText(json['companyId']),
        sectionId: comText(json['sectionId']),
        regionId: comText(json['regionId']),
        currency: comText(json['currency']).toUpperCase(),
        from: TrPlace.fromJson(json['from']),
        to: TrPlace.fromJson(json['to']),
        durationMin: _count(json['durationMin']),
        classes: TrClass.listOf(json['classes']),
        active: json['active'] != false && !(json['active'] is String && comText(json['active']).toLowerCase() == 'false'),
      );
}

/// A departure (`tr_departures/{routeId}_{yyyymmdd}_{hhmm}`, spec 2.4).
/// [companyName], [companyLogo] and [companyOnSale] are read when the server
/// copies them onto the departure (spec question 2; design T-D4): the app
/// never reads `tr_companies`.
class TrDeparture {
  final String id;
  final String routeId;
  final String companyId;
  final String sectionId;
  final String regionId;
  final String currency;
  final TrPlace from;
  final TrPlace to;
  final int durationMin;

  /// When it leaves (UTC on the server; a DateTime here).
  final DateTime? departAt;

  /// The departure's local day "2026-12-23" and time "07:00" (the region's
  /// country), shown as they are.
  final String date;
  final String time;
  final String zone;
  final List<TrClass> classes;

  /// Seats sold per class key.
  final Map<String, int> booked;
  final int nextNumber;
  final String status;
  final String cancelReason;
  final String companyName;

  /// An https link ('' otherwise).
  final String companyLogo;

  /// Null when the departure does not say; false hides it (T-D4).
  final bool? companyOnSale;

  const TrDeparture({
    required this.id,
    this.routeId = '',
    this.companyId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.from = const TrPlace(),
    this.to = const TrPlace(),
    this.durationMin = 0,
    this.departAt,
    this.date = '',
    this.time = '',
    this.zone = '',
    this.classes = const [],
    this.booked = const {},
    this.nextNumber = 0,
    this.status = '',
    this.cancelReason = '',
    this.companyName = '',
    this.companyLogo = '',
    this.companyOnSale,
  });

  factory TrDeparture.fromJson(Map<String, dynamic> json, {required String id}) {
    final Object? sold = json['booked'];
    final Object? onSale = json['companyOnSale'];
    return TrDeparture(
      id: id,
      routeId: comText(json['routeId']),
      companyId: comText(json['companyId']),
      sectionId: comText(json['sectionId']),
      regionId: comText(json['regionId']),
      currency: comText(json['currency']).toUpperCase(),
      from: TrPlace.fromJson(json['from']),
      to: TrPlace.fromJson(json['to']),
      durationMin: _count(json['durationMin']),
      departAt: comDate(json['departAt']),
      date: comText(json['date']),
      time: comText(json['time']),
      zone: comText(json['zone']),
      classes: TrClass.listOf(json['classes']),
      booked: {
        if (sold is Map)
          for (final MapEntry<dynamic, dynamic> e in sold.entries)
            if (comText(e.key).isNotEmpty) comText(e.key): _count(e.value),
      },
      nextNumber: _count(json['nextNumber']),
      status: comText(json['status']).toLowerCase(),
      cancelReason: comText(json['cancelReason']),
      companyName: comText(json['companyName']),
      companyLogo: trLink(json['companyLogo']),
      companyOnSale: onSale is bool ? onSale : (onSale is String && const {'true', 'false'}.contains(onSale.trim().toLowerCase()) ? comBool(onSale) : null),
    );
  }

  /// The class [classKey] of this departure, null when it has none.
  TrClass? classOf(String classKey) {
    for (final TrClass c in classes) {
      if (c.key == classKey) return c;
    }
    return null;
  }

  /// The seats left in the class [classKey]: its seats less the ones sold,
  /// never below 0 (0 for a class it does not have).
  int seatsLeft(String classKey) {
    final TrClass? c = classOf(classKey);
    if (c == null) return 0;
    final int left = c.seats - (booked[classKey] ?? 0);
    return left < 0 ? 0 : left;
  }

  /// Whether a class still has a seat.
  bool get hasSeats => classes.any((c) => seatsLeft(c.key) > 0);
}

/// A passenger of a ticket (`passengers[]`, spec 2.5): their seat [number]
/// on the departure, name, phone and class (`class` on the server).
class TrPassenger {
  final int number;
  final String name;
  final String phone;
  final String classKey;
  final String className;

  const TrPassenger({this.number = 0, this.name = '', this.phone = '', this.classKey = '', this.className = ''});

  factory TrPassenger.fromJson(Object? value) {
    if (value is! Map) return const TrPassenger();
    final String key = comText(value['class']).isNotEmpty ? comText(value['class']) : comText(value['classKey']);
    return TrPassenger(number: _count(value['number']), name: comText(value['name']), phone: comText(value['phone']), classKey: key, className: comText(value['className']));
  }

  Map<String, dynamic> toJson() => {'number': number, 'name': name, 'phone': phone, 'class': classKey, 'className': className};
}

/// A change of a ticket (`history[]`, spec 2.5): cancelled, rebooked or its
/// departure changed ([TrHistoryKind]); [toLabel] names the new departure;
/// the customer paid [fee] + [diff].
class TrHistory {
  final String kind;
  final DateTime? at;
  final String by;
  final String from;
  final String to;
  final String toLabel;
  final num? fee;
  final num? diff;
  final DateTime? paidAt;
  final String method;

  const TrHistory({this.kind = '', this.at, this.by = '', this.from = '', this.to = '', this.toLabel = '', this.fee, this.diff, this.paidAt, this.method = ''});

  factory TrHistory.fromJson(Object? value) {
    if (value is! Map) return const TrHistory();
    return TrHistory(
      kind: comText(value['kind']).toLowerCase(),
      at: comDate(value['at']),
      by: comText(value['by']),
      from: comText(value['from']),
      to: comText(value['to']),
      toLabel: comText(value['toLabel']),
      fee: comNum(value['fee']),
      diff: comNum(value['diff']),
      paidAt: comDate(value['paidAt']),
      method: comText(value['method']),
    );
  }

  /// What the customer paid for this change ([fee] + [diff]), null when
  /// nothing (0 or less, or not known).
  num? get paid {
    final num total = (fee ?? 0) + (diff ?? 0);
    return total > 0 ? total : null;
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'at': at?.millisecondsSinceEpoch,
        'from': from,
        'to': to,
        'toLabel': toLabel,
        'fee': fee,
        'diff': diff,
        'paidAt': paidAt?.millisecondsSinceEpoch,
        'method': method,
      };
}

/// A ticket (`tr_bookings/{code}`, spec 2.5): the id is its code
/// `TRV-XXXXXX`, which its QR code holds. The customer reads only their own
/// (rules: `customerId == uid`).
class TrBooking {
  final String code;
  final String companyId;
  final String companyName;
  final String sectionId;
  final String regionId;
  final String currency;
  final String routeId;
  final String departureId;
  final String departureDate;
  final String departureTime;
  final DateTime? departAt;
  final TrPlace from;
  final TrPlace to;
  final String classKey;
  final String className;
  final num? unitPrice;
  final List<TrPassenger> passengers;

  /// What the ticket is worth now.
  final num? amount;

  /// Everything the customer paid (price, fees and differences).
  final num? paidTotal;
  final String channel;
  final String status;
  final String customerId;
  final String paymentMethod;
  final DateTime? validUntil;
  final List<TrHistory> history;
  final DateTime? boardedAt;
  final DateTime? refundedAt;
  final String refundTo;
  final DateTime? createdAt;

  /// When this copy was kept on the phone (a saved copy only, T-D8).
  final DateTime? savedAt;

  const TrBooking({
    required this.code,
    this.companyId = '',
    this.companyName = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.routeId = '',
    this.departureId = '',
    this.departureDate = '',
    this.departureTime = '',
    this.departAt,
    this.from = const TrPlace(),
    this.to = const TrPlace(),
    this.classKey = '',
    this.className = '',
    this.unitPrice,
    this.passengers = const [],
    this.amount,
    this.paidTotal,
    this.channel = '',
    this.status = '',
    this.customerId = '',
    this.paymentMethod = '',
    this.validUntil,
    this.history = const [],
    this.boardedAt,
    this.refundedAt,
    this.refundTo = '',
    this.createdAt,
    this.savedAt,
  });

  /// [json] of `tr_bookings/{id}`: the code is the document's id (its
  /// `code` field when the id is empty).
  factory TrBooking.fromJson(Map<String, dynamic> json, {required String id}) {
    final String code = id.trim().isNotEmpty ? id.trim() : comText(json['code']);
    final Object? passengers = json['passengers'];
    final Object? history = json['history'];
    return TrBooking(
      code: code,
      companyId: comText(json['companyId']),
      companyName: comText(json['companyName']),
      sectionId: comText(json['sectionId']),
      regionId: comText(json['regionId']),
      currency: comText(json['currency']).toUpperCase(),
      routeId: comText(json['routeId']),
      departureId: comText(json['departureId']),
      departureDate: comText(json['departureDate']),
      departureTime: comText(json['departureTime']),
      departAt: comDate(json['departAt']),
      from: TrPlace.fromJson(json['from']),
      to: TrPlace.fromJson(json['to']),
      classKey: comText(json['classKey']),
      className: comText(json['className']),
      unitPrice: comNum(json['unitPrice']),
      passengers: [for (final Object? p in (passengers is List ? passengers : const [])) if (p is Map) TrPassenger.fromJson(p)],
      amount: comNum(json['amount']),
      paidTotal: comNum(json['paidTotal']),
      channel: comText(json['channel']).toLowerCase(),
      status: comText(json['status']).toLowerCase(),
      customerId: comText(json['customerId']),
      paymentMethod: comText(json['paymentMethod']),
      validUntil: comDate(json['validUntil']),
      history: [for (final Object? h in (history is List ? history : const [])) if (h is Map) TrHistory.fromJson(h)],
      boardedAt: comDate(json['boardedAt']),
      refundedAt: comDate(json['refundedAt']),
      refundTo: comText(json['refundTo']).toLowerCase(),
      createdAt: comDate(json['createdAt']),
      savedAt: comDate(json['savedAt']),
    );
  }

  /// The fields the ticket card shows, for the copy kept on the phone (design
  /// T-D8): dates as milliseconds. Read back with [TrBooking.fromCache].
  /// The passengers' phones are left out (the card does not show them).
  Map<String, dynamic> toCache({DateTime? savedAt}) => {
        'code': code,
        'companyName': companyName,
        'sectionId': sectionId,
        'regionId': regionId,
        'currency': currency,
        'routeId': routeId,
        'departureId': departureId,
        'departureDate': departureDate,
        'departureTime': departureTime,
        'departAt': departAt?.millisecondsSinceEpoch,
        'from': from.toJson(),
        'to': to.toJson(),
        'classKey': classKey,
        'className': className,
        'unitPrice': unitPrice,
        'passengers': [for (final TrPassenger p in passengers) p.toJson()..remove('phone')],
        'amount': amount,
        'paidTotal': paidTotal,
        'status': status,
        'customerId': customerId,
        'validUntil': validUntil?.millisecondsSinceEpoch,
        'history': [for (final TrHistory h in history) h.toJson()],
        'boardedAt': boardedAt?.millisecondsSinceEpoch,
        'refundedAt': refundedAt?.millisecondsSinceEpoch,
        'savedAt': (savedAt ?? this.savedAt)?.millisecondsSinceEpoch,
      };

  /// A copy kept by [toCache]; null when [json] is not one (no code).
  static TrBooking? fromCache(Object? json) {
    if (json is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(json);
    final TrBooking b = TrBooking.fromJson(m, id: comText(m['code']));
    return b.code.isEmpty ? null : b;
  }

  /// The passengers' seat numbers, in order (0 = not known, left out).
  List<int> get seatNumbers => [for (final TrPassenger p in passengers) if (p.number > 0) p.number]..sort();

  /// The class's name (its key when the ticket has no name).
  String get classLabel => className.isNotEmpty ? className : classKey;
}

/// A count from Firestore (seats, minutes, a seat number): a whole number,
/// 0 for none or a negative one.
int _count(Object? value) {
  final num? n = comNum(value);
  if (n == null || n <= 0 || n > 1e9) return 0;
  return comInt(n);
}

/// A logo link: https only (http too in a build on the local emulators,
/// whose Storage serves http); '' otherwise.
String trLink(Object? value) {
  final String s = comText(value);
  const bool emulator = bool.fromEnvironment('USE_FIREBASE_EMULATOR');
  if (s.startsWith('https://') || (emulator && s.startsWith('http://'))) return s;
  return '';
}
