import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE, 9 Dec 2026, section 2):
// the module's data as the admin panel, the website, the Store panel and the
// apps write it. Read tolerantly: a missing field takes its default, a number
// may arrive as text, a date as a Timestamp, a DateTime, milliseconds or ISO
// text. Amounts are in the main unit of the region's currency.
//
// This file is the same in the Customer and the Driver app (copy it; md5
// checked), with lib/utils/real_estate_rules.dart. Unit tested in
// test/real_estate_rules_test.dart.

/// The collections of the module (spec 2).
abstract final class ReCollections {
  static const String propertyTypes = 're_property_types';
  static const String settings = 're_settings';
  static const String agencies = 're_agencies';
  static const String properties = 're_properties';
  static const String requests = 're_requests';

  /// RE4: an owner hands a property to an agency.
  static const String mandates = 're_mandates';

  /// RE5: the tenants' leases and each month's rent.
  static const String leases = 're_leases';
  static const String rents = 're_rents';

  /// RE5b: the tenants' reports and the repairs.
  static const String tickets = 're_tickets';
  static const String repairs = 're_repairs';

  /// RE6: construction projects, their private timeline and spending, the
  /// units offered before completion and the clients' reservations.
  static const String projects = 're_projects';
  static const String projectUpdates = 're_project_updates';
  static const String projectExpenses = 're_project_expenses';
  static const String presaleUnits = 're_presale_units';
  static const String reservations = 're_reservations';

  /// `re_properties/{id}/private/ownership`: the proof of ownership (spec 2.6).
  static const String privateFolder = 'private';
  static const String ownershipDoc = 'ownership';
}

/// The Real Estate section's flag (`sections.serviceTypeFlag`, spec 2.1), also
/// the owner's `serviceTypes` entry (spec 2.5).
const String realEstateFlag = 'real-estate-service';

/// Whether [flag] (a section's `serviceTypeFlag`) is the Real Estate one.
bool isRealEstateFlag(String? flag) => (flag ?? '').trim().toLowerCase() == realEstateFlag;

/// A property's `purpose` (spec 2.6).
abstract final class RePurpose {
  static const String rent = 'rent';
  static const String sale = 'sale';
  static const String both = 'both';
  static const List<String> all = [rent, sale, both];

  static bool forRent(String purpose) => purpose == rent || purpose == both;
  static bool forSale(String purpose) => purpose == sale || purpose == both;
}

/// A property's `status` (spec 2.7).
abstract final class ReStatus {
  static const String draft = 'draft';
  static const String pending = 'pending';
  static const String published = 'published';
  static const String refused = 'refused';
  static const String rented = 'rented';
  static const String sold = 'sold';
  static const String archived = 'archived';
  static const List<String> all = [draft, pending, published, refused, rented, sold, archived];

  /// Set by the admin; the lister cannot change the property any more.
  static const Set<String> locked = {rented, sold, archived};
}

/// Who manages a property (`managedBy`).
abstract final class ReManagedBy {
  static const String owner = 'owner';
  static const String agency = 'agency';
}

/// A request's `kind` (spec 2.8).
abstract final class ReRequestKind {
  static const String visit = 'visit';
  static const String rent = 'rent';
  static const String buy = 'buy';

  /// A paid estimate (APP-SPEC-RE3-PAID-ESTIMATE): asked and paid on the
  /// website, which creates the request; the app shows it and never writes
  /// one, nor cancels it.
  static const String estimate = 'estimate';
}

/// A request's `status` (spec 2.8).
abstract final class ReRequestStatus {
  static const String newRequest = 'new';
  static const String inProgress = 'in_progress';
  static const String visitPlanned = 'visit_planned';
  static const String done = 'done';
  static const String refused = 'refused';
  static const String cancelled = 'cancelled';

  /// A paid estimate the agency did not answer by `answerBy` (RE3 2.2):
  /// refunded by the server. Final.
  static const String expired = 'expired';

