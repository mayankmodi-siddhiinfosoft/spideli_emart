import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 2; the app's design is
// .qa/specs/COMMODITIES-DESIGN.md): offers and needs of raw materials. The
// admin keeps the catalogue (categories, products), checks and publishes the
// posts and makes the deals; the website's server creates, edits, extends and
// withdraws the posts, records "I'm interested" and takes the payments. The
// app reads, and writes only the customer's documents (spec 3.5, 3.6): never a
// `com_*` document, a counter, a wallet line nor `commoditiesDocumentVerify:
// true`.
//
// Every field is named as the spec names it. The models read leniently
// (numbers from int, double or text; dates from Timestamps, milliseconds or
// ISO text; photo lists keep https links only) and never throw.
//
// Nobody sees who posted, who is interested nor the proposed prices (C6, C7,
// design D8): a post's `ownerId` and a deal's `buyerId` / `sellerId` are kept
// private and only compared with the signed-in customer's uid.
//
// Unit tested in test/commodities_rules_test.dart.

/// The Commodities section's `serviceTypeFlag` (spec 2.1).
const String commoditiesFlag = 'commodities-service';

/// Whether a section's flag [flag] is the Commodities one.
bool isCommoditiesFlag(String? flag) => (flag ?? '').trim().toLowerCase() == commoditiesFlag;

/// `documents.type` of the documents a Commodities customer sends (spec 2.7).
const String commoditiesDocumentType = 'commodities';

/// `users/{uid}` field of the documents' check (spec 2.7): missing = not
/// sent, false = being checked (or a document refused), true = approved (set
/// by the admin's review only; the app writes only false).
const String commoditiesVerifyField = 'commoditiesDocumentVerify';

/// The Commodities collections (spec 2).
abstract final class ComCollections {
  static const String items = 'com_items';
  static const String interests = 'com_interests';
  static const String deals = 'com_deals';
  static const String categories = 'com_categories';
  static const String products = 'com_products';
  static const String settings = 'com_settings';
}

/// The Storage folders, under the customer's uid (spec 3.5, 4).
abstract final class ComStorage {
  static const String documents = 'commodities_documents';
  static const String items = 'commodities_items';
}

/// A post's `status` (spec 2.6). [expired] is also how the app shows an open
/// post whose `validUntil` passed before the admin's hourly job (design D7).
abstract final class ComStatus {
  static const String waiting = 'waiting';
  static const String open = 'open';
  static const String inProgress = 'in_progress';
  static const String settled = 'settled';
  static const String cancelled = 'cancelled';
  static const String expired = 'expired';
  static const String refused = 'refused';

  static const List<String> all = [waiting, open, inProgress, settled, cancelled, expired, refused];
}

/// A deal's `status` (spec 2.5): `awaiting_payment` -> `paid` -> `settled`
/// through Spideli; `agreed` -> `settled` outside; `cancelled`.
abstract final class ComDealStatus {
  static const String awaitingPayment = 'awaiting_payment';
  static const String agreed = 'agreed';
  static const String paid = 'paid';
  static const String settled = 'settled';
  static const String cancelled = 'cancelled';

  static const List<String> all = [awaitingPayment, agreed, paid, settled, cancelled];
}

/// How a deal is paid (spec 2.5): through Spideli, or outside (the seller
/// owes the fee).
abstract final class ComDealPayment {
  static const String spideli = 'spideli';
  static const String outside = 'outside';
}

/// An interest's `status` (spec 2.4): `new` until Spideli makes a deal from
/// it (`chosen`); `declined` is not used yet.
abstract final class ComInterestStatus {
  static const String new_ = 'new';
  static const String chosen = 'chosen';
  static const String declined = 'declined';

  static const List<String> all = [new_, chosen, declined];
}

/// A post's centre, its `section` field (spec 2.3; C2): what someone has, or
/// what someone looks for. (Not the app's section: that is `sectionId`.)
abstract final class ComCentre {
  static const String available = 'available';
  static const String needs = 'needs';
}

/// A post's `kind` (spec 2.3).
abstract final class ComKind {
  static const String product = 'product';
  static const String service = 'service';
}

/// Spideli's fee (spec 2.3, 2.5; C9): `fixed` (an amount) or `percent` of
/// the agreed amount; a deal's fee also has its [amount].
class ComFee {
  static const String fixed = 'fixed';
  static const String percent = 'percent';

  final String type;
  final num? value;
  final num? amount;

  const ComFee({this.type = '', this.value, this.amount});

