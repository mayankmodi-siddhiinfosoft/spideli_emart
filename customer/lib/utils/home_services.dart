import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/service_group_model.dart';
import 'package:customer/models/zone_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/localized_name.dart';
import 'package:customer/utils/search_text.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

/// A group of the "More" panel: a heading and its services, in order.
class ServiceGroupView {
  final String id;

  /// The admin's group, when the heading is one (F62: its English and
  /// French names).
  final ServiceGroupModel? group;

  /// A heading of the app's own ("Others", "Favourites"): a lang key.
  final String titleKey;
  final List<SectionModel> services;

  ServiceGroupView({required this.id, this.group, this.titleKey = 'Others', required this.services});

  /// The heading, in the app's language. Worked out when read (in build), so
  /// it follows a change of language without reloading the groups.
  String get title {
    final String name = group?.displayName ?? '';
    return name.isNotEmpty ? name : titleKey.tr;
  }

  /// The same heading over [only] (the panel's search).
  ServiceGroupView withServices(List<SectionModel> only) => ServiceGroupView(id: id, group: group, titleKey: titleKey, services: only);
}

/// What a tap on a banner opens, on top of the banner's service.
enum BannerTarget { none, link, store, product, service, event, property }

/// A home banner image, optionally linking to a service, and in it to a store,
/// a product or a service.
class HomeBanner {
  final String imageUrl;
  final String? sectionId;

  /// `banner_items.position` ([BottomBannerPosition]): the first of
  /// [positions], kept for older apps.
  final String? position;

  /// Every place the banner shows (client point 82, [bannerPositionsOf]).
  final List<String> positions;
  final String? redirectType;
  final String? redirectId;

  /// The regions it is shown in; empty = every region (client point 82,
  /// [RegionService.isBannerShown]).
  final List<String> regionIds;

  HomeBanner({required this.imageUrl, this.sectionId, this.regionIds = const [], this.position, List<String>? positions, this.redirectType, this.redirectId})
    : positions = positions ?? bannerPositionsOf({'position': position});

  /// What a tap opens in a section of [serviceTypeFlag]. On Demand has no stores:
  /// there the banner names one of its services.
  BannerTarget targetIn(String? serviceTypeFlag) {
    if ((redirectId ?? '').trim().isEmpty) return BannerTarget.none;
    if (redirectType == 'external_link') return BannerTarget.link;
    // Spideli F5 (APP-SPEC-F5-EVENT-TICKETS 2.4): an Event section's banner
    // opens the event `redirect_id`.
    if (redirectType == 'event') return BannerTarget.event;
    // Spideli Real Estate: a banner may open the property `redirect_id`.
    if (redirectType == 'property') return BannerTarget.property;
    if (redirectType == 'service' || serviceTypeFlag == 'ondemand-service') return BannerTarget.service;
    if (redirectType == 'store') return BannerTarget.store;
    if (redirectType == 'product') return BannerTarget.product;
    return BannerTarget.none;
  }


  /// Accepts a plain image URL (what `settings/AppHomeBanners.banners` holds
  /// today) or a map `{photo|image|url, sectionId}`.
  static HomeBanner? parse(dynamic value) {
    if (value is String) return value.trim().isEmpty ? null : HomeBanner(imageUrl: value.trim());
    if (value is Map) {
      final String url = (value['photo'] ?? value['image'] ?? value['url'] ?? '').toString().trim();
      if (url.isEmpty || value['is_publish'] == false || value['publish'] == false) return null;
      final String sectionId = (value['sectionId'] ?? value['section_id'] ?? '').toString();
      String? text(Object? v) => (v ?? '').toString().trim().isEmpty ? null : v.toString().trim();
      return HomeBanner(
        imageUrl: url,
        sectionId: sectionId.isEmpty ? null : sectionId,
        regionIds: RegionService.toIdList(value['regionIds']),
        position: text(value['position']),
        positions: bannerPositionsOf(value),
        redirectType: text(value['redirect_type']),
        redirectId: text(value['redirect_id']),
      );
    }
    return null;
  }

  static List<HomeBanner> parseList(dynamic value) => value is List ? value.map(parse).whereType<HomeBanner>().toList() : <HomeBanner>[];
}

/// Everything the circular home (spec 7.1) and the "More" panel (spec 7.2 /
/// 18.11) need beyond the region-filtered `sections` list.
///
/// Rules implemented here, in this order:
/// 1. Region filter first (done by the caller through `RegionService`), then
///    grouping.
/// 2. `service_groups` ordered by `order`, `publish == false` dropped; a
///    service goes under its `sections.serviceGroup` group; services inside a
///    group keep the section `order`.
/// 3. A service with no group, or pointing at a deleted / unpublished group, is
///    UNGROUPED and is shown under "Others" (blocking question 19.1 #3): merged
///    into the published group whose id is `others` when there is one (the
///    seeded id), else in a trailing "Others" group.
/// 4. A group with no services is hidden.
class HomeServices {
  HomeServices._();

