import 'dart:convert';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/region_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateways.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';

/// Regions (management zones) and currency, per the Spideli app contract.
///
/// * Region of the driver: `users.regionId`, else the region of the driver's
///   zone when that zone serves exactly ONE region (`zone.regionIds`, legacy
///   `zone.regionId` when `regionIds` is absent), else none (= global).
/// * Live amounts (fares being quoted, wallet balance, minimum deposit) use the
///   driver's region currency: `regions/{id}.currencyId` -> `currencies/{id}`,
///   falling back to the globally active currency.
/// * History amounts (rides, rentals, parcels, orders) use the record's OWN
///   `regionId`, falling back to the live currency.
///
/// `regions` and `currencies` are small collections, read once and cached.
/// With an empty `regions` collection everything behaves as before regions.
class RegionService {
  RegionService._();

  // Always the app's own Firestore instance (see FireStoreUtils.init).
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  static final Map<String, RegionModel> _regions = {};
  static final Map<String, CurrencyModel> _currencies = {};
  static final Map<String, String?> _zoneRegionIds = {};
  static Future<void>? _loading;
  static bool _loaded = false;

  /// Globally active currency (`currencies.isActive == true`) - fallback only.
  static CurrencyModel? globalCurrency;

  /// Resolved region of the signed-in driver (explicit or via its zone).
  static String? driverRegionId;

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  static Future<void> ensureLoaded({bool force = false}) async {
    if (_loaded && !force) return;
    if (force) _loading = null;
    _loading ??= _load();
    await _loading;
  }

  static Future<void> _load() async {
    try {
      final results = await Future.wait([_db.collection(CollectionName.regions).get(), _db.collection(CollectionName.currencies).get()]);
      final bool fromCache = results.any((r) => r.metadata.isFromCache);
      if (keepsSnapshot(fromCache: fromCache, empty: results[0].docs.isEmpty)) {
        _regions.clear();
        for (final doc in results[0].docs) {
          final region = RegionModel.fromJson(doc.data(), docId: doc.id);
          if (region.id != null) _regions[region.id!] = region;
        }
      }
      if (keepsSnapshot(fromCache: fromCache, empty: results[1].docs.isEmpty)) {
        _currencies.clear();
        for (final doc in results[1].docs) {
          final currency = parseCurrency(doc.data(), docId: doc.id);
          _currencies[doc.id] = currency;
          if (currency.id != null && currency.id != doc.id) _currencies[currency.id!] = currency;
        }
      }
      // Firestore unreachable: the read falls back to the device cache without
      // an error (EMPTY on a fresh install). Kept for now, but not taken as
      // loaded: the next ensureLoaded() (each Real Estate screen calls it)
      // reads the server again. Before, a first start offline left the
      // regions and currencies empty until the app was restarted.
      if (fromCache) {
        _loading = null;
      } else {
        _loaded = true;
      }
    } catch (e, s) {
      log("RegionService load failed: $e", stackTrace: s);
      _loading = null; // allow a retry later
    }
  }

  /// Whether a read replaces what is held: always from the server; from the
  /// device cache only when it holds something (an empty cache never wipes
  /// regions read earlier).
  static bool keepsSnapshot({required bool fromCache, required bool empty}) => !fromCache || !empty;

  /// Parses a `currencies` row, tolerating both `decimalDigits` and the
  /// panel's `decimal_degits` spelling.
  static CurrencyModel parseCurrency(Map<String, dynamic> data, {String? docId}) {
    final currency = CurrencyModel.fromJson(data);
    if (data['decimalDigits'] == null && data['decimal_degits'] != null) {
      currency.decimalDigits = int.tryParse(data['decimal_degits'].toString()) ?? 2;
    }
    if (currency.id == null || currency.id!.isEmpty) currency.id = docId;
    return currency;
  }

  // ---------------------------------------------------------------------------
  // Regions
  // ---------------------------------------------------------------------------

  static bool get hasRegions => _regions.isNotEmpty;