  /// Null when [value] is not a map.
  static ComFee? fromJson(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    return ComFee(type: comText(m['type']).toLowerCase(), value: comNum(m['value']), amount: comNum(m['amount']));
  }
}

/// A post (`com_items/{id}`, spec 2.3).
class ComItem {
  final String id;
  final String code;

  /// `section`: [ComCentre.available] or [ComCentre.needs].
  final String centre;
  final String kind;
  final String title;
  final String description;
  final String productId;
  final String productName;
  final num? quantity;
  final String unit;
  final String quality;

  /// Per unit, in [currency] (Available: the price; Needs: a target price).
  final num? price;
  final bool priceOnRequest;

  /// A service: what is offered (Available) or looked for (Needs).
  final String lookingFor;

  /// https links (product only, 0-5).
  final List<String> photos;
  final String regionId;
  final String currency;
  final String city;
  final DateTime? validUntil;
  final String sectionId;
  final String status;
  final int interestCount;
  final String refusedReason;
  final String cancelledBy;
  final ComFee? fee;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? publishedAt;
  final DateTime? checkedAt;
  final DateTime? expiredAt;
  final DateTime? settledAt;
  final DateTime? cancelledAt;

  /// The poster: never shown (C7), only compared ([ownedBy]).
  final String _ownerId;

  const ComItem({
    required this.id,
    this.code = '',
    this.centre = ComCentre.available,
    this.kind = ComKind.product,
    this.title = '',
    this.description = '',
    this.productId = '',
    this.productName = '',
    this.quantity,
    this.unit = '',
    this.quality = '',
    this.price,
    this.priceOnRequest = false,
    this.lookingFor = '',
    this.photos = const [],
    this.regionId = '',
    this.currency = '',
    this.city = '',
    this.validUntil,
    this.sectionId = '',
    this.status = '',
    this.interestCount = 0,
    this.refusedReason = '',
    this.cancelledBy = '',
    this.fee,
    this.source = '',
    this.createdAt,
    this.updatedAt,
    this.publishedAt,
    this.checkedAt,
    this.expiredAt,
    this.settledAt,
    this.cancelledAt,
    String ownerId = '',
    // A named parameter cannot be private: the field is set from it.
    // ignore: prefer_initializing_formals
  }) : _ownerId = ownerId;

  factory ComItem.fromJson(Map<String, dynamic> json, {required String id}) => ComItem(
        id: id,
        code: comText(json['code']),
        centre: comText(json['section']).toLowerCase() == ComCentre.needs ? ComCentre.needs : ComCentre.available,
        kind: comText(json['kind']).toLowerCase() == ComKind.service ? ComKind.service : ComKind.product,
        title: comText(json['title']),
        description: comText(json['description']),
        productId: comText(json['productId']),
        productName: comText(json['productName']),
        quantity: comNum(json['quantity']),
        unit: comText(json['unit']),
        quality: comText(json['quality']),
        price: comNum(json['price']),
        priceOnRequest: comBool(json['priceOnRequest']),
        lookingFor: comText(json['lookingFor']),
        photos: comLinks(json['photos']),
        regionId: comText(json['regionId']),
        currency: comText(json['currency']).toUpperCase(),
        city: comText(json['city']),
        validUntil: comDate(json['validUntil']),
        sectionId: comText(json['sectionId']),
        status: comText(json['status']).toLowerCase(),
        interestCount: comInt(json['interestCount']),
        refusedReason: comText(json['refusedReason']),
        cancelledBy: comText(json['cancelledBy']),
        fee: ComFee.fromJson(json['fee']),
        source: comText(json['source']),
        createdAt: comDate(json['createdAt']),
        updatedAt: comDate(json['updatedAt']),
        publishedAt: comDate(json['publishedAt']),
        checkedAt: comDate(json['checkedAt']),
        expiredAt: comDate(json['expiredAt']),
        settledAt: comDate(json['settledAt']),
        cancelledAt: comDate(json['cancelledAt']),
        ownerId: comText(json['ownerId']),
      );

  /// Whether the signed-in customer [uid] posted it ('' never does).
  bool ownedBy(String uid) => uid.isNotEmpty && _ownerId == uid;

  bool get isProduct => kind == ComKind.product;

  bool get isService => kind == ComKind.service;

  bool get isNeed => centre == ComCentre.needs;

  bool get isAvailable => centre == ComCentre.available;

  /// The first photo, '' for none (the card shows a placeholder).
  String get cover => photos.isEmpty ? '' : photos.first;
}