  /// Still waiting for its end (spec 3: one open request per client, kind and
  /// property).
  static const Set<String> open = {newRequest, inProgress, visitPlanned};
  static const Set<String> finals = {done, refused, cancelled, expired};
}

/// Where an estimate's money is (`paymentStatus`, RE3 2.2), written by the
/// server only.
abstract final class ReEstimatePayment {
  /// Held by Spideli until the agency answers.
  static const String paid = 'paid';

  /// The agency's share paid into its wallet (answered done).
  static const String settled = 'settled';

  /// Given back to the client's wallet (refused, or not answered in time).
  static const String refunded = 'refunded';
}

String _text(Object? value) => value == null ? '' : value.toString().trim();

/// A number as stored (a number or its text); null when it is neither.
num? reNumOrNull(Object? value) {
  if (value is num) return value;
  final String t = _text(value);
  return t.isEmpty ? null : num.tryParse(t);
}

/// A whole number as stored; null when there is none.
int? _intOrNull(Object? value) => reNumOrNull(value)?.round();

/// A switch that is on unless set off (`isActive != false`).
bool _notOff(Object? value) => value != false && value != 'false' && value != 0;

/// A switch that is off unless set on.
bool _on(Object? value) => value == true || value == 'true' || value == 1;

/// A date as stored: a Timestamp, a DateTime, milliseconds or ISO text.
DateTime? reDate(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is Map) {
    // A Timestamp serialised by a server ({_seconds, _nanoseconds}).
    final Object? s = value['_seconds'] ?? value['seconds'];
    if (s is num) return DateTime.fromMillisecondsSinceEpoch((s * 1000).round());
  }
  final String t = _text(value);
  return t.isEmpty ? null : DateTime.tryParse(t);
}

/// A list of non-empty texts, in order, each once.
List<String> _texts(Object? value) {
  if (value is! List) return const [];
  final List<String> out = [];
  for (final Object? v in value) {
    final String t = _text(v);
    if (t.isNotEmpty && !out.contains(t)) out.add(t);
  }
  return out;
}

Map<String, dynamic> _map(Object? value) => value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

/// A text as stored, trimmed ('' when missing).
String reText(Object? value) => _text(value);

/// A whole number as stored; null when there is none.
int? reIntOrNull(Object? value) => _intOrNull(value);

/// A map as stored (empty when it is not one).
Map<String, dynamic> reMapOf(Object? value) => _map(value);

/// The non-empty texts of a list, in order, each once.
List<String> reTextList(Object? value) => _texts(value);

/// A switch that is off unless set on.
bool reFlag(Object? value) => _on(value);

/// `re_property_types/{id}` (spec 2.2), written by the admin.
class RePropertyType {
  final String id;
  final String key;

  /// `names {en, fr, ar}`.
  final Map<String, String> names;

  /// "land" | "building".
  final String kind;
  final String photo;
  final int order;
  final bool isActive;

  const RePropertyType({required this.id, this.key = '', this.names = const {}, this.kind = '', this.photo = '', this.order = 0, this.isActive = true});

  factory RePropertyType.fromJson(Map<String, dynamic> json, {String? id}) {
    final Map<String, String> names = {};
    _map(json['names']).forEach((k, v) {
      final String t = _text(v);
      if (t.isNotEmpty) names[k.toString()] = t;
    });
    return RePropertyType(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      key: _text(json['key']),
      names: names,
      kind: _text(json['kind']),
      photo: _text(json['photo']),
      order: _intOrNull(json['order']) ?? 0,
      isActive: _notOff(json['isActive']),
    );
  }

  /// The name in [languageCode] ("fr"), English when it has none there, then
  /// its key.
  String name(String? languageCode) {
    final String? own = names[(languageCode ?? '').toLowerCase()];
    if (own != null && own.isNotEmpty) return own;
    final String? en = names['en'];
    if (en != null && en.isNotEmpty) return en;
    return key.isNotEmpty ? key : id;
  }

