import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/utils/region_service.dart';

/// The banners of the Spideli Finance screens (client point F7): the
/// published `banner_items` of the screen's section, live, for the customer's
/// region. Equality filters only (sorted in [FinanceBanners.visible]): no
/// composite index is needed.
abstract final class FinanceBannerService {
  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static final Map<FinanceBannerScreen, Future<String?>> _sectionIds = {};

  /// The `sectionId` of [screen]'s banners: "finance" for the home, else the
  /// id of the section with its `serviceTypeFlag`. Null when there is no
  /// such section (no banners then). Read once per run.
  static Future<String?> sectionIdOf(FinanceBannerScreen screen) {
    final String? flag = screen.serviceTypeFlag;
    if (flag == null) return Future.value(FinanceBanners.homeSectionId);
    return _sectionIds.putIfAbsent(screen, () async {
      try {
        final s = await _db.collection(CollectionName.sections).where('serviceTypeFlag', isEqualTo: flag).limit(1).get();
        // Not found (or offline with nothing cached): asked again next time.
        if (s.docs.isEmpty) _sectionIds.remove(screen);
        return s.docs.isEmpty ? null : s.docs.first.id;
      } catch (e) {
        log('finance banners: no section for $flag (${e.runtimeType})');
        _sectionIds.remove(screen);
        return null;
      }
    });
  }

  static final Map<FinanceBannerScreen, ({FinanceBannerLayout layout, List<String> regions})> _last = {};
  static final Map<FinanceBannerScreen, Stream<FinanceBannerLayout>> _shared = {};

  /// The regions [_regions] gives now, without waiting: from the Finance
  /// region last resolved.
  static List<String> _regionsNow() =>
      FinanceBanners.regionsFor(FinanceRegion.currentId, sameCountry: RegionService.withSameCountryRegions, fallback: () => RegionService.customerRegionIds);

  /// The last layout of [screen] seen this run, for the regions shown now:
  /// an area that scrolls back into view (or a screen opened again) starts
  /// with it instead of empty. Null after a region change, so a screen never
  /// paints another region's banners first.
  static FinanceBannerLayout? last(FinanceBannerScreen screen) {
    final cached = _last[screen];
    if (cached == null) return null;
    final now = _regionsNow();
    return cached.regions.length == now.length && cached.regions.every(now.contains) ? cached.layout : null;
  }

  /// [screen]'s banners, live, one listener for its three areas (closed when
  /// none listens any more), remembering the last layout ([last]).
  static Stream<FinanceBannerLayout> layout(FinanceBannerScreen screen) => _shared.putIfAbsent(
        screen,
        () => _load(screen).map((r) => (_last[screen] = r).layout).asBroadcastStream(onCancel: (sub) {
          sub.cancel();
          _shared.remove(screen);
        }),
      );

  /// The regions whose banners the Finance screens show now
  /// ([FinanceBanners.regionsFor]): the customer's Finance region with its
  /// country, else where they are.
  static Future<List<String>> _regions() async {
    String? id;
    try {
      id = (await FinanceRegion.current()).regionId;
    } catch (e) {
      log('finance banners: no Finance region (${e.runtimeType})');
    }
    return FinanceBanners.regionsFor(id, sameCountry: RegionService.withSameCountryRegions, fallback: () => RegionService.customerRegionIds);
  }

  /// The layout of [screen]'s banners, live: again when the admin changes a
  /// banner and when the customer's Finance region changes. Empty on error: a
  /// banner never stops a Finance screen.
  static Stream<({FinanceBannerLayout layout, List<String> regions})> _load(FinanceBannerScreen screen) {
    late final StreamController<({FinanceBannerLayout layout, List<String> regions})> out;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? docsSub;
    StreamSubscription<void>? regionSub;
    List<FinanceBanner>? banners;
    int asked = 0;
    // Set before anything is awaited on cancel: a listen still resuming opens nothing.
    bool cancelled = false;

    // The latest answer wins: a region read that finishes after a newer one is dropped.
    Future<void> emit() async {
      final list = banners;
      if (list == null) return;
      final int mine = ++asked;
      final regions = await _regions();
      if (mine != asked || cancelled) return;
      out.add((layout: FinanceBanners.layout(FinanceBanners.visible(list, regions)), regions: regions));
    }

    out = StreamController(
      onListen: () async {
        final String? sectionId = await sectionIdOf(screen);
        if (cancelled) return;
        if (sectionId == null) {
          out.add((layout: FinanceBannerLayout.empty, regions: _regionsNow()));
          return;
        }
        regionSub = FinanceRegion.changes.listen((_) => emit());
        docsSub = _db
            .collection(CollectionName.bannerItems)
            .where('sectionId', isEqualTo: sectionId)
            .where('is_publish', isEqualTo: true)
            .snapshots()
            .listen((s) {
          banners = [for (final d in s.docs) ?FinanceBanner.fromMap(d.id, d.data())];
          emit();
        }, onError: (Object e) => log('finance banners not loaded (${e.runtimeType})'));
      },
      onCancel: () async {
        cancelled = true;
        await regionSub?.cancel();
        await docsSub?.cancel();
        await out.close();
      },
    );
    return out.stream;
  }
}