/// "I'm interested" (`com_interests/{id}`, spec 2.4): the signed-in
/// customer's own only (rules: its author reads it, never the poster, C6).
/// [itemTitle], [kind] and [unit] are read when the website copies them
/// (design D9); the post itself is not readable once it leaves `open`.
class ComInterest {
  final String id;
  final String itemId;
  final String itemCode;
  final String itemTitle;
  final String kind;
  final String unit;
  final String userId;
  final num? price;
  final num? quantity;
  final String message;
  final String status;
  final String sectionId;
  final String regionId;
  final String currency;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ComInterest({
    required this.id,
    this.itemId = '',
    this.itemCode = '',
    this.itemTitle = '',
    this.kind = '',
    this.unit = '',
    this.userId = '',
    this.price,
    this.quantity,
    this.message = '',
    this.status = ComInterestStatus.new_,
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.source = '',
    this.createdAt,
    this.updatedAt,
  });

  factory ComInterest.fromJson(Map<String, dynamic> json, {required String id}) => ComInterest(
        id: id,
        itemId: comText(json['itemId']),
        itemCode: comText(json['itemCode']),
        itemTitle: comText(json['itemTitle']),
        kind: comText(json['kind']).toLowerCase(),
        unit: comText(json['unit']),
        userId: comText(json['userId']),
        price: comNum(json['price']),
        quantity: comNum(json['quantity']),
        message: comText(json['message']),
        status: comText(json['status']).isEmpty ? ComInterestStatus.new_ : comText(json['status']).toLowerCase(),
        sectionId: comText(json['sectionId']),
        regionId: comText(json['regionId']),
        currency: comText(json['currency']).toUpperCase(),
        source: comText(json['source']),
        createdAt: comDate(json['createdAt']),
        updatedAt: comDate(json['updatedAt']),
      );

  /// What the browser's status stream carries (design D1).
  Map<String, dynamic> toStatus() => {'id': id, 'price': price, 'quantity': quantity, 'message': message, 'status': status};
}

/// A deal Spideli made (`com_deals/{id}`, spec 2.5). Its buyer and seller
/// are kept private: the app never shows the other side (D8).
class ComDeal {
  final String id;
  final String itemId;
  final String itemCode;
  final String itemTitle;
  final String kind;
  final String unit;
  final String interestId;
  final num? amount;
  final String currency;
  final ComFee? fee;
  final String payment;
  final String status;
  final String paymentMethod;
  final DateTime? paidAt;
  final num? sellerPaid;
  final num? refunded;
  final bool feeReceived;
  final String regionId;
  final String sectionId;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? settledAt;
  final DateTime? cancelledAt;
  final String _buyerId;
  final String _sellerId;

  const ComDeal({
    required this.id,
    this.itemId = '',
    this.itemCode = '',
    this.itemTitle = '',
    this.kind = '',
    this.unit = '',
    this.interestId = '',
    this.amount,
    this.currency = '',
    this.fee,
    this.payment = '',
    this.status = '',
    this.paymentMethod = '',
    this.paidAt,
    this.sellerPaid,
    this.refunded,
    this.feeReceived = false,
    this.regionId = '',
    this.sectionId = '',
    this.createdAt,
    this.updatedAt,
    this.settledAt,
    this.cancelledAt,
    String buyerId = '',
    String sellerId = '',
    // Named parameters cannot be private: the fields are set from them.
    // ignore: prefer_initializing_formals
  })  : _buyerId = buyerId,
        // ignore: prefer_initializing_formals
        _sellerId = sellerId;

  factory ComDeal.fromJson(Map<String, dynamic> json, {required String id}) => ComDeal(
        id: id,
        itemId: comText(json['itemId']),
        itemCode: comText(json['itemCode']),
        itemTitle: comText(json['itemTitle']),
        kind: comText(json['kind']).toLowerCase(),
        unit: comText(json['unit']),
        interestId: comText(json['interestId']),
        amount: comNum(json['amount']),
        currency: comText(json['currency']).toUpperCase(),
        fee: ComFee.fromJson(json['fee']),
        payment: comText(json['payment']).toLowerCase(),
        status: comText(json['status']).toLowerCase(),
        paymentMethod: comText(json['paymentMethod']),
        paidAt: comDate(json['paidAt']),
        sellerPaid: comNum(json['sellerPaid']),
        refunded: comNum(json['refunded']),
        feeReceived: comBool(json['feeReceived']),
        regionId: comText(json['regionId']),
        sectionId: comText(json['sectionId']),
        createdAt: comDate(json['createdAt']),
        updatedAt: comDate(json['updatedAt']),
        settledAt: comDate(json['settledAt']),
        cancelledAt: comDate(json['cancelledAt']),
        buyerId: comText(json['buyerId']),
        sellerId: comText(json['sellerId']),
      );

