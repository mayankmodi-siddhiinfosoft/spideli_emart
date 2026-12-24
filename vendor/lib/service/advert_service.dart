import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/advert_payment_rules.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md): the
/// Firestore side of the adverts (AdvertRules, AdvertCheckouts): the
/// owner's stores in every region, their adverts, the price of the store's
/// zone and region, the payment methods, the store's own writes (never
/// `paymentStatus`, `payment` or `priority`), and the reads of a payment
/// request the website's server writes (the app never writes one: 23 Dec
/// 2026, AdvertPay). Tested with fake_cloud_firestore in
/// test/advert_service_test.dart.
abstract final class AdvertService {
  // Replaced by tests.
  static FirebaseFirestore Function() db = () => FireStoreUtils.fireStore;
  static String Function() uid = () => TransactionGuard.uid();
  /// The store user's Firebase ID token, for the server's payment API
  /// (AdvertCheckouts.bearerHeaders) once it is wired (AdvertPay).
  static Future<String?> Function() idToken = () async => await FirebaseAuth.instance.currentUser?.getIdToken();

  static CollectionReference<Map<String, dynamic>> get _ads => db().collection(CollectionName.advertisements);
  static CollectionReference<Map<String, dynamic>> get _checkouts => db().collection(AdvertCheckouts.collection);

  /// The zone prices (spec 3.1).
  static const String pricesCollection = 'advertisement_prices';

  static bool isEmployee(UserModel? user) => user?.role == Constant.userRoleEmployee;

  // ------------------------------------------------------------------ stores

  /// The stores whose adverts [user] manages (spec 4 items 0 and 0b): an
  /// owner's stores in every region (`vendors` where `author` is the owner),
  /// by name, without those whose owner deleted the account; an employee
  /// only their own store. An owner whose stores carry no `author` (older
  /// data) gets their current store.
  static Future<List<VendorModel>> stores(UserModel? user) async {
    final String own = (user?.vendorID ?? '').trim();
    if (user == null || isEmployee(user)) return own.isEmpty ? const [] : [?await _store(own)];
    final String owner = (user.id ?? '').trim().isNotEmpty ? user.id!.trim() : uid();
    final snap = await db().collection(CollectionName.vendors).where('author', isEqualTo: owner).get();
    final List<VendorModel> list = snap.docs.map((d) => VendorModel.fromJson({...d.data(), 'id': d.data()['id'] ?? d.id})).where((s) => !s.ownerDeleted).toList();
    if (list.isEmpty && own.isNotEmpty) return [?await _store(own)];
    list.sort((a, b) => (a.title ?? '').toLowerCase().compareTo((b.title ?? '').toLowerCase()));
    return list;
  }

  static Future<VendorModel?> _store(String id) async {
    final d = await db().collection(CollectionName.vendors).doc(id).get();
    final Map<String, dynamic>? data = d.data();
    return data == null ? null : VendorModel.fromJson({...data, 'id': data['id'] ?? d.id});
  }

  /// "Store name · Region" (spec 4 item 0); the name alone when the
  /// store's region is not known.
  static String storeLabel(VendorModel s) {
    final String name = (s.title ?? '').trim();
    final String region = (RegionService.regionById(s.regionId)?.name ?? '').trim();
    return region.isEmpty ? name : '$name · $region';
  }

  // ----------------------------------------------------------------- adverts

  /// Every advert of [storeIds], whatever its status (spec 4 item 0b), the
  /// newest first. Equality and `in` filters only: no index to deploy.
  static Future<List<AdvertisementModel>> advertsOf(Iterable<String> storeIds) async {
    final List<String> ids = storeIds.where((e) => e.isNotEmpty).toSet().toList();
    final List<AdvertisementModel> out = [];
    for (int i = 0; i < ids.length; i += 30) {
      final List<String> part = ids.sublist(i, i + 30 > ids.length ? ids.length : i + 30);
      final Query<Map<String, dynamic>> q = part.length == 1 ? _ads.where('vendorId', isEqualTo: part.first) : _ads.where('vendorId', whereIn: part);
      final snap = await q.get();
      out.addAll(snap.docs.map((d) => AdvertisementModel.fromJson({...d.data(), 'id': d.data()['id'] ?? d.id})));
    }
    int ms(AdvertisementModel a) => a.createdAt?.millisecondsSinceEpoch ?? 0;
    out.sort((a, b) => ms(b).compareTo(ms(a)));
    return out;
  }

  /// The advert [id] live (null while it cannot be read).
  static Stream<Map<String, dynamic>?> watchAdvert(String id) => _ads.doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The advert [id] as the server has it now (null when missing).
  static Future<Map<String, dynamic>?> readAdvert(String id) async {
    final s = await _ads.doc(id).get(const GetOptions(source: Source.server));
    return s.data() == null ? null : {...s.data()!, 'id': s.id};
  }

  // ------------------------------------------------------------------- price

  /// `advertisement_prices/{zoneId}` (null when the zone has none).
  static Future<Map<String, dynamic>?> prices(String? zoneId) async {
    if (zoneId == null || zoneId.trim().isEmpty) return null;
    final d = await db().collection(pricesCollection).doc(zoneId.trim()).get();
    return d.data();
  }

  /// The currency of [regionId] (spec 3.2), else the app's live one.
  static CurrencyModel? currencyOf(String? regionId) => RegionService.currencyForRegion(regionId) ?? RegionService.liveCurrency;