  static const int favouriteCount = 8;
  static const String othersGroupId = 'others';

  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  /// Published service groups, ordered by `order`. Empty on error / no data.
  static Future<List<ServiceGroupModel>> loadGroups() async {
    try {
      final snap = await _db.collection(CollectionName.serviceGroups).get();
      final groups = snap.docs.map((d) => ServiceGroupModel.fromJson(d.data(), docId: d.id)).where((g) => g.publish).toList();
      groups.sort((a, b) => a.order.compareTo(b.order));
      return groups;
    } catch (e) {
      log("service_groups not loaded: $e");
      return [];
    }
  }

  /// Optional admin list of favourites: `settings/homeFavorites.sectionIds`
  /// = `{ regions: { <regionId>: [ids] }, default: [ids] }`. Null when absent.
  static Future<Map<String, dynamic>?> loadFavouritesConfig() async {
    try {
      final doc = await _db.collection(CollectionName.settings).doc('homeFavorites').get();
      final dynamic ids = doc.data()?['sectionIds'];
      return ids is Map ? Map<String, dynamic>.from(ids) : null;
    } catch (e) {
      log("homeFavorites not loaded: $e");
      return null;
    }
  }

  /// Home banners from `settings/AppHomeBanners` (the app's existing home
  /// banner document): `banners` = top carousel (as before); optional
  /// `lowerBanners` = the banners under the circle ([bottomBannerRows]). Each area
  /// is hidden when its list is empty.
  static Future<({List<HomeBanner> top, List<HomeBanner> lower})> loadBanners() async {
    try {
      final doc = await _db.collection(CollectionName.settings).doc('AppHomeBanners').get();
      final data = doc.data() ?? const <String, dynamic>{};
      return (top: HomeBanner.parseList(data['banners']), lower: HomeBanner.parseList(data['lowerBanners']));
    } catch (e) {
      log("AppHomeBanners not loaded: $e");
      return (top: <HomeBanner>[], lower: <HomeBanner>[]);
    }
  }

  /// The banners the admin set to a Bottom position (`banner_items`, client point
  /// 107), of every service, for the foot of the home. Sorted here, not with
  /// orderBy: the panel may store `set_order` as text, and orderBy leaves out a
  /// banner without one. Empty on error.
  ///
  /// A banner may sit at several places (client point 82, `positions`): those
  /// that list a Bottom one, and the older ones whose single `position` is
  /// one, in two reads merged by id; one failing leaves the other's. Neither
  /// needs a composite index (the first is a plain array query, so unpublished
  /// ones are left out here).
  static Future<List<HomeBanner>> loadBottomBanners() async {
    try {
      final CollectionReference<Map<String, dynamic>> items = _db.collection(CollectionName.bannerItems);
      Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> read(String what, Query<Map<String, dynamic>> query) => query.get().then(
        (snap) => snap.docs,
        onError: (Object e) {
          log("Bottom banners ($what) not loaded: $e");
          return <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        },
      );
      final (listed, older) = await (
        read('positions', items.where('positions', arrayContainsAny: BottomBannerPosition.all)),
        read('position', items.where('is_publish', isEqualTo: true).where('position', whereIn: BottomBannerPosition.all)),
      ).wait;
      final Map<String, Map<String, dynamic>> byId = {for (final d in [...older, ...listed]) d.id: d.data()};
      bool atBottom(Map<String, dynamic> data) => data['is_publish'] == true && bannerPositionsOf(data).any(BottomBannerPosition.all.contains);
      num setOrder(Map<String, dynamic> data) => bannerOrder(data['set_order']);
      final docs = byId.entries.where((e) => atBottom(e.value)).toList();
      docs.sort((a, b) {
        final int byOrder = setOrder(a.value).compareTo(setOrder(b.value));
        return byOrder != 0 ? byOrder : a.key.compareTo(b.key);
      });
      return HomeBanner.parseList(docs.map((d) => d.value).toList());
    } catch (e) {
      log("Bottom banners not loaded: $e");
      return [];
    }
  }