  /// Whether the signed-in customer [uid] buys in this deal.
  bool buyerIs(String uid) => uid.isNotEmpty && _buyerId == uid;

  /// Whether the signed-in customer [uid] sells in this deal.
  bool sellerIs(String uid) => uid.isNotEmpty && _sellerId == uid;

  /// What the browser's status stream carries (design D1).
  Map<String, dynamic> toStatus() => {'status': status, 'amount': amount, 'currency': currency};
}

/// A category of products (`com_categories/{id}`, spec 2.2).
class ComCategory {
  final String id;
  final String name;
  final int order;
  final bool active;

  const ComCategory({required this.id, this.name = '', this.order = 0, this.active = false});

  factory ComCategory.fromJson(Map<String, dynamic> json, {required String id}) =>
      ComCategory(id: id, name: comText(json['name']), order: comInt(json['order']), active: comBool(json['active']));
}

/// A product of the admin's list (`com_products/{id}`, spec 2.2).
class ComProduct {
  final String id;
  final String name;
  final String categoryId;
  final List<String> units;
  final bool active;

  const ComProduct({required this.id, this.name = '', this.categoryId = '', this.units = const [], this.active = false});

  factory ComProduct.fromJson(Map<String, dynamic> json, {required String id}) => ComProduct(
        id: id,
        name: comText(json['name']),
        categoryId: comText(json['categoryId']),
        units: [
          for (final Object? u in (json['units'] is List ? json['units'] as List : const []))
            if (comText(u).isNotEmpty) comText(u),
        ],
        active: comBool(json['active']),
      );
}

/// The customer's region (spec 2.1; design D2): its id, its name and its
/// currency code (upper case).
class ComRegion {
  final String id;
  final String name;
  final String currency;

  const ComRegion({required this.id, this.name = '', this.currency = ''});

  @override
  bool operator ==(Object other) => other is ComRegion && other.id == id && other.name == name && other.currency == currency;

  @override
  int get hashCode => Object.hash(id, name, currency);

  @override
  String toString() => 'ComRegion($id, $name, $currency)';
}

/// Text from Firestore: '' for null, a map or a list.
String comText(Object? value) {
  if (value == null || value is Map || value is Iterable) return '';
  return value.toString().trim();
}

/// A number from Firestore or a form ("12", 12, 12.5, "12,5"); null otherwise.
num? comNum(Object? value) {
  if (value is num) return value.isFinite ? value : null;
  if (value is String) {
    final num? n = num.tryParse(value.trim().replaceAll(',', '.'));
    return n != null && n.isFinite ? n : null;
  }
  return null;
}

/// A whole number (a count, an order); 0 when not one.
int comInt(Object? value) {
  final num? n = comNum(value);
  return n == null ? 0 : n.toInt();
}

/// True only for `true` (or the text "true").
bool comBool(Object? value) => value == true || (value is String && value.trim().toLowerCase() == 'true');

/// A date from Firestore (Timestamp), a DateTime, milliseconds, ISO text or a
/// `{seconds|_seconds, nanoseconds|_nanoseconds}` map; null otherwise.
DateTime? comDate(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is num) return _comMillis(value);
  if (value is String && value.trim().isNotEmpty) {
    final String s = value.trim();
    final int? ms = int.tryParse(s);
    if (ms != null) return _comMillis(ms);
    return DateTime.tryParse(s)?.toLocal();
  }
  if (value is Map) {
    final num? seconds = comNum(value['seconds'] ?? value['_seconds']);
    if (seconds == null) return null;
    final num nanos = comNum(value['nanoseconds'] ?? value['_nanoseconds']) ?? 0;
    return _comMillis(seconds * 1000 + nanos / 1000000);
  }
  return null;
}

/// [ms] milliseconds since the epoch; null outside DateTime's range (a
/// wrong number would throw, and the models never throw).
DateTime? _comMillis(num ms) {
  if (!ms.isFinite || ms.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms.round());
}

/// The photo links of a post: https only (http too in a build on the local
/// emulators, whose Storage serves http).
List<String> comLinks(Object? value) {
  if (value is! Iterable) return const [];
  const bool emulator = bool.fromEnvironment('USE_FIREBASE_EMULATOR');
  return [
    for (final Object? v in value)
      if (v is String && (v.trim().startsWith('https://') || (emulator && v.trim().startsWith('http://')))) v.trim(),
  ];
}