  /// The price of [ad] for [store]'s zone and region (spec 3.2): null when
  /// the zone has no price for the region. [cache]: the prices read already,
  /// by zone.
  static Future<AdvertQuote?> quote(AdvertisementModel ad, VendorModel store, {Map<String, Map<String, dynamic>?>? cache}) async {
    final DateTime? start = ad.startDate?.toDate();
    final DateTime? end = ad.endDate?.toDate();
    if (start == null || end == null) return null;
    await RegionService.ensureLoaded();
    final String? regionId = await RegionService.resolveStoreRegionId(store);
    final String zoneId = (store.zoneId ?? '').trim();
    if (zoneId.isEmpty || regionId == null || regionId.isEmpty) return null;
    final Map<String, dynamic>? doc = cache != null && cache.containsKey(zoneId) ? cache[zoneId] : await prices(zoneId);
    cache?[zoneId] = doc;
    final CurrencyModel? currency = currencyOf(regionId);
    return AdvertRules.quote(
      start: start,
      end: end,
      prices: doc,
      zoneId: zoneId,
      regionId: regionId,
      currency: (currency?.code ?? '').trim().toUpperCase(),
      decimals: currency?.decimalDigits ?? 0,
    );
  }

  /// The settings documents of the payment methods (AdvertPayMethods.
  /// settingsDocs), by method; one that cannot be read is off.
  static Future<Map<String, Map<String, dynamic>?>> paySettings() async {
    final Map<String, Map<String, dynamic>?> out = {};
    await Future.wait([
      for (final e in AdvertPayMethods.settingsDocs.entries)
        db().collection(CollectionName.settings).doc(e.value).get().then((s) => out[e.key] = s.data()).catchError((Object err) {
          debugPrint('advert payment: settings/${e.value} not read: ${err.runtimeType}');
          return out[e.key] = null;
        }),
    ]);
    return out;
  }

  /// The store's own wallet (`vendors/{storeId}.wallet_amount`) now.
  static Future<num?> storeBalance(String storeId) async {
    try {
      final d = await db().collection(CollectionName.vendors).doc(storeId).get();
      final Object? v = d.data()?['wallet_amount'];
      return v is num ? v : num.tryParse('${v ?? ''}');
    } catch (e) {
      debugPrint('advert payment: store balance not read: ${e.runtimeType}');
      return null;
    }
  }

  // ------------------------------------------------------------ the store's writes

  /// A new advert (spec 4 item 0, 3.5): for the chosen store, waiting for
  /// the admin (`pending`), not ranked (`priority` N/A), not paid. The
  /// fields of the form are [fields]; these are always the store's.
  static Map<String, dynamic> newAdvert(String id, String storeId, Map<String, dynamic> fields, {Timestamp? at}) {
    final Timestamp t = at ?? Timestamp.now();
    return {
      ...fields,
      'id': id,
      'vendorId': storeId,
      'status': AdvertRules.pending,
      'priority': AdvertRules.noPriority,
      'paymentStatus': false,
      'isPaused': null,
      'pauseNote': '',
      'canceledNote': '',
      'createdAt': t,
      'updatedAt': t,
    };
  }

  /// What a store's edit of [old] writes: the form's [fields], the store
  /// (never another once paid), the status for the admin to check again,
  /// and the time. Never `paymentStatus`, `payment`, `priority`,
  /// `createdAt` or the admin's notes.
  static Map<String, dynamic> editedAdvert(AdvertisementModel old, String storeId, Map<String, dynamic> fields, {Timestamp? at}) {
    final bool paid = old.paymentStatus == true;
    return {
      ...fields,
      'vendorId': paid ? (old.vendorId ?? storeId) : storeId,
      'status': AdvertRules.statusAfterEdit(old.status),
      'updatedAt': at ?? Timestamp.now(),
    }..removeWhere((k, _) => const {'paymentStatus', 'payment', 'priority', 'createdAt', 'id', 'canceledNote', 'isPaused', 'pauseNote'}.contains(k));
  }

  static Future<void> create(Map<String, dynamic> data) => _ads.doc(data['id'] as String).set(data);

  static Future<void> edit(String id, Map<String, dynamic> fields) => _ads.doc(id).update(fields);

  /// Pause or resume: only these fields (the model's other fields may be
  /// out of date: the server may have marked it paid meanwhile).
  static Future<void> setPaused(String id, {required bool paused, required String note}) =>
      _ads.doc(id).update({'isPaused': paused, 'pauseNote': paused ? note : '', 'updatedAt': Timestamp.now()});

  static Future<void> delete(String id) => _ads.doc(id).delete();

  // --------------------------------------------------------- the payment request

  // Written by the website's server only (its API, AdvertPay); the payer
  // and the store's users may read it (APP-PAYMENT-API-PROPOSAL.md 4).

  /// The request [id] live (null while it cannot be read).
  static Stream<Map<String, dynamic>?> watchCheckout(String id) =>
      _checkouts.doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The request [id] as the server has it now (null when it does not exist).
  static Future<Map<String, dynamic>?> readCheckout(String id) async {
    final s = await _checkouts.doc(id).get(const GetOptions(source: Source.server));
    return s.data() == null ? null : {...s.data()!, 'id': s.id};
  }
}
