import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

import '../models/real_estate_model.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE, 9 Dec 2026): the rules
// the website and the Store panel already apply (sections 2.7, 2.8 and 3), for
// the customer's search and requests and the owner's properties and answers.
// The texts of the problems are translation keys (the screens add `.tr`).
//
// This file is the same in the Customer and the Driver app (copy it; md5
// checked), with lib/models/real_estate_model.dart. Unit tested in
// test/real_estate_rules_test.dart.

/// Amounts (spec 2): in the main unit of the region's currency, whole numbers
/// for XAF, XOF, GNF and RWF, at most 2 decimals for the others.
abstract final class ReMoney {
  static const Set<String> wholeCurrencies = {'XAF', 'XOF', 'GNF', 'RWF'};

  static bool isWhole(String currency) => wholeCurrencies.contains(currency.trim().toUpperCase());

  /// The decimals an amount in [currency] may have.
  static int decimals(String currency) => isWhole(currency) ? 0 : 2;

  /// [value] has no more than [decimals] decimals.
  static bool fits(num value, int decimals) {
    final num scaled = value * pow(10, decimals);
    return (scaled - scaled.round()).abs() < 1e-6;
  }

  /// What was typed ("12500", "12 500", "12500.5", "12500,50") as a number;
  /// null when it is not one. The fields take no thousands separator.
  static num? parse(String text) {
    final String t = text.replaceAll(RegExp(r'[\s  ]'), '').replaceAll(',', '.');
    if (t.isEmpty || !RegExp(r'^\d+(\.\d+)?$').hasMatch(t)) return null;
    return num.tryParse(t);
  }

  /// A whole number typed ("3"); null when it is not one.
  static int? parseWhole(String text) {
    final String t = text.trim();
    if (t.isEmpty || !RegExp(r'^\d+$').hasMatch(t)) return null;
    return int.tryParse(t);
  }
}

/// A search of the Real Estate home (spec 4.1). A null field does not filter.
class ReSearch {
  /// [RePurpose.rent] (rent or both), [RePurpose.sale] (sale or both), or null.
  final String? purpose;
  final String? typeId;
  final String? city;
  final num? minPrice;
  final num? maxPrice;
  final int? minBedrooms;

  const ReSearch({this.purpose, this.typeId, this.city, this.minPrice, this.maxPrice, this.minBedrooms});

  /// The filters set besides the purpose (the badge on the Filters button).
  int get filterCount => (typeId != null ? 1 : 0) + (city != null ? 1 : 0) + (minPrice != null || maxPrice != null ? 1 : 0) + (minBedrooms != null ? 1 : 0);
}

/// What stops a client's request (spec 3 and 4.3).
enum ReRequestProblem {
  notAvailable('This property is no longer available.'),
  ownProperty('You cannot send a request on your own property.'),
  notAccepted('This property does not take this request.'),
  alreadyOpen('You already have an open request of this kind for this property.'),
  slotRequired('Choose at least one preferred date for the visit.'),
  tooManySlots('Choose two preferred dates at most.'),
  slotInvalid('A preferred date is not valid.'),
  slotPast('A preferred date is in the past.'),
  sameSlots('The two preferred dates are the same.'),
  messageTooLong('The message is too long (1000 characters at most).'),
  priceInvalid('Enter an offered price above 0.'),
  priceWhole('Amounts in this currency are whole numbers.'),
  priceDecimals('Amounts have 2 decimals at most.');

  const ReRequestProblem(this.message);

  /// Its translation key.
  final String message;
}

/// What stops an owner's save (spec 2.6, 5.4).
enum RePropertyProblem {
  typeRequired('Choose the type of property.'),
  titleRequired('Enter a title.'),
  titleTooLong('The title is too long (120 characters at most).'),
  descriptionTooLong('The description is too long (5000 characters at most).'),
  cityRequired('Enter the city.'),
  rentRequired('Enter the rent per month.'),
  depositInvalid('The deposit is 0 to 24 months.'),
  chargesInvalid('Enter valid monthly charges.'),
  saleRequired('Enter the sale price, or choose Price on request.'),
  amountWhole('Amounts in this currency are whole numbers.'),
  amountDecimals('Amounts have 2 decimals at most.'),
  areaInvalid('Enter a valid area in m² (2 decimals at most).'),
  roomsInvalid('Bedrooms, bathrooms and floors are whole numbers.'),
  tooManyPhotos('Too many photos for this region.'),
  videoInvalid('The video link must start with https://'),
  photoRequired('Add at least one photo before sending.'),
  proofRequired('Add the proof of ownership before sending.');