  /// By `order`, then id.
  static int byOrder(RePropertyType a, RePropertyType b) {
    final int byOrder = a.order.compareTo(b.order);
    return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
  }
}

/// `re_settings/{regionId}` (spec 2.3); a missing document or field takes
/// these defaults.
class ReSettings {
  static const List<String> defaultOwnershipProofs = ['Land title', 'Sale deed', 'Other proof of ownership'];

  /// Whether a property sent by an owner waits for the admin.
  final bool reviewProperties;
  final int maxPhotos;

  /// The kinds a proof of ownership can be.
  final List<String> ownershipProofs;
  final int estimateAnswerDays;

  /// RE4 2.4: the days an agency keeps managing a property after the notice
  /// (0-365; 0: it comes back at once).
  final int mandateNoticeDays;

  /// RE5 2.4: the rent reminder (days before the due date) and the late
  /// notice (days after it).
  final int rentReminderDays;
  final int rentLateDays;

  /// RE5b: an open report older than this is overdue (the admin's list).
  final int ticketOverdueDays;

  const ReSettings({
    this.reviewProperties = true,
    this.maxPhotos = 15,
    this.ownershipProofs = defaultOwnershipProofs,
    this.estimateAnswerDays = 7,
    this.mandateNoticeDays = 30,
    this.rentReminderDays = 3,
    this.rentLateDays = 5,
    this.ticketOverdueDays = 7,
  });

  factory ReSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ReSettings();
    final int max = _intOrNull(json['maxPhotos']) ?? 15;
    final List<String> proofs = _texts(json['ownershipProofs']);
    int within(Object? value, int fallback, int low, int high) {
      final int? n = _intOrNull(value);
      return n == null || n < low || n > high ? fallback : n;
    }

    return ReSettings(
      reviewProperties: json['reviewProperties'] == null ? true : _notOff(json['reviewProperties']),
      maxPhotos: max < 1 ? 15 : max,
      ownershipProofs: proofs.isEmpty ? defaultOwnershipProofs : proofs,
      estimateAnswerDays: _intOrNull(json['estimateAnswerDays']) ?? 7,
      mandateNoticeDays: within(json['mandateNoticeDays'], 30, 0, 365),
      rentReminderDays: within(json['rentReminderDays'], 3, 0, 30),
      rentLateDays: within(json['rentLateDays'], 5, 1, 60),
      ticketOverdueDays: within(json['ticketOverdueDays'], 7, 1, 365),
    );
  }
}

/// The public fields of `re_agencies/{id}` (spec 2.4).
class ReAgency {
  final String id;
  final String name;
  final String logo;
  final String description;
  final String city;

  /// The green verified badge.
  final bool isDocumentVerify;
  final bool isActive;

  /// Its section and region (RE4 3.1: the agencies offered for a property).
  final String sectionId;
  final String regionId;

  /// `verification.status`: "approved" once the admin checked it.
  final String verificationStatus;

  /// RE4 2.3: its management fee, a % of each rent (0-100); null: it does
  /// not manage owners' properties.
  final num? managementFee;

  /// The agency's owner (`users/{uid}`).
  final String authorId;

  const ReAgency({
    required this.id,
    this.name = '',
    this.logo = '',
    this.description = '',
    this.city = '',
    this.isDocumentVerify = false,
    this.isActive = true,
    this.sectionId = '',
    this.regionId = '',
    this.verificationStatus = '',
    this.managementFee,
    this.authorId = '',
  });

  factory ReAgency.fromJson(Map<String, dynamic> json, {String? id}) {
    final num? fee = reNumOrNull(json['managementFee']);
    return ReAgency(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      name: _text(json['name']),
      logo: _text(json['logo']),
      description: _text(json['description']),
      city: _text(json['city']),
      isDocumentVerify: _on(json['isDocumentVerify']),
      isActive: _notOff(json['isActive']),
      sectionId: _text(json['sectionId']),
      regionId: _text(json['regionId']),
      verificationStatus: _text(_map(json['verification'])['status']).toLowerCase(),
      managementFee: fee == null || fee < 0 || fee > 100 ? null : fee,
      authorId: _text(json['authorId']),
    );
  }