  /// Regions offered in pickers: published only (an absent `publish` counts
  /// as published), sorted by name. Unpublished regions stay readable through
  /// [regionById], so an existing record keeps its currency.
  static List<RegionModel> get regions {
    final list = _regions.values.where((r) => r.publish).toList();
    list.sort((a, b) => (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase()));
    return list;
  }

  /// The published regions (an explicit `publish: false` is hidden), by name.
  static List<RegionModel> get publishedRegions =>
      _regions.values.where((r) => r.publish).toList()..sort((a, b) => (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase()));

  static RegionModel? regionById(String? regionId) => (regionId == null || regionId.isEmpty) ? null : _regions[regionId];

  /// Returns the `parcelPricing` defaults map for [regionId], or null.
  static Map<String, dynamic>? parcelPricingForRegion(String? regionId) {
    return regionById(regionId)?.parcelPricing;
  }

  /// Returns the default value for [field] from `regions/{regionId}.parcelPricing`, or null.
  static num? parcelPricingDefault(String? regionId, String field) {
    return regionById(regionId)?.parcelPricingValue(field);
  }

  static List<String> toIdList(dynamic value) {
    if (value is Iterable) {
      return value.map((e) => e?.toString() ?? '').where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }

  /// Region of a zone: its `regionIds` when it has exactly one entry (legacy
  /// `regionId` when `regionIds` is absent). Null for a shared zone or none.
  static Future<String?> regionIdForZone(String? zoneId) async {
    if (zoneId == null || zoneId.isEmpty) return null;
    if (_zoneRegionIds.containsKey(zoneId)) return _zoneRegionIds[zoneId];
    try {
      final doc = await _db.collection(CollectionName.zone).doc(zoneId).get();
      final data = doc.data();
      String? value;
      if (data != null) {
        if (data['regionIds'] is Iterable) {
          final ids = toIdList(data['regionIds']);
          value = ids.length == 1 ? ids.first : null;
        } else {
          final legacy = data['regionId']?.toString();
          value = (legacy == null || legacy.isEmpty) ? null : legacy;
        }
      }
      _zoneRegionIds[zoneId] = value;
    } catch (e) {
      log("RegionService zone lookup failed: $e");
      return null;
    }
    return _zoneRegionIds[zoneId];
  }

  /// regionOf(user): `users.regionId`, else its zone (single-region only).
  static Future<String?> resolveUserRegionId(UserModel? user) async {
    if (user == null) return null;
    if (user.regionId != null && user.regionId!.isNotEmpty) return user.regionId;
    return regionIdForZone(user.zoneId);
  }

  /// Zone-bound dispatch (spec 9.1): true only when BOTH the record and the
  /// driver carry an explicit region and they differ. Records without a
  /// `regionId`, and drivers without one, behave exactly as before.
  static bool isOutOfDriverRegion(String? recordRegionId, {UserModel? driver}) {
    final String? mine = (driver ?? Constant.userModel)?.regionId;
    if (mine == null || mine.isEmpty) return false;
    if (recordRegionId == null || recordRegionId.isEmpty) return false;
    return recordRegionId != mine;
  }

  /// Region to stamp on a ride / rental the driver accepts (spec 18.12).
  static Future<String?> regionIdToStamp(UserModel? driver) async {
    final explicit = driver?.regionId;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    if (driverRegionId != null && driverRegionId!.isNotEmpty && driver?.id == Constant.userModel?.id) return driverRegionId;
    return resolveUserRegionId(driver);
  }

  // ---------------------------------------------------------------------------
  // Currency
  // ---------------------------------------------------------------------------

  /// Currency configured for [regionId]. Null when unknown (normal for records
  /// created before regions existed).
  static CurrencyModel? currencyForRegion(String? regionId) {
    final region = regionById(regionId);
    if (region == null || region.currencyId == null || region.currencyId!.isEmpty) return null;
    return _currencies[region.currencyId!];
  }

  /// Currency for live amounts: the driver's region, else the global one.
  static CurrencyModel? get liveCurrency => currencyForRegion(driverRegionId) ?? globalCurrency ?? Constant.currencyModel;

  /// Currency a record (ride, rental, parcel, order) was charged in: its own
  /// region, else the live currency.
  static CurrencyModel? currencyForRecord(String? recordRegionId) => currencyForRegion(recordRegionId) ?? liveCurrency;

  /// Resolves the driver's region and points `Constant.currencyModel` (used by
  /// every live amount) at that region's currency.
  static Future<void> applyDriver(UserModel? driver) async {
    await ensureLoaded();
    driverRegionId = await resolveUserRegionId(driver);
    _applyToConstant();
  }

  /// Called whenever the globally active currency is (re)read.
  static void onGlobalCurrency(CurrencyModel currency) {
    globalCurrency = currency;
    _applyToConstant();
  }

  static void _applyToConstant() {
    final currency = currencyForRegion(driverRegionId) ?? globalCurrency;
    if (currency != null) Constant.currencyModel = currency;
  }

  // ---------------------------------------------------------------------------
  // Hosted payment gateways (MyCoolPay, MyPVIT, Sebpay)
  // ---------------------------------------------------------------------------

  /// The `regionIds` of each hosted gateway's settings document, by its
  /// Preferences key, as FireStoreUtils.getPaymentSettingsData last read them
  /// (the stored settings keep their public fields only).
  static final Map<String, List<String>> _gatewayRegionIds = {};

  /// Remembers the `regionIds` of the settings stored under [prefsKey]; none
  /// (or no document) forgets them.
  static void rememberGatewayRegions(String prefsKey, dynamic regionIds) {
    final ids = toIdList(regionIds);
    if (ids.isEmpty) {
      _gatewayRegionIds.remove(prefsKey);
    } else {
      _gatewayRegionIds[prefsKey] = ids;
    }
  }

  /// The settings stored under [prefsKey], switched off when they cannot be
  /// used in [regionId]. Only the hosted gateways have a region rule in the
  /// Driver app ([isHostedGatewayOffered]); any other key comes back as
  /// stored. Never throws: nothing stored reads as `{}` (not offered).
  static Map<String, dynamic> gatewaySettings(String prefsKey, String? regionId) {
    Map<String, dynamic> data = <String, dynamic>{};
    try {
      final String stored = Preferences.getString(prefsKey);
      final decoded = stored.trim().isEmpty ? null : jsonDecode(stored);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (e) {
      log("RegionService gateway settings unreadable ($prefsKey): $e");
    }
    final HostedGateway? hosted = HostedGateways.ofPrefsKey(prefsKey);
    if (hosted == null || isHostedGatewayOffered(hosted, data['countryCode']?.toString(), _gatewayRegionIds[prefsKey], regionId)) return data;
    for (final key in const ['isEnabled', 'isEnable', 'enable']) {
      if (data.containsKey(key)) data[key] = false;
    }
    return data;
  }

  /// A hosted gateway (MyCoolPay, MyPVIT, Sebpay) serves one country: it is
  /// offered only when [regionId] is known and lies in that country (its
  /// `regions.countryCode`; the settings' [countryCode] overrides the
  /// gateway's own). When [regionIds] lists regions, it is offered in exactly
  /// those regions instead, whatever their country.
  /// Unlike every other rule here, an unknown region hides it: a payment it
  /// takes must be in its country's currency, for its country.
  static bool isHostedGatewayOffered(HostedGateway gateway, String? countryCode, dynamic regionIds, String? regionId) {
    if (regionId == null || regionId.trim().isEmpty) return false;
    // The admin's list decides when it names regions, whatever their country
    // (client's choice, 16 Nov 2026); an empty list means the gateway's country.
    final ids = toIdList(regionIds);
    if (ids.isNotEmpty) return ids.contains(regionId);
    // One country, or several (PI-SPI: the UEMOA); the settings' own
    // countryCode names one.
    final Set<String> countries = (countryCode ?? '').trim().isEmpty ? gateway.servedCountries : {countryCode!.trim().toUpperCase()};
    final RegionModel? region = regionById(regionId);
    if (region == null || !countries.any(region.isInCountry)) return false;
    return true;
  }
}
