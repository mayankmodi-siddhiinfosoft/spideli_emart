import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Spideli Finance follows the customer's region (the admin panel's
/// APP-SPEC-FINANCE-REGION-SETTINGS; the rules are FinanceRegionRules):
///
/// * **The region** is the one the customer chose on the Profile tab ([choose],
///   client point 97), wherever they are, saved on their account
///   (`users/{uid}.financeRegionId`). Without a choice it is the one the
///   app resolved for them ([RegionService]: an explicit choice, else the
///   delivery zone around them, else their country, else
///   `settings/RegionDefaults`), never widened to the rest of the country, as
///   for every amount of money, and where several regions serve the same place,
///   the most specific one. Only a region with `financeEnabled == true` offers
///   Finance.
/// * **The settings** are `finance_settings/{regionId}_{module}`
///   ([settings]); a record already made keeps the settings of its own
///   region (`regionId`). Never `platform_settings`.
/// * **Live.** While a Finance dashboard is open ([retain] / [release]),
///   `regions` and the settings documents read so far are listened to:
///   when the admin switches Finance on or off, changes the region's
///   currency or saves a module, [changes] fires and the open screens
///   reload them (FinConfig, [live]).
/// * **Requests** carry their region ([stamp]) and start in its currency
///   ([defaultCurrency]). The region joins `users/{uid}.regionIds`, which the
///   security rules check, as soon as it is chosen or Finance opens in it
///   ([watch], [require]).
abstract final class FinanceRegion {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer. Tests set it: they have no Firebase app.
  @visibleForTesting
  static String Function() uidSource = () => FinanceService.uid;

  /// Preferences key of the customer's choice, while their account does not
  /// have it yet (offline, or the write was refused).
  static const String choiceKey = 'financeRegionId';

  static String get _localChoiceKey => '${choiceKey}_${uidSource()}';

  static int _sessions = 0;
  static final StreamController<void> _changes = StreamController<void>.broadcast();
  static final Map<String, _LiveDoc> _docs = {};
  static final Set<String> _registered = {};

  // `regions`, live while a dashboard is open (financeEnabled can be
  // switched at any time); RegionService's copy (read at start) otherwise.
  static final Map<String, RegionModel> _regions = {};
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _regionsSub;
  static Completer<void>? _regionsFirst;
  static bool _regionsLive = false;
  static FinanceRegionPick? _last;

  /// Fires when the customer's Finance region changes, or one of its
  /// settings documents read so far changes (the admin saved it).
  static Stream<void> get changes => _changes.stream;

  /// The region last resolved (null before the first [current], or when
  /// Finance is not offered).
  static String? get currentId => _last?.regionId;

  /// The currency of the customer's Finance region (`regions.currencyId` ->
  /// `currencies.code`), when known: new requests are made in it.
  static String? get currency {
    final String? id = currentId;
    if (id == null) return null;
    final String code = RegionService.currencyById(_region(id)?.currencyId)?.code ?? RegionService.currencyForRegion(id)?.code ?? '';
    return code.isEmpty ? null : code;
  }

  /// A Finance dashboard opened: listen to the admin's changes.
  static void retain() {
    _sessions++;
    _listenRegions();
  }

  /// The dashboard closed: the last one stops listening.
  static void release() {
    if (_sessions > 0) _sessions--;
    if (_sessions > 0) return;
    _regionsSub?.cancel();
    _regionsSub = null;
    _regionsFirst = null;
    _regionsLive = false;
    for (final d in _docs.values) {
      d.close();
    }
    _docs.removeWhere((_, d) => d.closed);
  }

  static void _listenRegions() {
    if (_regionsSub != null) return;
    final first = _regionsFirst = Completer<void>();
    _regionsSub = _db.collection('regions').snapshots().listen((s) {
      _regions
        ..clear()
        ..addEntries(s.docs.map((d) => MapEntry(d.id, RegionModel.fromJson(d.data(), docId: d.id))));
      _regionsLive = true;
      if (!first.isCompleted) first.complete();
      _repick();
    }, onError: (Object e) {
      log('finance regions not listened: $e');
      _regionsSub = null;
      _regionsLive = false;
      if (!first.isCompleted) first.complete();
    });
  }

  static RegionModel? _region(String id) => _regionsLive ? _regions[id] : RegionService.regionById(id);

  /// The region offers Finance (published, `financeEnabled`).
  static bool offersFinance(String id) {
    final r = _region(id);
    return r != null && r.publish && r.financeEnabled;
  }