  /// Which of [banners] (see [loadBottomBanners]) this customer sees: those of
  /// their regions, and not those of a service that is switched off, which
  /// would open nothing when tapped.
  /// A Spideli Finance screen's banner (F7: sectionId "finance", or the
  /// Tontine / Loan / Investment section) is never one of the main home's.
  static List<HomeBanner> bottomBannersFor(List<HomeBanner> banners, {required List<SectionModel> sections, required List<String> customerRegions}) {
    String? flagOf(String id) => sections.firstWhereOrNull((s) => s.id == id)?.serviceTypeFlag;
    return banners
        .where((b) => RegionService.isBannerShown(b.regionIds, customerRegions) && (b.sectionId == null || sections.any((s) => s.id == b.sectionId)))
        .where((b) => !FinanceBanners.isFinanceSection(b.sectionId, flagOf))
        .toList();
  }

  /// The rows under the circle, as in the client's mock-up: at most four banners.
  /// Bottom Up on its own row, Bottom Left and Bottom Right side by side, Bottom
  /// Down on its own row. Each position holds one banner, the first of [banners],
  /// so a second banner set to the same position stays out. Banners with no such
  /// position (older ones) take the places left free, in that order. A picture
  /// already placed by another banner is not placed again.
  ///
  /// A banner ticked for several of these places (client point 82,
  /// [HomeBanner.positions]) shows in each of them, with the same picture.
  static List<List<HomeBanner>> bottomBannerRows(List<HomeBanner> banners) {
    const List<String> places = [BottomBannerPosition.up, BottomBannerPosition.left, BottomBannerPosition.right, BottomBannerPosition.down];
    final Map<String, HomeBanner> placed = {};
    // Each picture and the banner showing it: two banners with one picture are
    // a copy, but one banner may show its picture at each of its places.
    final Map<String, HomeBanner> pictures = {};
    void place(String position, HomeBanner banner) {
      if (placed.containsKey(position)) return;
      final HomeBanner? owner = pictures[banner.imageUrl];
      if (owner != null && !identical(owner, banner)) return;
      pictures[banner.imageUrl] = banner;
      placed[position] = banner;
    }

    for (final HomeBanner b in banners) {
      for (final String p in b.positions) {
        if (places.contains(p)) place(p, b);
      }
    }
    for (final HomeBanner b in banners.where((b) => !b.positions.any(places.contains))) {
      final String? free = places.firstWhereOrNull((p) => !placed.containsKey(p));
      if (free == null) break;
      place(free, b);
    }
    List<HomeBanner> row(List<String> positions) => [
      for (final String p in positions)
        if (placed[p] != null) placed[p]!,
    ];
    return [
      row(const [BottomBannerPosition.up]),
      row(const [BottomBannerPosition.left, BottomBannerPosition.right]),
      row(const [BottomBannerPosition.down]),
    ].where((r) => r.isNotEmpty).toList();
  }

  /// Whether a store of the zone [zoneId] serves the customer at ([latitude],
  /// [longitude]). Not known (no such zone, no location yet): yes.
  static bool zoneCovers(String? zoneId, List<ZoneModel> zones, double? latitude, double? longitude) {
    if (latitude == null || longitude == null) return true;
    final ZoneModel? zone = zones.firstWhereOrNull((z) => z.id == zoneId);
    final List<GeoPoint>? area = zone?.area;
    return area == null || area.isEmpty || Constant.isPointInPolygon(LatLng(latitude, longitude), area);
  }

  // ---------------------------------------------------------------------------
  // Favourites
  // ---------------------------------------------------------------------------

  /// F85 (24 Dec 2026): the services offered to this customer. A section
  /// whose "Available in Regions" (`regionIds`) lists regions is shown only
  /// when one of them is among [customerRegions] (the customer's location,
  /// widened to the same country: [RegionService.customerRegionIds]); an
  /// empty list means every region, and a customer whose region is unknown
  /// still sees every section. This reverses the 3 Oct 2026 choice to list
  /// every section everywhere, at the client's request.
  ///
  /// Spideli Finance is added as the built-in service only when the admin has
  /// no Finance section of their own: one limited to other regions stays
  /// hidden like any other service.
  static List<SectionModel> availableSections(List<SectionModel> all, List<String> customerRegions) {
    final bool ownFinance = all.any(FinanceSection.isFinance);
    final List<SectionModel> offered = all.where((section) => RegionService.isAvailableInAnyRegion(section.regionIds, customerRegions)).toList();
    return ownFinance ? offered : FinanceSection.withFinance(offered);
  }