  const RePropertyProblem(this.message);

  /// Its translation key.
  final String message;
}

/// What stops an owner's answer (spec 2.8, 5.5).
enum ReAnswerProblem {
  notYours('This request is answered by the agency.'),
  notAllowed('This request cannot be moved to this status.'),
  visitRequired('Choose the date and time of the visit.'),
  visitPast('The visit cannot be in the past.'),
  reasonRequired('Write the reason to the client.'),
  textTooLong('The message is too long (1000 characters at most).');

  const ReAnswerProblem(this.message);

  /// Its translation key.
  final String message;
}

abstract final class ReRules {
  static const int titleMax = 120;
  static const int descriptionMax = 5000;
  static const int messageMax = 1000;
  static const int maxSlots = 2;
  static const int depositMonthsMax = 24;

  // ---------------------------------------------------------------------------
  // The client's search (spec 3 and 4.1)
  // ---------------------------------------------------------------------------

  /// Shown to the client: published, in the section, in the client's regions
  /// as the app's other lists (none known: every region).
  static bool listed(ReProperty p, {required String sectionId, required List<String> customerRegions}) =>
      p.sectionId == sectionId && p.isPublished && (customerRegions.isEmpty || customerRegions.contains(p.regionId));

  /// Featured first, then the latest `publishedAt` (none last), then the
  /// latest created, then id.
  static int byShowOrder(ReProperty a, ReProperty b) {
    if (a.featured != b.featured) return a.featured ? -1 : 1;
    final int byPublished = _latestFirst(a.publishedAt, b.publishedAt);
    if (byPublished != 0) return byPublished;
    final int byCreated = _latestFirst(a.createdAt, b.createdAt);
    return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
  }

  static int _latestFirst(DateTime? x, DateTime? y) {
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    return y.compareTo(x);
  }

  /// The prices a search's range is compared with: the rent per month when
  /// looking to rent, the sale price when looking to buy (none when "Price on
  /// request"), both when either.
  static List<num> searchPrices(ReProperty p, String? purpose) => [
        if (purpose != RePurpose.sale && p.forRent && p.rent != null) p.rent!.amount,
        if (purpose != RePurpose.rent && p.forSale && p.sale != null && !p.sale!.onRequest && p.sale!.price != null) p.sale!.price!,
      ];

  /// [p] answers the search [s] (spec 4.1: to rent or to buy, type, city,
  /// price range, bedrooms).
  static bool matches(ReProperty p, ReSearch s) {
    if (s.purpose == RePurpose.rent && !p.forRent) return false;
    if (s.purpose == RePurpose.sale && !p.forSale) return false;
    if (s.typeId != null && p.typeId != s.typeId) return false;
    if (s.city != null && !sameCity(p.city, s.city!)) return false;
    if (s.minBedrooms != null && (p.features.bedrooms ?? -1) < s.minBedrooms!) return false;
    if (s.minPrice != null || s.maxPrice != null) {
      final bool inRange = searchPrices(p, s.purpose).any((x) => (s.minPrice == null || x >= s.minPrice!) && (s.maxPrice == null || x <= s.maxPrice!));
      if (!inRange) return false;
    }
    return true;
  }

  static bool sameCity(String a, String b) => a.trim().toLowerCase() == b.trim().toLowerCase();

