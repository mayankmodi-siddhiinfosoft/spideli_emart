import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/utils/home_services.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Client point 82 (APP-SPEC-F82-BANNER-SEVERAL-POSITIONS): the admin ticks
/// several places for one banner, saved in `banner_items.positions` (with
/// `position` = the first, for older apps). The banner shows in each place.
/// An older banner has only `position`; one with neither is a Top banner.
void main() {
  group('the places of a banner', () {
    test('the ticked positions, trimmed, in lower case, each once, in order', () {
      expect(bannerPositionsOf({'positions': ['top', 'bottom_up'], 'position': 'top'}), ['top', 'bottom_up']);
      expect(bannerPositionsOf({'positions': [' Middle ', 'TOP', 'middle', '', 3, null], 'position': 'middle'}), ['middle', 'top']);
    });

    test('an older banner: its one position', () {
      expect(bannerPositionsOf({'position': 'bottom_down'}), ['bottom_down']);
      expect(bannerPositionsOf({'positions': [], 'position': ' Middle '}), ['middle']);
      expect(bannerPositionsOf({'positions': 'top', 'position': 'middle'}), ['middle'], reason: 'not a list');
      expect(bannerPositionsOf({'positions': ['', ' '], 'position': 'bottom'}), ['bottom']);
    });

    test('neither: the top', () {
      expect(bannerPositionsOf({}), ['top']);
      expect(bannerPositionsOf(null), ['top']);
      expect(bannerPositionsOf({'position': ''}), ['top']);
      expect(bannerPositionsOf({'position': null, 'positions': null}), ['top']);
    });

    test('every banner of the app carries them', () {
      final Map<String, dynamic> two = {'id': 'b', 'photo': 'https://x/b.jpg', 'is_publish': true, 'positions': ['top', 'bottom_up'], 'position': 'top'};
      expect(BannerModel.fromJson(two).positions, ['top', 'bottom_up']);
      expect(BannerModel.fromJson(two).position, 'top', reason: 'kept as saved');
      expect(HomeBanner.parse(two)!.positions, ['top', 'bottom_up']);
      expect(FinanceBanner.fromMap('b', two)!.positions, ['top', 'bottom_up']);
      expect(BannerModel.fromJson({'id': 'old', 'position': 'middle'}).positions, ['middle']);
      expect(BannerModel.fromJson({'id': 'none'}).positions, ['top']);
      expect(HomeBanner.parse('https://x/plain.jpg')!.positions, ['top']);
      expect(HomeBanner(imageUrl: 'x', position: 'bottom_left').positions, ['bottom_left']);
    });

    test('set_order saved as text does not stop the banner being read', () {
      expect(BannerModel.fromJson({'id': 'b', 'set_order': '3'}).setOrder, 3);
      expect(BannerModel.fromJson({'id': 'b', 'set_order': 2}).setOrder, 2);
      expect(BannerModel.fromJson({'id': 'b'}).setOrder, isNull);
    });
  });

  group("a section's home (FireStoreUtils)", () {
    late FakeFirebaseFirestore db;

    Future<void> banner(String id, {List<String>? positions, String? position, String section = 's1', Object? order = 0, String? photo, bool published = true, List<String>? regions}) =>
        db.collection('banner_items').doc(id).set({
          'id': id,
          'title': id,
          'photo': photo ?? 'https://x/$id.jpg',
          'positions': ?positions,
          'position': position ?? positions?.first,
          'sectionId': section,
          'is_publish': published,
          'set_order': ?order,
          'redirect_type': 'store',
          'redirect_id': 'v_$id',
          'regionIds': ?regions,
        });

    List<String?> ids(List<BannerModel> banners) => [for (final b in banners) b.id];

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.sectionConstantModel = SectionModel(id: 's1');
    });

    test('a banner ticked for Top and Bottom up shows at the top and at the foot, with the same picture and link', () async {
      await banner('both', positions: ['top', 'bottom_up']);
      await banner('top', position: 'top', order: 1);
      await banner('foot', position: 'bottom');
      final List<BannerModel> top = await FireStoreUtils.getHomeTopBanner();
      final List<BannerModel> foot = await FireStoreUtils.getHomeFooterBanner();
      expect(ids(top), ['both', 'top']);
      expect(ids(foot), ['both', 'foot']);
      expect(ids(await FireStoreUtils.getHomeBottomBanner()), isEmpty);
      expect((foot.first.photo, foot.first.redirect_type, foot.first.redirect_id), (top.first.photo, top.first.redirect_type, top.first.redirect_id));
    });

    test('a banner whose first place is Middle also shows at the top', () async {
      await banner('mid_top', positions: ['middle', 'top']);
      expect(ids(await FireStoreUtils.getHomeTopBanner()), ['mid_top']);
      expect(ids(await FireStoreUtils.getHomeBottomBanner()), ['mid_top']);
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), isEmpty);
    });

    test('an older banner with only position stays in its one place', () async {
      await banner('old_mid', position: 'middle');
      await banner('old_down', position: 'bottom_down');
      expect(ids(await FireStoreUtils.getHomeTopBanner()), isEmpty);
      expect(ids(await FireStoreUtils.getHomeBottomBanner()), ['old_mid']);
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), ['old_down']);
    });

    test('a banner with no position at all is a Top banner', () async {
      await db.collection('banner_items').doc('bare').set({'id': 'bare', 'photo': 'https://x/bare.jpg', 'sectionId': 's1', 'is_publish': true, 'set_order': 0});
      expect(ids(await FireStoreUtils.getHomeTopBanner()), ['bare']);
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), isEmpty);
    });

    test('still: published, of the section, of the region, in set_order (also as text)', () async {
      await banner('third', positions: ['top', 'bottom_left'], order: '10');
      await banner('first', positions: ['top'], order: 1);
      await banner('second', position: 'top', order: 2);
      await banner('off', positions: ['top', 'bottom_left'], published: false);
      await banner('other', positions: ['top', 'bottom_left'], section: 's2');
      await banner('away', positions: ['top', 'bottom_left'], regions: const ['nowhere']);
      expect(ids(await FireStoreUtils.getHomeTopBanner()), ['first', 'second', 'third']);
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), ['third']);
    });

    test('at the foot, a banner ticked for two Bottom places holds both and slides once', () async {
      await banner('two', positions: ['bottom_up', 'bottom_down'], order: 1);
      await banner('later_down', position: 'bottom_down', order: 2);
      await banner('right', position: 'bottom_right', order: 3);
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), ['two', 'right']);
    });

    test('at the foot, a copy of a picture under another banner still stays out', () async {
      // Its first place is Bottom down, but it is also ticked for Bottom up,
      // which comes before the copy's Bottom left.
      await banner('two', positions: ['bottom_down', 'bottom_up'], photo: 'https://x/same.jpg');
      await banner('copy', position: 'bottom_left', photo: 'https://x/same.jpg');
      await banner('right', position: 'bottom_right');
      expect(ids(await FireStoreUtils.getHomeFooterBanner()), ['two', 'right']);
    });
  });

  group('the main home', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
    });

    test('reads a banner whose first place is not a Bottom one, and the older ones, once each', () async {
      final CollectionReference<Map<String, dynamic>> items = db.collection('banner_items');
      await items.doc('top_up').set({'photo': 'https://x/top_up.jpg', 'positions': ['top', 'bottom_up'], 'position': 'top', 'sectionId': 's1', 'is_publish': true, 'set_order': 2});
      await items.doc('up_down').set({'photo': 'https://x/up_down.jpg', 'positions': ['bottom_up', 'bottom_down'], 'position': 'bottom_up', 'sectionId': 's1', 'is_publish': true, 'set_order': 1});
      await items.doc('older').set({'photo': 'https://x/older.jpg', 'position': 'bottom_left', 'sectionId': 's1', 'is_publish': true, 'set_order': 3});
      await items.doc('unticked').set({'photo': 'https://x/unticked.jpg', 'positions': ['top'], 'position': 'top', 'sectionId': 's1', 'is_publish': true});
      await items.doc('off').set({'photo': 'https://x/off.jpg', 'positions': ['bottom_up'], 'position': 'bottom_up', 'sectionId': 's1', 'is_publish': false});
      final List<HomeBanner> read = await HomeServices.loadBottomBanners();
      expect([for (final b in read) b.imageUrl], ['https://x/up_down.jpg', 'https://x/top_up.jpg', 'https://x/older.jpg']);
      expect(read[1].positions, ['top', 'bottom_up']);
    });

    group('rows', () {
      List<List<String>> layout(List<HomeBanner> banners) => [
        for (final List<HomeBanner> row in HomeServices.bottomBannerRows(banners)) [for (final HomeBanner b in row) b.imageUrl],
      ];

      test('a banner ticked for Top and Bottom up is in the Bottom up row', () {
        expect(layout([HomeBanner(imageUrl: 'both', positions: const ['top', 'bottom_up']), HomeBanner(imageUrl: 'down', position: 'bottom_down')]), [
          ['both'],
          ['down'],
        ]);
      });

      test('a banner ticked for Bottom up and Bottom down is in both rows, same picture', () {
        final HomeBanner two = HomeBanner(imageUrl: 'two', positions: const ['bottom_up', 'bottom_down'], redirectType: 'store', redirectId: 'v1');
        final List<List<HomeBanner>> rows = HomeServices.bottomBannerRows([two, HomeBanner(imageUrl: 'left', position: 'bottom_left')]);
        expect([for (final r in rows) [for (final b in r) b.imageUrl]], [
          ['two'],
          ['left'],
          ['two'],
        ]);
        expect(identical(rows.first.single, rows.last.single), isTrue, reason: 'the same banner, so the same link');
      });

      test('it holds its places: a later banner set there stays out', () {
        expect(layout([HomeBanner(imageUrl: 'two', positions: const ['bottom_up', 'bottom_down']), HomeBanner(imageUrl: 'later', position: 'bottom_down')]), [
          ['two'],
          ['two'],
        ]);
      });

      test('another banner with the same picture still stays out', () {
        expect(layout([HomeBanner(imageUrl: 'same', positions: const ['bottom_up', 'bottom_left']), HomeBanner(imageUrl: 'same', position: 'bottom_down')]), [
          ['same'],
          ['same'],
        ]);
      });

      test('a banner at a Bottom place does not also take a free one', () {
        expect(layout([HomeBanner(imageUrl: 'up', positions: const ['bottom', 'bottom_up']), HomeBanner(imageUrl: 'older', position: 'bottom')]), [
          ['up'],
          ['older'],
        ]);
      });
    });
  });

  group('Events and Real Estate', () {
    setUp(() {
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      EventService.regionsSource = () => const [];
    });

    test('a banner ticked for several places is in each list; one with neither field is at the top', () async {
      final CollectionReference<Map<String, dynamic>> items = FireStoreUtils.fireStore.collection('banner_items');
      await items.doc('a').set({'sectionId': 'evs', 'is_publish': true, 'positions': ['top', 'bottom_down'], 'position': 'top', 'set_order': 1, 'photo': 'https://x/a.jpg'});
      await items.doc('b').set({'sectionId': 'evs', 'is_publish': true, 'positions': ['middle', 'bottom_up', 'bottom_left'], 'position': 'middle', 'set_order': 2, 'photo': 'https://x/b.jpg'});
      await items.doc('c').set({'sectionId': 'evs', 'is_publish': true, 'position': 'middle', 'set_order': 3, 'photo': 'https://x/c.jpg'});
      await items.doc('d').set({'sectionId': 'evs', 'is_publish': true, 'position': '', 'set_order': 4, 'photo': 'https://x/d.jpg'});
      final r = await EventService.banners('evs');
      expect([for (final x in r.top) x.id], ['a', 'd']);
      expect([for (final x in r.middle) x.id], ['b', 'c']);
      expect([for (final x in r.bottom) x.id], ['a', 'b'], reason: 'once each in the bottom slider');
    });
  });

  group('Finance screens', () {
    FinanceBanner b(String id, List<String> positions, {String? photo, int order = 0}) =>
        FinanceBanner.fromMap(id, {'photo': photo ?? 'https://img/$id.png', 'positions': positions, 'position': positions.first, 'is_publish': true, 'set_order': order})!;

    test('a banner ticked for Top and Bottom up is in both', () {
      final FinanceBannerLayout l = FinanceBanners.layout(FinanceBanners.visible([b('both', ['top', 'bottom_up'])], const []));
      expect(l.top.map((x) => x.id), ['both']);
      expect(l.bottomUp.map((x) => x.id), ['both']);
      expect(l.middle, isEmpty);
    });

    test('a picture once per place: a copy drops only the place it repeats', () {
      final List<FinanceBanner> shown = FinanceBanners.visible([
        b('first', ['top'], photo: 'https://img/same.png', order: 1),
        b('second', ['top', 'bottom'], photo: 'https://img/same.png', order: 2),
      ], const []);
      final FinanceBannerLayout l = FinanceBanners.layout(shown);
      expect(l.top.map((x) => x.id), ['first']);
      expect(l.bottom.map((x) => x.id), ['second']);
    });

    test('an older banner stays at its one position', () {
      final FinanceBannerLayout l = FinanceBanners.layout([FinanceBanner.fromMap('old', {'photo': 'p', 'is_publish': true, 'position': 'bottom_left'})!]);
      expect(l.bottomLeft.map((x) => x.id), ['old']);
      expect(l.top, isEmpty);
    });
  });
}
