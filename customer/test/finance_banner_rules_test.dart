// F7: banners on the Spideli Finance screens (APP-SPEC-F7-FINANCE-BANNERS).
import 'package:customer/models/section_model.dart';
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/utils/home_services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FinanceBanner b(String id, {String position = 'top', Object? order, List<String>? regions, String? photo}) => FinanceBanner.fromMap(id, {
        'photo': photo ?? 'https://img/$id.png',
        'title': id,
        'position': position,
        'set_order': ?order,
        'regionIds': ?regions,
        'is_publish': true,
      })!;

  test('a banner needs a picture and to be published; set_order may be text', () {
    expect(FinanceBanner.fromMap('x', {'photo': '', 'is_publish': true}), isNull);
    expect(FinanceBanner.fromMap('x', {'photo': 'p', 'is_publish': false}), isNull);
    expect(FinanceBanner.fromMap('x', {'photo': 'p'}), isNull);
    expect(b('a', order: '2').order, 2);
    expect(b('a').order, double.infinity, reason: 'without one, last');
  });

  test('the customer\'s region, or every region; in set_order; a picture only once', () {
    final list = FinanceBanners.visible([
      b('c', order: 3),
      b('a', order: 1, regions: ['yaounde']),
      b('india', order: 0, regions: ['india']),
      b('b', order: '2'),
      b('dup', order: 9, photo: 'https://img/c.png'),
    ], ['yaounde']);
    expect(list.map((x) => x.id), ['a', 'b', 'c']);
  });

  test('the same picture may sit at two positions, once at each', () {
    final list = FinanceBanners.visible([
      b('top', order: 1, photo: 'https://img/same.png'),
      b('top2', order: 2, photo: 'https://img/same.png'),
      b('foot', order: 3, position: 'bottom', photo: 'https://img/same.png'),
    ], const []);
    expect(list.map((x) => x.id), ['top', 'foot']);
  });

  test('placed by position; a position the screen does not have goes at the top', () {
    final l = FinanceBanners.layout([
      b('t1'),
      b('m1', position: 'middle'),
      b('u1', position: 'bottom_up'),
      b('l1', position: 'bottom_left'),
      b('r1', position: 'bottom_right'),
      b('d1', position: 'bottom_down'),
      b('p1', position: 'bottom'),
      b('p2', position: 'bottom'),
      b('odd', position: 'sidebar'),
      b('blank', position: ''),
    ]);
    expect(l.top.map((x) => x.id), ['t1', 'odd', 'blank']);
    expect(l.middle.map((x) => x.id), ['m1']);
    expect((l.bottomUp.single.id, l.bottomLeft.single.id, l.bottomRight.single.id, l.bottomDown.single.id), ('u1', 'l1', 'r1', 'd1'));
    expect(l.bottom.map((x) => x.id), ['p1', 'p2'], reason: 'several at one position slide');
    expect(FinanceBannerLayout.empty.has(FinanceBannerPlace.bottom), isFalse);
  });

  test('the screens and their sections', () {
    expect(FinanceBannerScreen.home.serviceTypeFlag, isNull, reason: 'sectionId "finance", no sections document');
    expect(FinanceBannerScreen.values.map((s) => s.serviceTypeFlag), [null, 'tontine-service', 'loan-service', 'investment-service']);
    String? flag(String id) => {'t1': 'tontine-service', 'food': 'restaurant-service'}[id];
    expect(FinanceBanners.isFinanceSection('finance', flag), isTrue);
    expect(FinanceBanners.isFinanceSection('t1', flag), isTrue);
    expect(FinanceBanners.isFinanceSection('food', flag), isFalse);
    expect(FinanceBanners.isFinanceSection(null, flag), isFalse);
  });

  test('a Finance banner never shows on the main home', () {
    final sections = [
      SectionModel(id: 'food', serviceTypeFlag: 'restaurant-service'),
      SectionModel(id: 't1', serviceTypeFlag: 'tontine-service'),
    ];
    final banners = [
      HomeBanner(imageUrl: 'a', sectionId: 'food', position: 'bottom_up'),
      HomeBanner(imageUrl: 'b', sectionId: 't1', position: 'bottom_up'),
      HomeBanner(imageUrl: 'c', sectionId: 'finance', position: 'bottom_up'),
      HomeBanner(imageUrl: 'd', position: 'bottom_down'),
    ];
    expect(HomeServices.bottomBannersFor(banners, sections: sections, customerRegions: const []).map((x) => x.imageUrl), ['a', 'd']);
  });

  group('which regions a Finance screen shows the banners of', () {
    // Douala and Kribi are in Cameroon; India is alone in its country.
    List<String> sameCountry(List<String> ids) => {
          for (final id in ids) ...(id == 'india' ? ['india'] : ['douala', 'kribi']),
        }.toList();

    test('the Finance region the customer chose, with its country, not where they are', () {
      expect(FinanceBanners.regionsFor('india', sameCountry: sameCountry, fallback: () => ['douala', 'kribi']), ['india']);
      expect(FinanceBanners.regionsFor('kribi', sameCountry: sameCountry, fallback: () => ['india']), ['douala', 'kribi']);
    });

    test('no Finance region (not offered, not resolved yet): where they are, as on the main home', () {
      expect(FinanceBanners.regionsFor(null, sameCountry: sameCountry, fallback: () => ['douala', 'kribi']), ['douala', 'kribi']);
      expect(FinanceBanners.regionsFor('', sameCountry: sameCountry, fallback: () => ['douala']), ['douala']);
    });

    test('the region rule then keeps its banners and those for everyone', () {
      final banners = [
        const FinanceBanner(id: 'd', photo: 'd.png', regionIds: ['douala']),
        const FinanceBanner(id: 'i', photo: 'i.png', regionIds: ['india']),
        const FinanceBanner(id: 'all', photo: 'all.png'),
      ];
      final inIndia = FinanceBanners.visible(banners, FinanceBanners.regionsFor('india', sameCountry: sameCountry, fallback: () => ['douala', 'kribi']));
      expect(inIndia.map((b) => b.id), ['all', 'i']);
      final inDouala = FinanceBanners.visible(banners, FinanceBanners.regionsFor('douala', sameCountry: sameCountry, fallback: () => const []));
      expect(inDouala.map((b) => b.id), ['all', 'd']);
    });
  });
}