  /// Approved by the admin (RE4 3.1): `verification.status == "approved"`
  /// and `isDocumentVerify`.
  bool get approved => verificationStatus == 'approved' && isDocumentVerify;
}

/// A property's `rent` (spec 2.6): per month.
class ReRent {
  final num amount;

  /// 0-24 months of deposit.
  final int depositMonths;

  /// Monthly charges (0: none).
  final num charges;

  const ReRent({required this.amount, this.depositMonths = 0, this.charges = 0});

  static ReRent? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    return ReRent(amount: reNumOrNull(m['amount']) ?? 0, depositMonths: _intOrNull(m['depositMonths']) ?? 0, charges: reNumOrNull(m['charges']) ?? 0);
  }

  Map<String, dynamic> toJson() => {'amount': amount, 'depositMonths': depositMonths, 'charges': charges};
}

/// A property's `sale` (spec 2.6): a price, or "Price on request".
class ReSale {
  final num? price;
  final bool onRequest;

  const ReSale({this.price, this.onRequest = false});

  static ReSale? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    final bool onRequest = _on(m['onRequest']);
    return ReSale(price: onRequest ? null : reNumOrNull(m['price']), onRequest: onRequest);
  }

  Map<String, dynamic> toJson() => {'price': onRequest ? null : price, 'onRequest': onRequest};
}

/// A property's `address {address, locality, landmark}` (spec 2.6). Shown
/// with the app's address rule (each app's address format), never joined by
/// hand.
class ReAddress {
  final String address;

  /// The district (`district` is also stored on the property).
  final String locality;
  final String landmark;

  const ReAddress({this.address = '', this.locality = '', this.landmark = ''});

  factory ReAddress.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return ReAddress(address: _text(m['address']), locality: _text(m['locality']), landmark: _text(m['landmark']));
  }

  /// The parts in the order they are shown.
  List<String> get parts => [address, locality, landmark];

  Map<String, dynamic> toJson() => {'address': address, 'locality': locality, 'landmark': landmark};
}

/// `{latitude, longitude}` (a GeoPoint is read too).
class ReLocation {
  final double latitude;
  final double longitude;

  const ReLocation(this.latitude, this.longitude);

  static ReLocation? parse(Object? value) {
    if (value is GeoPoint) return ReLocation(value.latitude, value.longitude);
    if (value is! Map) return null;
    final num? lat = reNumOrNull(value['latitude'] ?? value['lat']);
    final num? lng = reNumOrNull(value['longitude'] ?? value['lng']);
    if (lat == null || lng == null) return null;
    if (lat == 0 && lng == 0) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return ReLocation(lat.toDouble(), lng.toDouble());
  }

  Map<String, dynamic> toJson() => {'latitude': latitude, 'longitude': longitude};
}

/// A property's `features` (spec 2.6): a number not given is left out.
class ReFeatures {
  /// m², up to 2 decimals.
  final num? area;
  final num? landArea;

  /// Whole numbers.
  final int? bedrooms;
  final int? bathrooms;
  final int? floors;
  final bool furnished;
  final bool parking;
  final bool water;
  final bool electricity;
  final List<String> other;

  const ReFeatures({this.area, this.landArea, this.bedrooms, this.bathrooms, this.floors, this.furnished = false, this.parking = false, this.water = false, this.electricity = false, this.other = const []});