  /// The region's name, for the screens.
  static String nameOf(String id) => _region(id)?.name ?? RegionService.regionById(id)?.name ?? id;

  /// The regions the customer can choose on the Profile tab, by name.
  static List<RegionModel> get regions {
    if (!_regionsLive) return RegionService.publishedRegions;
    final list = _regions.values.where((r) => r.publish).toList();
    list.sort((a, b) => (a.name ?? '').toLowerCase().compareTo((b.name ?? '').toLowerCase()));
    return list;
  }

  /// The region the customer chose on the Profile tab, while it is still
  /// published; null when they go by where they are.
  static String? get chosenId {
    final String? id = _remembered;
    return id != null && _region(id)?.publish == true ? id : null;
  }

  /// The customer's own choice, then the regions the app resolved for them, on
  /// the first rung of RegionService's ladder that found any (never bridged to
  /// the country).
  static List<String> _candidates() {
    final String? own = chosenId;
    if (own != null) return [own];
    final String? chosen = RegionService.selectedRegionId;
    if (chosen != null) return [chosen];
    final List<String> zone = RegionService.zoneRegionIds.where((id) => RegionService.regionById(id)?.publish != false).toList();
    if (zone.isNotEmpty) return zone;
    final List<String> country = RegionService.regionIdsForCountry(RegionService.customerCountryCode);
    if (country.isNotEmpty) return country;
    final String? fallback = RegionService.defaultRegionId;
    if (RegionService.isPublished(fallback)) return [fallback!];
    return const [];
  }

