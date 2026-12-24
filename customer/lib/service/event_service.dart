import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/service/finance_website_checkouts.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/utils/event_checkout_rules.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';

/// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS sections 2 and 3): the customer's
/// side of an Event section. It reads the events, categories, organizers and
/// banners, and writes nothing but the checkout request (EventCheckouts),
/// which the website's server carries out. Every query has equality filters
/// only (no composite index); sorting is done here.
abstract final class EventService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  /// The customer's discovery regions (tests give their own): the app's
  /// other lists' (RegionService.customerRegionIds).
  @visibleForTesting
  static List<String> Function() regionsSource = () => RegionService.customerRegionIds;

  /// The published events of the section [sectionId] (`sectionId == X` and
  /// `isPublished == true`) listed for the customer (EventRules.listed: their
  /// regions, not ended), by `startAt`.
  static Future<List<EventModel>> events(String sectionId) async {
    if (sectionId.isEmpty) return const [];
    await RegionService.ensureLoaded();
    final snap = await _db.collection(CollectionName.events).where('sectionId', isEqualTo: sectionId).where('isPublished', isEqualTo: true).get();
    final DateTime at = now();
    final List<String> regions = regionsSource();
    return [for (final d in snap.docs) EventModel.fromJson(d.data(), id: d.id)].where((e) => EventRules.listed(e, sectionId: sectionId, customerRegions: regions, now: at)).toList()
      ..sort(EventRules.byStart);
  }

  /// The event [id] (`events/{id}`), null when there is none or it is not
  /// published (only published events are shown).
  static Future<EventModel?> event(String id) async {
    if (id.isEmpty) return null;
    await RegionService.ensureLoaded();
    final snap = await _db.collection(CollectionName.events).doc(id).get();
    final Map<String, dynamic>? data = snap.data();
    if (data == null) return null;
    final EventModel e = EventModel.fromJson(data, id: snap.id);
    return e.isPublished ? e : null;
  }

  /// The categories switched on (`isActive != false`), by `order` then title.
  static Future<List<EventCategory>> categories() async {
    final snap = await _db.collection(CollectionName.eventCategories).get();
    return [for (final d in snap.docs) EventCategory.fromJson(d.data(), id: d.id)].where((c) => c.isActive).toList()..sort(EventCategory.byOrder);
  }

  /// The organizer [id] (`event_organizers/{id}`); null when there is none
  /// or it is switched off.
  static Future<EventOrganizer?> organizer(String id) async {
    if (id.isEmpty) return null;
    final snap = await _db.collection(CollectionName.eventOrganizers).doc(id).get();
    final Map<String, dynamic>? data = snap.data();
    if (data == null) return null;
    final EventOrganizer o = EventOrganizer.fromJson(data, id: snap.id);
    return o.isActive ? o : null;
  }

  /// Up to 6 events like [event] (EventRules.similar): `categoryId == X` and
  /// `isPublished == true`.
  static Future<List<EventModel>> similar(EventModel event) async {
    if (event.categoryId.isEmpty) return const [];
    final snap = await _db.collection(CollectionName.events).where('categoryId', isEqualTo: event.categoryId).where('isPublished', isEqualTo: true).get();
    return EventRules.similar(event, [for (final d in snap.docs) EventModel.fromJson(d.data(), id: d.id)], customerRegions: regionsSource(), now: now());
  }

  /// The section's banners (spec 2.4): `banner_items` with `sectionId == X`
  /// and `is_publish == true`, in the customer's regions as the other
  /// banners (RegionService.isBannerShown), by `set_order`; by position:
  /// "top", "middle", and the bottom ones (BottomBannerPosition.all). A banner
  /// ticked for several places (client point 82, `positions`) is in each.
  static Future<({List<BannerModel> top, List<BannerModel> middle, List<BannerModel> bottom})> banners(String sectionId) async {
    if (sectionId.isEmpty) return (top: <BannerModel>[], middle: <BannerModel>[], bottom: <BannerModel>[]);
    final snap = await _db.collection(CollectionName.bannerItems).where('sectionId', isEqualTo: sectionId).where('is_publish', isEqualTo: true).get();
    final List<String> regions = regionsSource();
    final docs = snap.docs.toList()
      ..sort((a, b) {
        final int byOrder = bannerOrder(a.data()['set_order']).compareTo(bannerOrder(b.data()['set_order']));
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });
    final List<BannerModel> all = [
      for (final d in docs)
        if ((d.data()['photo'] ?? '').toString().trim().isNotEmpty) _banner(d.data(), d.id),
    ].where((b) => RegionService.isBannerShown(b.regionIds, regions)).toList();
    final String top = 'top', middle = 'middle';
    return (
      top: all.where((b) => b.positions.contains(top)).toList(),
      middle: all.where((b) => b.positions.contains(middle)).toList(),
      bottom: all.where((b) => b.positions.any(BottomBannerPosition.all.contains)).toList(),
    );
  }

  /// `set_order` may be stored as text: BannerModel.fromJson reads an int only.
  static BannerModel _banner(Map<String, dynamic> data, String id) {
    final Object? order = data['set_order'];
    return BannerModel.fromJson({...data, 'id': data['id'] ?? id, 'set_order': order is int ? order : int.tryParse('${order ?? ''}')});
  }

  /// The #92 gateways the website takes [event]'s payment with
  /// (EventCheckouts.gatewayOffered): each gateway's `settings` document, read
  /// whole, against the event's region and currency (its `currency`, else
  /// its region's). One not read is not offered.
  static Future<Set<String>> websiteGateways(EventModel event) async {
    await RegionService.ensureLoaded();
    final String currency = event.currency.isNotEmpty ? event.currency : (RegionService.currencyForRegion(event.regionId)?.code ?? '');
    final Set<String> out = {};
    await Future.wait([
      for (final HostedGateway g in HostedGateways.all)
        if (EventCheckouts.isMethod(g.financeKey))
          _db.collection(CollectionName.settings).doc(g.settingsDoc).get().then((s) {
            if (EventCheckouts.gatewayOffered(g.financeKey, s.data(), regionId: event.regionId, currency: currency)) out.add(g.financeKey);
          }).catchError((Object e) => debugPrint('event checkout: ${g.settingsDoc} not read: ${e.runtimeType}')),
    ]);
    return out;
  }

  /// The customer's main wallet balance now (as #114).
  static Future<num?> walletBalance() => ProviderSubscriptionService.walletBalance();

  /// Creates the request `event_checkouts/{id}` (EventCheckouts.request) by
  /// the signed-in customer. Returns its id (`evc_` and a Firestore auto id).
  /// Online only: a transaction, never queued to be sent later; when the
  /// answer is lost, the request is read back from the server.
  /// [id]: the one kept for this purchase ([openCheckout]), else a new one.
  static Future<String> createCheckout({
    required EventModel event,
    required String method,
    required Map<String, int> chosen,
    required Map<String, List<String>> names,
    required String buyerName,
    String? id,
  }) async {
    final String uid = uidSource();
    if (uid.isEmpty) throw StateError('sign_in_required');
    if (!EventCheckouts.isMethod(method)) throw ArgumentError.value(method, 'method', 'not the wallet or a website gateway');
    if (EventRules.problem(event, chosen, now: now()) != null) throw StateError('choice_not_valid');
    id ??= _newId();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(CollectionName.eventCheckouts).doc(id);
    final Map<String, dynamic> data = EventCheckouts.request(id: id, event: event, customerId: uid, method: method, chosen: chosen, names: names, buyerName: buyerName);
    try {
      await _db.runTransaction<void>((t) async {
        t.set(ref, data);
      }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    } catch (e) {
      // The answer was lost: the request may be there.
      if (!await _mine(ref, uid)) rethrow;
    }
    return id;
  }

  static String _newId() => EventCheckouts.newId(_db.collection(CollectionName.eventCheckouts).doc().id);

  /// The request to buy [chosen] of [event] (F27): the one left unfinished,
  /// else a new one, made here ([createCheckout]).
  static Future<WebsiteCheckout> openCheckout({
    required EventModel event,
    required String method,
    required Map<String, int> chosen,
    required Map<String, List<String>> names,
    required String buyerName,
  }) async {
    await TransactionGuard.requireOnline();
    final WebsiteCheckout c = await WebsiteCheckouts.attempt(
      target: 'evc:${event.id}',
      choice: '$method ${EventCheckouts.items(event, chosen, names, buyerName: buyerName)}',
      newId: _newId,
      read: readCheckout,
      isFinal: EventCheckouts.isFinalData,
    );
    if (c.data == null) await createCheckout(event: event, method: method, chosen: chosen, names: names, buyerName: buyerName, id: c.id);
    return c;
  }

  /// The customer is back from the page of [event]'s request with its [last] data.
  static void settleCheckout(EventModel event, Map<String, dynamic>? last) => WebsiteCheckouts.settle('evc:${event.id}', last, EventCheckouts.isFinalData);

  static Future<bool> _mine(DocumentReference<Map<String, dynamic>> ref, String uid) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists && snap.data()?['customerId'] == uid;
    } catch (_) {
      return false;
    }
  }

  /// The request [id], live (null while it cannot be read).
  static Stream<Map<String, dynamic>?> watchCheckout(String id) =>
      _db.collection(CollectionName.eventCheckouts).doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The request [id] as the server has it now (null when it does not exist).
  static Future<Map<String, dynamic>?> readCheckout(String id) async {
    final s = await _db.collection(CollectionName.eventCheckouts).doc(id).get(const GetOptions(source: Source.server));
    return s.data() == null ? null : {...s.data()!, 'id': s.id};
  }
}