  factory ReFeatures.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return ReFeatures(
      area: reNumOrNull(m['area']),
      landArea: reNumOrNull(m['landArea']),
      bedrooms: _intOrNull(m['bedrooms']),
      bathrooms: _intOrNull(m['bathrooms']),
      floors: _intOrNull(m['floors']),
      furnished: _on(m['furnished']),
      parking: _on(m['parking']),
      water: _on(m['water']),
      electricity: _on(m['electricity']),
      other: _texts(m['other']),
    );
  }

  /// Nothing to show.
  bool get isEmpty => area == null && landArea == null && bedrooms == null && bathrooms == null && floors == null && !furnished && !parking && !water && !electricity && other.isEmpty;

  Map<String, dynamic> toJson() => {
        if (area != null) 'area': area,
        if (landArea != null) 'landArea': landArea,
        if (bedrooms != null) 'bedrooms': bedrooms,
        if (bathrooms != null) 'bathrooms': bathrooms,
        if (floors != null) 'floors': floors,
        'furnished': furnished,
        'parking': parking,
        'water': water,
        'electricity': electricity,
        'other': other,
      };
}

/// `re_properties/{id}` (spec 2.6).
class ReProperty {
  final String id;
  final String sectionId;
  final String regionId;

  /// The region's currency code ("INR").
  final String currency;
  final String typeId;
  final String purpose;
  final String title;
  final String description;
  final ReRent? rent;
  final ReSale? sale;
  final ReAddress address;
  final String city;
  final String district;
  final ReLocation? location;
  final ReFeatures features;

  /// https links; the first is the cover.
  final List<String> photos;
  final String videoUrl;
  final DateTime? availableFrom;
  final String managedBy;
  final String ownerId;
  final String agencyId;
  final String agentId;

  /// RE4 2.2: the mandate while an agency manages it (the server's).
  final String mandateId;

  /// RE5 2.1: the lease while it is rented (the server's).
  final String leaseId;
  final String status;
  final bool featured;
  final String refusedReason;
  final DateTime? publishedAt;
  final String createdBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReProperty({
    required this.id,
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.typeId = '',
    this.purpose = RePurpose.rent,
    this.title = '',
    this.description = '',
    this.rent,
    this.sale,
    this.address = const ReAddress(),
    this.city = '',
    this.district = '',
    this.location,
    this.features = const ReFeatures(),
    this.photos = const [],
    this.videoUrl = '',
    this.availableFrom,
    this.managedBy = ReManagedBy.owner,
    this.ownerId = '',
    this.agencyId = '',
    this.agentId = '',
    this.mandateId = '',
    this.leaseId = '',
    this.status = ReStatus.draft,
    this.featured = false,
    this.refusedReason = '',
    this.publishedAt,
    this.createdBy = '',
    this.createdAt,
    this.updatedAt,
  });