  /// The customer's choice: on their account, else on this device.
  static String? get _remembered {
    final user = Constant.userModel;
    final String own = user != null && user.id == uidSource() ? (user.financeRegionId ?? '') : '';
    if (own.isNotEmpty) return own;
    try {
      final String v = Preferences.getString(_localChoiceKey);
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  static FinanceRegionPick _pick() {
    final lists = RegionService.publishedZoneRegionLists;
    return FinanceRegionRules.pick(
      candidates: _candidates(),
      offersFinance: offersFinance,
      zoneCount: (id) => lists.where((l) => l.contains(id)).length,
      name: nameOf,
      remembered: _remembered,
    );
  }

  /// Recomputes the region (the admin changed `regions`): the screens
  /// reload when it differs.
  static void _repick() {
    final next = _pick();
    final bool changed = _last != null && next != _last;
    _last = next;
    if (changed) _changes.add(null);
  }

  /// The customer's Finance region now.
  static Future<FinanceRegionPick> current() async {
    await RegionService.ensureLoaded();
    // While a dashboard is open, its first answer is today's `regions`, not the copy read at start.
    final first = _regionsFirst;
    if (_sessions > 0 && first != null && !first.isCompleted) await first.future.timeout(const Duration(seconds: 8), onTimeout: () {});
    // The country rung needs the country; nothing waits for it when a zone answers.
    if (chosenId == null && RegionService.selectedRegionId == null && RegionService.zoneRegionIds.isEmpty) await RegionService.ensureCustomerCountry();
    final next = _pick();
    final bool changed = _last != null && next != _last;
    _last = next;
    if (changed) _changes.add(null);
    return next;
  }

  /// The region now, then again after every change: the dashboard's gate. A
  /// region offering Finance joins the customer's regions right away.
  static Stream<FinanceRegionPick> watch() => live(() async {
        final pick = await current();
        final String? id = pick.regionId;
        if (pick.isReady && id != null) unawaited(_join(id));
        return pick;
      });

  /// [register] for the screens: a failure only waits for the next try, and a
  /// request still checks it ([require]).
  static Future<void> _join(String regionId) async {
    try {
      await register(regionId);
    } catch (e) {
      log('finance region not added to the customer yet: $e');
    }
  }

  /// [load] now, then again after every [changes] (the admin's settings,
  /// the region). Each listener gets its own; a failed load is an error
  /// event, the next change loads again.
  static Stream<T> live<T>(Future<T> Function() load) => Stream<T>.multi((c) {
        Future<void> run() async {
          try {
            final T v = await load();
            if (!c.isClosed) c.add(v);
          } catch (e, s) {
            if (!c.isClosed) c.addError(e, s);
          }
        }

        final sub = changes.listen((_) => run());
        c.onCancel = sub.cancel;
        run();
      });

  /// The customer chose [regionId] on the Profile tab; null goes back to where
  /// they are. The wallet and the open screens follow through [changes]; no
  /// wallet is created and no balance is converted.
  static Future<void> choose(String? regionId) async {
    final String uid = uidSource();
    final user = Constant.userModel;
    final bool onAccount = user != null && user.id == uid;
    if (onAccount) user.financeRegionId = regionId;
    await Preferences.setString(_localChoiceKey, regionId ?? '');
    final pick = await current();
    final String? id = pick.regionId;
    if (pick.isReady && id != null) await _join(id);
    // Never waited for: offline, the write only completes once back online.
    unawaited(_saveChoice(uid, regionId, onAccount: onAccount));
  }

  /// `users/{uid}.financeRegionId`, so the choice follows the customer to
  /// another device and the admin panel can show it. A refused write leaves it
  /// on this device.
  static Future<void> _saveChoice(String uid, String? regionId, {required bool onAccount}) async {
    if (uid.isEmpty) return;
    try {
      await _db.collection('users').doc(uid).update({'financeRegionId': regionId ?? FieldValue.delete()});
      if (onAccount && Preferences.getString('${choiceKey}_$uid') == (regionId ?? '')) await Preferences.setString('${choiceKey}_$uid', '');
    } catch (e) {
      log('finance region not saved on the account: $e');
    }
  }

  /// The currency a new request starts in, among those the module's settings
  /// offer: the region's own, else the first.
  static String defaultCurrency(List<String> offered) => FinanceRegionRules.defaultCurrency(offered, currency);

  /// The settings of [module] in [regionId] (a record's own region), else
  /// in the customer's Finance region; null when Finance is not offered
  /// there or the admin has not set the module up ("not available yet").
  static Future<Map<String, dynamic>?> settings(String module, {String? regionId}) async {
    final String? id = (regionId ?? '').isNotEmpty ? regionId : (await current()).regionId;
    if (id == null) return null;
    final String docId = FinanceRegionRules.settingsId(id, module);
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(FinanceRegionRules.settingsCollection).doc(docId);
    final Map<String, dynamic>? data = _sessions > 0 ? await _docs.putIfAbsent(docId, () => _LiveDoc(ref, () => _changes.add(null))).read() : (await ref.get().timeout(FinanceLedger.readLimit)).data();
    return FinanceRegionRules.settingsOf(data, id, module);
  }

  /// F36: whether the admin switched [module] off in [regionId] (a record's
  /// own region), else in the customer's Finance region, read as [settings]
  /// reads it (live while a dashboard is open, never kept past the app
  /// session). On without a region or a settings document: the module's own
  /// "not available yet" stays. A failed read throws, as [settings] does.
  static Future<FinanceServiceState> serviceState(String module, {String? regionId}) async =>
      FinanceServiceState.of(await settings(module, regionId: regionId));

  /// F36: refuses a NEW request of [module] while the admin has switched it
  /// off where it is made ([regionId], else the customer's region):
  /// `service_off`, with the module and the admin's text. [viaWallet]: the
  /// request adds a gateway payment to the Finance wallet first (a transfer,
  /// a bill...), so the wallet must be on too (refused with the wallet's
  /// text). Never called on what keeps running (repayments, contributions,
  /// withdrawals, a gateway payment already taken going to the wallet).
  static Future<void> requireOn(String module, {String? regionId, bool viaWallet = false}) async {
    refuseIfOff(module, await serviceState(module, regionId: regionId));
    if (viaWallet && module != FinanceModules.wallet) refuseIfOff(FinanceModules.wallet, await serviceState(FinanceModules.wallet));
  }

  /// `service_off` of [module] when [state] is off: for a flow that read the
  /// settings document itself (in its own transaction).
  static void refuseIfOff(String module, FinanceServiceState state) {
    if (!state.off) return;
    throw FinanceException('service_off', {'module': module, if (state.message != null) 'message': state.message});
  }

  /// F36: [module]'s state now, then again after every [changes] (the admin
  /// switching it while the screen is open). A read that fails says nothing
  /// (on): the request itself is still checked.
  static Stream<FinanceServiceState> service(String module, {String? regionId}) => live(() => _stateOrOn(module, regionId));

  /// F36: the state of every module in the customer's Finance region, live:
  /// the Finance home's tiles and actions.
  static Stream<Map<String, FinanceServiceState>> services() => live(() async {
        final List<FinanceServiceState> states = await Future.wait([for (final m in FinanceModules.all) _stateOrOn(m, null)]);
        return {for (var i = 0; i < FinanceModules.all.length; i++) FinanceModules.all[i]: states[i]};
      });

  static Future<FinanceServiceState> _stateOrOn(String module, String? regionId) async {
    try {
      return await serviceState(module, regionId: regionId);
    } catch (e) {
      log('finance service state not read ($module): $e');
      return FinanceServiceState.on;
    }
  }

  /// The region of a stored record (`regionId`), else the customer's.
  static Future<String?> regionOf(Map<String, dynamic>? record) async => FinanceRegionRules.regionOf(record, (await current()).regionId);

  /// The region a new request is made in: `finance_region_unavailable`
  /// where Finance is not offered. The region joins `users/{uid}.regionIds`
  /// first (once per session), which the security rules require.
  static Future<String> require() async {
    final pick = await current().timeout(const Duration(seconds: 15));
    final String? id = pick.regionId;
    if (!pick.isReady || id == null) throw const FinanceException('finance_region_unavailable');
    await register(id);
    return id;
  }

  /// Adds [regionId] to the customer's `users/{uid}.regionIds` (once).
  static Future<void> register(String regionId) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    if (_registered.contains('$uid/$regionId')) return;
    final known = Constant.userModel;
    if (known != null && known.id == uid && (known.regionIds?.contains(regionId) ?? false)) {
      _registered.add('$uid/$regionId');
      return;
    }
    try {
      // Never a plain update: offline, it would be waited for without end
      // in front of every payment (F27).
      await FinanceLedger.transaction<void>(
          (t) async {
            final ref = _db.collection('users').doc(uid);
            if (!(await t.get(ref)).exists) throw const FinanceException('not-found');
            t.update(ref, {
              'regionIds': FieldValue.arrayUnion([regionId]),
            });
          },
          db: _db);
    } on TimeoutException {
      throw const FinanceException('network');
    } on FirebaseException catch (e) {
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const FinanceException('network');
      throw FinanceException(e.code == 'permission-denied' ? 'permission_denied' : e.code);
    }
    final user = Constant.userModel;
    if (user != null && user.id == uid) user.regionIds = {...?user.regionIds, regionId}.toList();
    _registered.add('$uid/$regionId');
  }

  /// [writes] with [regionId] on the requests and postings they create.
  static List<FinanceWrite> stamp(Iterable<FinanceWrite> writes, String? regionId) => FinanceRegionRules.stamp(writes, regionId);
}

/// One settings document, listened to while a dashboard is open; a read
/// before its first snapshot reads it once (offline: the cache, or the
/// error the screen shows with Retry, never "not available").
class _LiveDoc {
  _LiveDoc(this._ref, this._onChange);