  /// The (up to) 8 services on the home circle, chosen from [available]
  /// (already region-filtered, ordered by the section `order`).
  ///
  /// The ONLY place favourites are decided: an admin-configured list
  /// ([config], see [loadFavouritesConfig]) for the first of [customerRegions]
  /// that has one, else its `default` list; ids not available here are
  /// skipped. Without a usable configured list: the first 8 available services
  /// by section `order`.
  static List<SectionModel> favourites(List<SectionModel> available, {List<String> customerRegions = const [], Map<String, dynamic>? config}) {
    // Region list first, then the admin's `default` list, then section order.
    final Map<String, SectionModel> byId = {for (final s in available) if (s.id != null) s.id!: s};
    for (final configured in _configuredLists(config, customerRegions)) {
      final List<SectionModel> picked = [];
      for (final id in configured) {
        final SectionModel? s = byId[id];
        if (s != null && !picked.contains(s)) picked.add(s);
        if (picked.length == favouriteCount) break;
      }
      if (picked.isNotEmpty) return picked;
    }
    return _byOrder(available).take(favouriteCount).toList();
  }

  static List<List<String>> _configuredLists(Map<String, dynamic>? config, List<String> customerRegions) {
    if (config == null) return const [];
    final List<List<String>> lists = [];
    final dynamic regions = config['regions'];
    if (regions is Map) {
      for (final regionId in customerRegions) {
        final dynamic ids = regions[regionId];
        if (ids is List && ids.isNotEmpty) {
          lists.add(ids.map((e) => e.toString()).toList());
          break;
        }
      }
    }
    final dynamic fallback = config['default'];
    if (fallback is List && fallback.isNotEmpty) lists.add(fallback.map((e) => e.toString()).toList());
    return lists;
  }

  // ---------------------------------------------------------------------------
  // Grouping
  // ---------------------------------------------------------------------------

  /// Groups [available] (already region-filtered) by `serviceGroup` under the
  /// published [groups]; see the class comment for the rules.
  static List<ServiceGroupView> group(List<SectionModel> available, List<ServiceGroupModel> groups) {
    final List<SectionModel> ordered = _byOrder(available);
    final Map<String, ServiceGroupModel> byId = {for (final g in groups) g.id: g};
    final Map<String, List<SectionModel>> members = {for (final g in groups) g.id: <SectionModel>[]};
    final List<SectionModel> ungrouped = [];
    for (final s in ordered) {
      final String groupId = (s.serviceGroup ?? '').trim();
      if (groupId.isNotEmpty && byId.containsKey(groupId)) {
        members[groupId]!.add(s);
      } else {
        ungrouped.add(s);
      }
    }

    final String? othersId = _othersGroupId(groups);
    final List<ServiceGroupView> result = [];
    bool ungroupedPlaced = false;
    for (final g in groups) {
      List<SectionModel> services = members[g.id]!;
      if (g.id == othersId && ungrouped.isNotEmpty) {
        services = _byOrder([...services, ...ungrouped]);
        ungroupedPlaced = true;
      }
      if (services.isEmpty) continue;
      result.add(ServiceGroupView(id: g.id, group: g, services: services));
    }
    if (!ungroupedPlaced && ungrouped.isNotEmpty) {
      result.add(ServiceGroupView(id: othersGroupId, services: ungrouped));
    }
    return result;
  }

  /// The client's own "Others" group, when they have one: the seeded id
  /// `others`, else a published group NAMED "Others" whatever its id (the
  /// client renames and re-creates groups; nothing here is hardcoded beyond
  /// recognising their own heading; by the English `name`, never the shown
  /// one). Null = none, and the ungrouped services
  /// get a trailing "Others" group of their own.
  static String? _othersGroupId(List<ServiceGroupModel> groups) {
    for (final g in groups) {
      if (g.id == othersGroupId) return g.id;
    }
    for (final g in groups) {
      final String name = g.name.trim().toLowerCase();
      if (name == 'others' || name == 'other' || name == 'autres') return g.id;
    }
    return null;
  }

  /// Stable sort by the section `order`; services without one keep their
  /// place after those with one (the query already orders by `order`).
  static List<SectionModel> _byOrder(List<SectionModel> sections) {
    final indexed = sections.asMap().entries.toList();
    indexed.sort((a, b) {
      final num? oa = a.value.order;
      final num? ob = b.value.order;
      if (oa != null && ob != null && oa != ob) return oa.compareTo(ob);
      if (oa == null && ob != null) return 1;
      if (oa != null && ob == null) return -1;
      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  /// Name filter used by the panel search bar (case and accents ignored,
  /// F87): the name as shown, or the English or French one (F62), whatever
  /// the app's language.
  static bool matches(SectionModel section, String query) =>
      SearchText.any([FinanceSection.label(section), ...LocalizedName.all(section.names, section.name)], query);
}