  factory ReProperty.fromJson(Map<String, dynamic> json, {String? id}) {
    final ReAddress address = ReAddress.fromJson(json['address']);
    final String district = _text(json['district']);
    return ReProperty(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      sectionId: _text(json['sectionId']),
      regionId: _text(json['regionId']),
      currency: _text(json['currency']).toUpperCase(),
      typeId: _text(json['typeId']),
      purpose: _text(json['purpose']).toLowerCase(),
      title: _text(json['title']),
      description: _text(json['description']),
      rent: ReRent.parse(json['rent']),
      sale: ReSale.parse(json['sale']),
      address: address,
      city: _text(json['city']),
      district: district.isNotEmpty ? district : address.locality,
      location: ReLocation.parse(json['location']),
      features: ReFeatures.fromJson(json['features']),
      photos: _texts(json['photos']),
      videoUrl: _text(json['videoUrl']),
      availableFrom: reDate(json['availableFrom']),
      managedBy: _text(json['managedBy']).toLowerCase() == ReManagedBy.agency ? ReManagedBy.agency : ReManagedBy.owner,
      ownerId: _text(json['ownerId']),
      agencyId: _text(json['agencyId']),
      agentId: _text(json['agentId']),
      mandateId: _text(json['mandateId']),
      leaseId: _text(json['leaseId']),
      status: _text(json['status']).toLowerCase(),
      featured: _on(json['featured']),
      refusedReason: _text(json['refusedReason']),
      publishedAt: reDate(json['publishedAt']),
      createdBy: _text(json['createdBy']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  bool get forRent => RePurpose.forRent(purpose);
  bool get forSale => RePurpose.forSale(purpose);
  bool get isPublished => status == ReStatus.published;
  bool get managedByAgency => managedBy == ReManagedBy.agency;

  /// The cover photo ('' when there is none).
  String get cover => photos.isEmpty ? '' : photos.first;

  /// The agency answers its requests when there is one, else the owner
  /// (spec 2.8).
  bool get answeredByAgency => agencyId.isNotEmpty;
}

/// A preferred date and time of a request (`preferredSlots[]`, spec 2.8).
class ReSlot {
  /// "YYYY-MM-DD".
  final String date;

  /// "HH:MM" or "".
  final String time;

  const ReSlot({required this.date, this.time = ''});

  static ReSlot? parse(Object? value) {
    if (value is! Map) return null;
    final String date = _text(value['date']);
    if (date.isEmpty) return null;
    return ReSlot(date: date, time: _text(value['time']));
  }

  Map<String, dynamic> toJson() => {'date': date, 'time': time};

  /// The slot as a local date and time (midnight without a time); null when
  /// the text is not a date.
  DateTime? get at {
    final RegExpMatch? d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
    if (d == null) return null;
    final int y = int.parse(d[1]!), m = int.parse(d[2]!), day = int.parse(d[3]!);
    if (m < 1 || m > 12 || day < 1 || day > 31) return null;
    int hour = 0, minute = 0;
    if (time.isNotEmpty) {
      final RegExpMatch? t = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(time);
      if (t == null) return null;
      hour = int.parse(t[1]!);
      minute = int.parse(t[2]!);
      if (hour > 23 || minute > 59) return null;
    }
    final DateTime out = DateTime(y, m, day, hour, minute);
    // 31 February rolls over into March: not a date.
    return out.month == m && out.day == day ? out : null;
  }

  @override
  bool operator ==(Object other) => other is ReSlot && other.date == date && other.time == time;

  @override
  int get hashCode => Object.hash(date, time);
}

/// What a client asks an agency to estimate (`estimateOf`, RE3 2.2; the
/// photos RE3b 2): areas in m².
class ReEstimateOf {
  final String typeId;
  final String city;
  final String address;
  final num? area;
  final num? landArea;
  final int? bedrooms;

  /// As stored: show them through ReRules.estimatePhotos (RE3b 3.1).
  final List<String> photos;

  const ReEstimateOf({this.typeId = '', this.city = '', this.address = '', this.area, this.landArea, this.bedrooms, this.photos = const []});

  static ReEstimateOf? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    return ReEstimateOf(
      typeId: _text(m['typeId']),
      city: _text(m['city']),
      address: _text(m['address']),
      area: reNumOrNull(m['area']),
      landArea: reNumOrNull(m['landArea']),
      bedrooms: _intOrNull(m['bedrooms']),
      photos: _texts(m['photos']),
    );
  }
}

/// The answer of the agency or owner (`answer`, spec 2.8).
class ReAnswer {
  final String text;

  /// When a visit is planned.
  final DateTime? visitAt;
  final num? estimateMin;
  final num? estimateMax;

  /// `"agency:<uid>"` / `"owner:<uid>"`.
  final String by;

  const ReAnswer({this.text = '', this.visitAt, this.estimateMin, this.estimateMax, this.by = ''});

  static ReAnswer? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    return ReAnswer(text: _text(m['text']), visitAt: reDate(m['visitAt']), estimateMin: reNumOrNull(m['estimateMin']), estimateMax: reNumOrNull(m['estimateMax']), by: _text(m['by']));
  }
}

/// `re_requests/{id}` (spec 2.8).
class ReRequest {
  final String id;
  final String kind;
  final String propertyId;
  final String sectionId;
  final String regionId;
  final String currency;
  final String clientId;
  final String ownerId;
  final String agencyId;
  final String agentId;
  final String message;
  final List<ReSlot> preferredSlots;