  final DocumentReference<Map<String, dynamic>> _ref;
  final void Function() _onChange;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  bool _has = false;

  /// What is held is the device's copy (the listener's first answer), not
  /// yet what the server says.
  bool _cached = false;
  Map<String, dynamic>? _data;
  int _reading = 0;
  bool closed = false;

  Future<Map<String, dynamic>?> read() async {
    closed = false;
    _listen();
    if (_has) return _data;
    _reading++;
    try {
      final s = await _ref.get().timeout(FinanceLedger.readLimit);
      // The listener may have answered meanwhile with the device's copy,
      // which the admin may have changed since (a service switched off):
      // what the server just said replaces it.
      if (!_has || (_cached && !s.metadata.isFromCache)) _take(s.data(), cached: s.metadata.isFromCache);
      return _data;
    } finally {
      _reading--;
    }
  }

  void _listen() {
    _sub ??= _ref.snapshots().listen((s) {
      // Offline with nothing cached says nothing about the document.
      if (s.metadata.isFromCache && !s.exists) return;
      _take(s.data(), cached: s.metadata.isFromCache);
    }, onError: (Object e) {
      log('finance settings not listened (${_ref.id}): $e');
      _sub = null;
      _has = false;
      _cached = false;
    });
  }

  /// Holds [next]; whoever read the older content is told it changed.
  void _take(Map<String, dynamic>? next, {required bool cached}) {
    final bool changed = _has && !FinanceRegionRules.same(next, _data);
    _data = next;
    _has = true;
    _cached = cached;
    if (changed) _onChange();
  }

  void close() {
    if (_reading > 0) return;
    _sub?.cancel();
    _sub = null;
    _has = false;
    _cached = false;
    _data = null;
    closed = true;
  }
}
