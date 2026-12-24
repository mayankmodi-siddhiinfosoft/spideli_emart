/// Banners on the Spideli Finance screens (client point F7,
/// APP-SPEC-F7-FINANCE-BANNERS): the admin's usual `banner_items`, with
/// `sectionId` "finance" (the Finance home) or the Tontine / Loan /
/// Investment section's id. Pure rules, unit tested in
/// test/finance_banner_rules_test.dart.
library;

import 'package:customer/models/banner_model.dart';
import 'package:customer/utils/region_service.dart';

/// The Finance screens that show banners, and how each names its section.
enum FinanceBannerScreen {
  /// The main Spideli Finance screen: the fixed `sectionId` "finance".
  home(null),
  tontine('tontine-service'),
  loan('loan-service'),
  investment('investment-service');

  /// `sections/{id}.serviceTypeFlag` of the screen's section (the home has none).
  final String? serviceTypeFlag;

  const FinanceBannerScreen(this.serviceTypeFlag);
}

/// The three banner areas of a screen, as on the other home screens.
enum FinanceBannerPlace { top, middle, bottom }

/// One Finance banner (`banner_items/{id}`). It opens nothing: these screens
/// have no store or product to show (`redirect_type` is empty).
class FinanceBanner {
  final String id;
  final String photo;
  final String title;

  /// Every place the banner shows (client point 82, [bannerPositionsOf]).
  final List<String> positions;
  final num order;
  final List<String> regionIds;

  const FinanceBanner({required this.id, required this.photo, this.title = '', this.positions = const ['top'], this.order = double.infinity, this.regionIds = const []});

  /// The same banner at [places] only.
  FinanceBanner onlyAt(List<String> places) => FinanceBanner(id: id, photo: photo, title: title, positions: places, order: order, regionIds: regionIds);

  /// Null for a banner that cannot be shown (no picture, not published).
  static FinanceBanner? fromMap(String id, Map<String, dynamic> m) {
    final String photo = (m['photo'] ?? '').toString().trim();
    if (photo.isEmpty || m['is_publish'] != true) return null;
    return FinanceBanner(
      id: id,
      photo: photo,
      title: (m['title'] ?? '').toString(),
      positions: bannerPositionsOf(m),
      // Also saved as text by the panel; a banner without one comes last.
      order: bannerOrder(m['set_order']),
      regionIds: RegionService.toIdList(m['regionIds']),
    );
  }
}

/// The banners of one Finance screen, placed as on the other home screens.
class FinanceBannerLayout {
  final List<FinanceBanner> top;
  final List<FinanceBanner> middle;

  /// Bottom Up, then Bottom Left and Bottom Right side by side, then Bottom
  /// Down, then the plain Bottom; each a slider of its banners (empty: left out).
  final List<FinanceBanner> bottomUp;
  final List<FinanceBanner> bottomLeft;
  final List<FinanceBanner> bottomRight;
  final List<FinanceBanner> bottomDown;
  final List<FinanceBanner> bottom;

  const FinanceBannerLayout({
    this.top = const [],
    this.middle = const [],
    this.bottomUp = const [],
    this.bottomLeft = const [],
    this.bottomRight = const [],
    this.bottomDown = const [],
    this.bottom = const [],
  });

  static const FinanceBannerLayout empty = FinanceBannerLayout();

  bool get hasBottom => bottomUp.isNotEmpty || bottomLeft.isNotEmpty || bottomRight.isNotEmpty || bottomDown.isNotEmpty || bottom.isNotEmpty;

  bool has(FinanceBannerPlace place) => switch (place) {
        FinanceBannerPlace.top => top.isNotEmpty,
        FinanceBannerPlace.middle => middle.isNotEmpty,
        FinanceBannerPlace.bottom => hasBottom,
      };
}

abstract final class FinanceBanners {
  /// `sectionId` of the Finance home's banners (no `sections` document).
  static const String homeSectionId = 'finance';

  /// The `serviceTypeFlag`s of the Finance sections whose banners belong to
  /// the Finance screens, never to the main home.
  static final Set<String> sectionFlags = {
    for (final s in FinanceBannerScreen.values)
      if (s.serviceTypeFlag != null) s.serviceTypeFlag!,
  };

  /// Whether a banner of [sectionId] belongs to a Finance screen (F7): the
  /// home's fixed id, or a section whose flag is a Finance one ([flagOf]
  /// gives a section id's `serviceTypeFlag`).
  static bool isFinanceSection(String? sectionId, String? Function(String id) flagOf) {
    if (sectionId == null || sectionId.isEmpty) return false;
    if (sectionId == homeSectionId) return true;
    return sectionFlags.contains((flagOf(sectionId) ?? '').trim().toLowerCase());
  }

  /// The regions whose banners a Finance screen shows: the customer's
  /// Finance region (the one they chose, client point 97, or where they are)
  /// with the other regions of its country ([sameCountry], point 82), as the
  /// billers and settings follow it; without one, where they are
  /// ([fallback], the main home's rule).
  static List<String> regionsFor(String? financeRegionId, {required List<String> Function(List<String> ids) sameCountry, required List<String> Function() fallback}) =>
      financeRegionId == null || financeRegionId.isEmpty ? fallback() : sameCountry([financeRegionId]);

  /// The places of a screen besides the top: any other goes at the top.
  static const Set<String> _belowTop = {'middle', ...BottomBannerPosition.all};

  /// The banners this customer sees: those of [customerRegions], or with no
  /// `regionIds` (client point 82), in `set_order`; a picture only once per
  /// position (the same picture may sit at two positions). A banner at
  /// several places (F82) keeps those where its picture is not shown yet.
  static List<FinanceBanner> visible(Iterable<FinanceBanner> banners, List<String> customerRegions) {
    final list = banners.where((b) => RegionService.isBannerShown(b.regionIds, customerRegions)).toList()
      ..sort((a, b) {
        final int byOrder = a.order.compareTo(b.order);
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });
    final Set<String> pictures = {};
    final List<FinanceBanner> out = [];
    for (final b in list) {
      final List<String> kept = [
        for (final p in b.positions)
          if (pictures.add('${_belowTop.contains(p) ? p : 'top'}|${b.photo}')) p,
      ];
      if (kept.isNotEmpty) out.add(kept.length == b.positions.length ? b : b.onlyAt(kept));
    }
    return out;
  }

  /// Each banner at each of its `positions`; a position the screen does not
  /// have goes at the top.
  static FinanceBannerLayout layout(List<FinanceBanner> banners) {
    List<FinanceBanner> at(String p) => [for (final b in banners) if (b.positions.contains(p)) b];
    return FinanceBannerLayout(
      top: [for (final b in banners) if (b.positions.any((p) => !_belowTop.contains(p))) b],
      middle: at('middle'),
      bottomUp: at(BottomBannerPosition.up),
      bottomLeft: at(BottomBannerPosition.left),
      bottomRight: at(BottomBannerPosition.right),
      bottomDown: at(BottomBannerPosition.down),
      bottom: at(BottomBannerPosition.bottom),
    );
  }
}