  /// The cities of [properties], each once (its first spelling), sorted.
  static List<String> cities(Iterable<ReProperty> properties) {
    final Map<String, String> byKey = {};
    for (final ReProperty p in properties) {
      final String city = p.city.trim();
      if (city.isNotEmpty) byKey.putIfAbsent(city.toLowerCase(), () => city);
    }
    return byKey.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  // ---------------------------------------------------------------------------
  // The client's requests (spec 2.8, 3, 4.3, 4.4)
  // ---------------------------------------------------------------------------

  /// The requests [p] accepts (spec 3): a visit always, renting when it is for
  /// rent, buying when it is for sale.
  static List<String> kindsAccepted(ReProperty p) => [ReRequestKind.visit, if (p.forRent) ReRequestKind.rent, if (p.forSale) ReRequestKind.buy];

  /// The client is the property's owner or the agency user who added it.
  static bool isOwnProperty(ReProperty p, String clientId) => clientId.isNotEmpty && (p.ownerId == clientId || p.agentId == clientId);

  /// [clientId] has an open request of [kind] on [propertyId] (spec 3: one at
  /// a time).
  static bool hasOpenRequest(Iterable<ReRequest> requests, {required String clientId, required String propertyId, required String kind}) =>
      requests.any((r) => r.clientId == clientId && r.propertyId == propertyId && r.kind == kind && r.isOpen);

  /// The preferred dates (spec 3): one or two from now (two different ones),
  /// at least one for a visit.
  static ReRequestProblem? slotsProblem(List<ReSlot> slots, {required String kind, required DateTime now}) {
    if (slots.length > maxSlots) return ReRequestProblem.tooManySlots;
    if (kind == ReRequestKind.visit && slots.isEmpty) return ReRequestProblem.slotRequired;
    final DateTime today = DateTime(now.year, now.month, now.day);
    for (final ReSlot s in slots) {
      final DateTime? at = s.at;
      if (at == null) return ReRequestProblem.slotInvalid;
      if (DateTime(at.year, at.month, at.day).isBefore(today)) return ReRequestProblem.slotPast;
      if (s.time.isNotEmpty && at.isBefore(now)) return ReRequestProblem.slotPast;
    }
    if (slots.length == 2 && slots[0] == slots[1]) return ReRequestProblem.sameSlots;
    return null;
  }

  /// What stops [clientId]'s request of [kind] on [property]; null: it can go.
  /// [clientRequests]: the client's requests as the server has them.
  static ReRequestProblem? requestProblem({
    required ReProperty property,
    required String kind,
    required String clientId,
    required Iterable<ReRequest> clientRequests,
    required List<ReSlot> slots,
    required String message,
    num? offeredPrice,
    required DateTime now,
  }) {
    if (!property.isPublished) return ReRequestProblem.notAvailable;
    if (isOwnProperty(property, clientId)) return ReRequestProblem.ownProperty;
    if (!kindsAccepted(property).contains(kind)) return ReRequestProblem.notAccepted;
    if (hasOpenRequest(clientRequests, clientId: clientId, propertyId: property.id, kind: kind)) return ReRequestProblem.alreadyOpen;
    final ReRequestProblem? slot = slotsProblem(slots, kind: kind, now: now);
    if (slot != null) return slot;
    if (message.trim().length > messageMax) return ReRequestProblem.messageTooLong;
    if (kind == ReRequestKind.buy && offeredPrice != null) {
      if (offeredPrice <= 0) return ReRequestProblem.priceInvalid;
      final int d = ReMoney.decimals(property.currency);
      if (!ReMoney.fits(offeredPrice, d)) return d == 0 ? ReRequestProblem.priceWhole : ReRequestProblem.priceDecimals;
    }
    return null;
  }

  /// The new request `re_requests/{id}` (spec 2.8, 4.3): the property's
  /// section, region, currency and who answers it copied, `status: "new"`,
  /// `source: "app"`, server times. No answer, no payment field.
  static Map<String, dynamic> newRequest({
    required String id,
    required ReProperty property,
    required String kind,
    required String clientId,
    required String message,
    required List<ReSlot> slots,
    num? offeredPrice,
  }) =>
      {
        'id': id,
        'kind': kind,
        'propertyId': property.id,
        'sectionId': property.sectionId,
        'regionId': property.regionId,
        'currency': property.currency,
        'clientId': clientId,
        'ownerId': property.ownerId,
        'agencyId': property.agencyId,
        'agentId': property.agentId,
        'message': message.trim(),
        'preferredSlots': [for (final ReSlot s in slots) s.toJson()],
        'offeredPrice': kind == ReRequestKind.buy ? offeredPrice : null,
        'status': ReRequestStatus.newRequest,
        'source': 'app',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The client may cancel only while the request is new (spec 3), and never
  /// a paid estimate (RE3: the server refunds it when the agency refuses or
  /// does not answer in time).
  static bool canCancel(ReRequest r, String clientId) => clientId.isNotEmpty && r.clientId == clientId && r.status == ReRequestStatus.newRequest && !r.isEstimate;

  /// The fields a cancellation writes.
  static Map<String, dynamic> cancelWrite() => {
        'status': ReRequestStatus.cancelled,
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Latest first (`createdAt`, then id).
  static int latestFirst(ReRequest a, ReRequest b) {
    final int byCreated = _latestFirst(a.createdAt, b.createdAt);
    return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
  }

  // ---------------------------------------------------------------------------
  // Paid estimates (APP-SPEC-RE3-PAID-ESTIMATE 3.1, RE3b 3.1): shown only
  // ---------------------------------------------------------------------------

  /// The only photo links shown (RE3b 4): Firebase Storage download links.
  static const String storageLinkStart = 'https://firebasestorage.googleapis.com/';
  static const int estimatePhotosMax = 6;
  static const int estimatePhotoLinkMax = 1000;

  /// The photos of an estimate to show (RE3b 3.1, 4): links that start with
  /// [storageLinkStart] (or [alsoStart], the Storage emulator of a local test
  /// build), without spaces, quotes or angle brackets, at most 1000
  /// characters, each once, the first 6. Anything else is ignored.
  static List<String> estimatePhotos(Iterable<String> links, {String? alsoStart}) {
    final List<String> out = [];
    for (final String raw in links) {
      final String link = raw.trim();
      final bool known = link.startsWith(storageLinkStart) || (alsoStart != null && alsoStart.isNotEmpty && link.startsWith(alsoStart));
      if (!known || link.length > estimatePhotoLinkMax || RegExp('[\\s"\'<>]').hasMatch(link) || out.contains(link)) continue;
      out.add(link);
      if (out.length == estimatePhotosMax) break;
    }
    return out;
  }

  /// The estimate waits for the agency, its price held by Spideli (RE3 3.1:
  /// "The agency answers by {answerBy}").
  static bool estimateAwaitsAnswer(ReRequest r) => r.isEstimate && r.paymentStatus == ReEstimatePayment.paid && r.isOpen;

  /// The agency's range once it answered done (RE3 3.1), lower first; null
  /// without both ends.
  static (num, num)? estimateRange(ReRequest r) {
    final num? a = r.answer?.estimateMin;
    final num? b = r.answer?.estimateMax;
    if (!r.isEstimate || r.status != ReRequestStatus.done || a == null || b == null) return null;
    return a <= b ? (a, b) : (b, a);
  }

  static const String _idChars = 'abcdefghijklmnopqrstuvwxyz0123456789';

  /// `<prefix>_<milliseconds>_<10 lowercase letters / digits>`.
  static String newId(String prefix, DateTime now, [Random? random]) {
    final Random r = random ?? Random.secure();
    final String tail = String.fromCharCodes(List<int>.generate(10, (_) => _idChars.codeUnitAt(r.nextInt(_idChars.length))));
    return '${prefix}_${now.millisecondsSinceEpoch}_$tail';
  }

  /// A request's id (`rer_...`, spec 2.8).
  static String newRequestId(DateTime now, [Random? random]) => newId('rer', now, random);

  /// A property's id (`rep_...`, spec 2.6).
  static String newPropertyId(DateTime now, [Random? random]) => newId('rep', now, random);

  /// "YYYY-MM-DD" of [d].
  static String slotDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// "HH:MM".
  static String slotTime(int hour, int minute) => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  // ---------------------------------------------------------------------------
  // The owner (spec 2.5, 2.7, 5)
  // ---------------------------------------------------------------------------

  /// A Real Estate owner (spec 2.5): an owner account with the module in its
  /// `serviceTypes`.
  static bool isRealEstateOwner({required bool isOwner, required Iterable<String> serviceTypes}) => isOwner && serviceTypes.any(isRealEstateFlag);

  /// Approved (spec 2.5): `isDocumentVerify == true || isAutoVerify == true`.
  static bool ownerApproved({bool? isDocumentVerify, bool? isAutoVerify}) => isDocumentVerify == true || isAutoVerify == true;

  /// The owner can change [p] (spec 2.7): their own, not managed by an agency,
  /// not rented, sold or archived.
  static bool ownerCanEdit(ReProperty p, String uid) => uid.isNotEmpty && p.ownerId == uid && !p.managedByAgency && !ReStatus.locked.contains(p.status);

  /// "Save as draft" is offered: a new property or a draft. A property already
  /// sent goes back to the admin when it is changed.
  static bool canSaveAsDraft(String? current) => current == null || current.isEmpty || current == ReStatus.draft;

  /// The status a save leaves a property in (spec 2.7, the Store panel's
  /// `nextStatus`). [current]: null for a new property. [send]: "Send for
  /// review"; a property past the draft is sent again whenever it is saved.
  /// Published at once only where the region does not review, the owner is
  /// approved and the proof is there.
  static String nextStatus({String? current, required bool send, required bool reviewProperties, required bool ownerApproved, required bool hasProof}) {
    if (ReStatus.locked.contains(current)) throw StateError('A ${current!} property cannot be changed');
    if (!send && canSaveAsDraft(current)) return ReStatus.draft;
    if (!reviewProperties && ownerApproved && hasProof) return ReStatus.published;
    return ReStatus.pending;
  }

  /// An https link with a host.
  static bool isHttps(String url) {
    final Uri? u = Uri.tryParse(url.trim());
    return u != null && u.scheme == 'https' && u.host.isNotEmpty;
  }

  /// What stops the owner's save of [p]; null: it can be saved. [sending]: the
  /// save sends it (it then needs a photo and the proof).
  static RePropertyProblem? propertyProblem(ReProperty p, {required bool sending, required bool hasProof, required int maxPhotos}) {
    if (p.typeId.isEmpty) return RePropertyProblem.typeRequired;
    if (p.title.trim().isEmpty) return RePropertyProblem.titleRequired;
    if (p.title.trim().length > titleMax) return RePropertyProblem.titleTooLong;
    if (p.description.trim().length > descriptionMax) return RePropertyProblem.descriptionTooLong;
    if (p.city.trim().isEmpty) return RePropertyProblem.cityRequired;
    final int d = ReMoney.decimals(p.currency);
    final RePropertyProblem decimals = d == 0 ? RePropertyProblem.amountWhole : RePropertyProblem.amountDecimals;
    if (p.forRent) {
      final ReRent? rent = p.rent;
      if (rent == null || rent.amount <= 0) return RePropertyProblem.rentRequired;
      if (!ReMoney.fits(rent.amount, d)) return decimals;
      if (rent.depositMonths < 0 || rent.depositMonths > depositMonthsMax) return RePropertyProblem.depositInvalid;
      if (rent.charges < 0) return RePropertyProblem.chargesInvalid;
      if (!ReMoney.fits(rent.charges, d)) return decimals;
    }
    if (p.forSale) {
      final ReSale? sale = p.sale;
      if (sale == null || (!sale.onRequest && (sale.price == null || sale.price! <= 0))) return RePropertyProblem.saleRequired;
      if (!sale.onRequest && !ReMoney.fits(sale.price!, d)) return decimals;
    }
    for (final num? area in [p.features.area, p.features.landArea]) {
      if (area != null && (area <= 0 || !ReMoney.fits(area, 2))) return RePropertyProblem.areaInvalid;
    }
    for (final int? n in [p.features.bedrooms, p.features.bathrooms, p.features.floors]) {
      if (n != null && n < 0) return RePropertyProblem.roomsInvalid;
    }
    if (p.photos.length > maxPhotos) return RePropertyProblem.tooManyPhotos;
    if (p.videoUrl.trim().isNotEmpty && !isHttps(p.videoUrl)) return RePropertyProblem.videoInvalid;
    if (sending) {
      if (p.photos.isEmpty) return RePropertyProblem.photoRequired;
      if (!hasProof) return RePropertyProblem.proofRequired;
    }
    return null;
  }

  /// The fields the owner writes for [p] (spec 2.6, 5.4): their own property
  /// (`managedBy: "owner"`, no agency), `featured: false`, [status] from
  /// [nextStatus], `publishedAt` only when it is published at once, the
  /// creation fields only for a new one. Never the admin's fields
  /// (`refusedReason`, `review`).
  static Map<String, dynamic> ownerPropertyWrite(ReProperty p, {required String uid, required String status, required bool isNew}) => {
        'id': p.id,
        'sectionId': p.sectionId,
        'regionId': p.regionId,
        'currency': p.currency,
        'typeId': p.typeId,
        'purpose': p.purpose,
        'title': p.title.trim(),
        'description': p.description.trim(),
        'rent': p.forRent ? p.rent?.toJson() : null,
        'sale': p.forSale ? p.sale?.toJson() : null,
        'address': ReAddress(address: p.address.address.trim(), locality: p.address.locality.trim(), landmark: p.address.landmark.trim()).toJson(),
        'city': p.city.trim(),
        'district': p.address.locality.trim(),
        'location': p.location?.toJson(),
        'features': p.features.toJson(),
        'photos': p.photos,
        'videoUrl': p.videoUrl.trim(),
        'availableFrom': p.availableFrom == null ? null : Timestamp.fromDate(p.availableFrom!),
        'managedBy': ReManagedBy.owner,
        'ownerId': uid,
        'agencyId': '',
        'agentId': '',
        'status': status,
        'featured': false,
        if (status == ReStatus.published) 'publishedAt': FieldValue.serverTimestamp(),
        if (isNew) 'createdBy': 'owner:$uid',
        if (isNew) 'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// `re_properties/{id}/private/ownership` (spec 2.6).
  static Map<String, dynamic> ownershipWrite({required String type, required String url, required String uid}) => {
        'type': type,
        'url': url,
        'uploadedAt': FieldValue.serverTimestamp(),
        'uploadedBy': 'owner:$uid',
      };

  /// The requests the owner answers (spec 5.5): theirs, with no agency.
  static bool ownerAnswers(ReRequest r, String uid) => uid.isNotEmpty && r.ownerId == uid && r.agencyId.isEmpty;

  /// The statuses the one answering may move [current] to (spec 2.8).
  static List<String> nextAnswerStatuses(String current) => switch (current) {
        ReRequestStatus.newRequest => const [ReRequestStatus.inProgress, ReRequestStatus.visitPlanned, ReRequestStatus.done, ReRequestStatus.refused],
        ReRequestStatus.inProgress => const [ReRequestStatus.visitPlanned, ReRequestStatus.done, ReRequestStatus.refused],
        ReRequestStatus.visitPlanned => const [ReRequestStatus.done, ReRequestStatus.refused],
        _ => const <String>[],
      };

  /// What stops [uid]'s answer moving [r] to [to]; null: it can go.
  static ReAnswerProblem? answerProblem(ReRequest r, {required String uid, required String to, required String text, DateTime? visitAt, required DateTime now}) {
    if (!ownerAnswers(r, uid)) return ReAnswerProblem.notYours;
    if (!nextAnswerStatuses(r.status).contains(to)) return ReAnswerProblem.notAllowed;
    if (to == ReRequestStatus.visitPlanned) {
      if (visitAt == null) return ReAnswerProblem.visitRequired;
      if (visitAt.isBefore(now)) return ReAnswerProblem.visitPast;
    }
    if (to == ReRequestStatus.refused && text.trim().isEmpty) return ReAnswerProblem.reasonRequired;
    if (text.trim().length > messageMax) return ReAnswerProblem.textTooLong;
    return null;
  }

  /// The fields an answer writes (spec 5.5): the status, `answer {text,
  /// visitAt?, by}`, `answeredAt`, `updatedAt`. A planned visit is kept when
  /// the request is then set to done.
  static Map<String, dynamic> answerWrite(ReRequest r, {required String to, required String text, DateTime? visitAt, required String by}) {
    final DateTime? visit = visitAt ?? (to == ReRequestStatus.done ? r.answer?.visitAt : null);
    return {
      'status': to,
      'answer': {'text': text.trim(), if (visit != null) 'visitAt': Timestamp.fromDate(visit), 'by': by},
      'answeredAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  /// The client as the one answering sees them (spec 1): first name and the
  /// initial of the last name ("Asha K.").
  static String clientShortName(String firstName, String lastName) {
    final String first = firstName.trim();
    final String last = lastName.trim();
    final String initial = last.isEmpty ? '' : '${String.fromCharCode(last.runes.first).toUpperCase()}.';
    return [first, initial].where((x) => x.isNotEmpty).join(' ');
  }

  /// The client's phone is hidden once they cancelled (spec 5.5).
  static bool showsClientPhone(ReRequest r) => r.status != ReRequestStatus.cancelled;

  /// The number to call: `countryCode` + `phoneNumber` (the number may carry
  /// its code already, as owners' do).
  static String phoneOf(String countryCode, String phoneNumber) {
    final String number = phoneNumber.replaceAll(RegExp(r'[\s\-().]'), '');
    if (number.isEmpty) return '';
    if (number.startsWith('+')) return number;
    final String code = countryCode.trim();
    if (code.isEmpty) return number;
    return '${code.startsWith('+') ? code : '+$code'}$number';
  }
}