  /// Buy only.
  final num? offeredPrice;
  final String status;
  final ReAnswer? answer;
  final DateTime? answeredAt;
  final DateTime? cancelledAt;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// A paid estimate's fields (RE3 2.2), all written by the server: what to
  /// estimate, the price paid, where the money is ([ReEstimatePayment]),
  /// when it was paid, the agency's deadline, and when the money went to
  /// the agency or back to the client (`refundReason` "refused" / "late").
  final ReEstimateOf? estimateOf;
  final num? price;
  final String paymentStatus;
  final DateTime? paidAt;
  final DateTime? answerBy;
  final DateTime? settledAt;
  final DateTime? refundedAt;
  final String refundReason;

  const ReRequest({
    required this.id,
    this.kind = ReRequestKind.visit,
    this.propertyId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.clientId = '',
    this.ownerId = '',
    this.agencyId = '',
    this.agentId = '',
    this.message = '',
    this.preferredSlots = const [],
    this.offeredPrice,
    this.status = ReRequestStatus.newRequest,
    this.answer,
    this.answeredAt,
    this.cancelledAt,
    this.source = '',
    this.createdAt,
    this.updatedAt,
    this.estimateOf,
    this.price,
    this.paymentStatus = '',
    this.paidAt,
    this.answerBy,
    this.settledAt,
    this.refundedAt,
    this.refundReason = '',
  });

  factory ReRequest.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? slots = json['preferredSlots'];
    return ReRequest(
      id: (id ?? '').isNotEmpty ? id! : _text(json['id']),
      kind: _text(json['kind']).toLowerCase(),
      propertyId: _text(json['propertyId']),
      sectionId: _text(json['sectionId']),
      regionId: _text(json['regionId']),
      currency: _text(json['currency']).toUpperCase(),
      clientId: _text(json['clientId']),
      ownerId: _text(json['ownerId']),
      agencyId: _text(json['agencyId']),
      agentId: _text(json['agentId']),
      message: _text(json['message']),
      preferredSlots: slots is List ? slots.map(ReSlot.parse).whereType<ReSlot>().toList() : const [],
      offeredPrice: reNumOrNull(json['offeredPrice']),
      status: _text(json['status']).toLowerCase(),
      answer: ReAnswer.parse(json['answer']),
      answeredAt: reDate(json['answeredAt']),
      cancelledAt: reDate(json['cancelledAt']),
      source: _text(json['source']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
      estimateOf: ReEstimateOf.parse(json['estimateOf']),
      price: reNumOrNull(json['price']),
      paymentStatus: _text(json['paymentStatus']).toLowerCase(),
      paidAt: reDate(json['paidAt']),
      answerBy: reDate(json['answerBy']),
      settledAt: reDate(json['settledAt']),
      refundedAt: reDate(json['refundedAt']),
      refundReason: _text(json['refundReason']).toLowerCase(),
    );
  }

  bool get isOpen => ReRequestStatus.open.contains(status);

  /// A paid estimate (RE3): the website's, never the app's to change.
  bool get isEstimate => kind == ReRequestKind.estimate;

  /// The agency answers it (else the owner).
  bool get answeredByAgency => agencyId.isNotEmpty;
}

/// `re_properties/{id}/private/ownership` (spec 2.6): never public.
class ReOwnership {
  /// One of the region's `ownershipProofs`.
  final String type;
  final String url;
  final DateTime? uploadedAt;
  final String uploadedBy;

  const ReOwnership({required this.type, required this.url, this.uploadedAt, this.uploadedBy = ''});

  static ReOwnership? parse(Map<String, dynamic>? json) {
    if (json == null) return null;
    final String url = _text(json['url']);
    if (url.isEmpty) return null;
    return ReOwnership(type: _text(json['type']), url: url, uploadedAt: reDate(json['uploadedAt']), uploadedBy: _text(json['uploadedBy']));
  }
}
