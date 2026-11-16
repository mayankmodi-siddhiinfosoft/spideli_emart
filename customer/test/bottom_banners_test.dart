import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_home_controller.dart';
import 'package:customer/controllers/home_parcel_controller.dart';
import 'package:customer/controllers/rental_home_controller.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/zone_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/home_services.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// The section's "bottom" banners at the foot of its home (client point 86), also
/// on the parcel, cab and rental homes: published, of that section, its region.
/// The main home shows those of every service (client point 107).
void main() {
  late FakeFirebaseFirestore db;

  Future<void> banner(String id, {String position = 'bottom', String section = 's1', bool published = true, List<String>? regions, Object? order = 0, String? photo}) => db.collection('banner_items').doc(id).set({
    'id': id,
    'title': id,
    'photo': photo ?? 'https://x/$id.jpg',
    'position': position,
    'sectionId': section,
    'is_publish': published,
    if (order != null) 'set_order': order,
    if (regions != null) 'regionIds': regions,
  });

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.sectionConstantModel = SectionModel(id: 's1');
    await banner('foot');
    await banner('top', position: 'top');
    await banner('middle', position: 'middle');
    await banner('other', section: 's2');
    await banner('hidden', published: false);
    await banner('elsewhere', regions: const ['ga']);
  });

  test('the foot of a section also holds its four Bottom positions, in position order', () async {
    await banner('down', position: 'bottom_down', order: 1);
    await banner('up', position: 'bottom_up', order: 9);
    await banner('right', position: 'bottom_right', order: 2);
    await banner('left', position: 'bottom_left', order: 3);
    expect((await FireStoreUtils.getHomeFooterBanner()).map((b) => b.id), ['up', 'left', 'right', 'foot', 'down']);
  });

  test('the foot of a section keeps one banner per named position, and no picture twice', () async {
    await banner('up2', position: 'bottom_up', order: 1);
    await banner('up1', position: 'bottom_up', order: 1);
    await banner('copy', position: 'bottom_down', photo: 'https://x/up1.jpg');
    await banner('foot2', order: 5);
    expect((await FireStoreUtils.getHomeFooterBanner()).map((b) => b.id), ['up1', 'foot', 'foot2']);
  });

  test("a banner of another region does not take a named position from one of the customer's", () async {
    await banner('there', position: 'bottom_up', order: 0, regions: const ['ga']);
    await banner('anywhere', position: 'bottom_up', order: 1);
    final Iterable<String?> shown = (await FireStoreUtils.getHomeFooterBanner()).map((b) => b.id);
    expect(shown, contains('anywhere'));
    expect(shown.where((id) => id == 'there' || id == 'anywhere'), hasLength(1));
  });

  test('the cab home reads them, and its top banners stay apart', () async {
    final CabHomeController controller = CabHomeController();
    await controller.getData();
    expect(controller.bannerBottomHome.map((b) => b.id), ['foot']);
    expect(controller.bannerTopHome.map((b) => b.id), ['top']);
  });

  test('the parcel home reads them', () async {
    final HomeParcelController controller = HomeParcelController();
    controller.loadData();
    while (controller.isLoading.value) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.bannerBottomHome.map((b) => b.id), ['foot']);
  });

  test('the rental home reads them', () async {
    final RentalHomeController controller = RentalHomeController();
    await controller.getBottomBanners();
    expect(controller.bannerBottomHome.map((b) => b.id), ['foot']);
  });

  group('the main home', () {
    List<String> urls(List<HomeBanner> banners) => [for (final b in banners) b.imageUrl];

    test('reads the published bottom banners of every service', () async {
      expect(urls(await HomeServices.loadBottomBanners()), ['https://x/elsewhere.jpg', 'https://x/foot.jpg', 'https://x/other.jpg']);
    });

    test("keeps the admin's order, also stored as text; a banner without one comes last", () async {
      await db.collection('banner_items').doc('elsewhere').delete();
      await db.collection('banner_items').doc('foot').delete();
      await db.collection('banner_items').doc('other').delete();
      await banner('ten', order: '10');
      await banner('two', order: 2);
      await banner('none', order: null);
      expect(urls(await HomeServices.loadBottomBanners()), ['https://x/two.jpg', 'https://x/ten.jpg', 'https://x/none.jpg']);
    });

    test('leaves out a banner without a picture', () async {
      await banner('blank', photo: ' ');
      expect(urls(await HomeServices.loadBottomBanners()), isNot(contains(' ')));
      expect(await HomeServices.loadBottomBanners(), hasLength(3));
    });

    test('a failed read leaves the home without them', () async {
      FireStoreUtils.fireStore = _BrokenFirestore();
      expect(await HomeServices.loadBottomBanners(), isEmpty);
    });

    test("shows the customer's regions and leaves out a service that is switched off", () {
      final List<HomeBanner> banners = [
        HomeBanner(imageUrl: 'all', sectionId: 's1'),
        HomeBanner(imageUrl: 'here', sectionId: 's1', regionIds: const ['cm']),
        HomeBanner(imageUrl: 'there', sectionId: 's1', regionIds: const ['ga']),
        HomeBanner(imageUrl: 'off', sectionId: 'gone'),
        HomeBanner(imageUrl: 'no service'),
      ];
      expect(urls(HomeServices.bottomBannersFor(banners, sections: [SectionModel(id: 's1')], customerRegions: const ['cm'])), ['all', 'here', 'no service']);
    });

    test('reads the four Bottom positions of the admin panel, and the older plain one', () async {
      await banner('up', position: 'bottom_up', order: 1);
      await banner('down', position: 'bottom_down', order: 2);
      await banner('right', position: 'bottom_right', order: 3);
      await banner('left', position: 'bottom_left', order: 4);
      final List<HomeBanner> read = await HomeServices.loadBottomBanners();
      expect(read.map((b) => b.position).toSet(), {'bottom', 'bottom_up', 'bottom_down', 'bottom_right', 'bottom_left'});
      expect(urls(read), isNot(contains('https://x/top.jpg')));
      expect(urls(read), isNot(contains('https://x/middle.jpg')));
    });

    group('by position', () {
      HomeBanner at(String? position, [String? name]) => HomeBanner(imageUrl: name ?? position ?? 'older', position: position);
      List<List<String>> layout(List<HomeBanner> banners) => [
        for (final List<HomeBanner> row in HomeServices.bottomBannerRows(banners)) [for (final HomeBanner b in row) b.imageUrl],
      ];

      test('Up on top, Left and Right side by side, Down last, whatever their order', () {
        expect(layout([at('bottom_down'), at('bottom_right'), at('bottom_up'), at('bottom_left')]), [
          ['bottom_up'],
          ['bottom_left', 'bottom_right'],
          ['bottom_down'],
        ]);
      });

      test('a Left or a Right with no partner has the row to itself', () {
        expect(layout([at('bottom_right')]), [
          ['bottom_right'],
        ]);
        expect(layout([at('bottom_up'), at('bottom_left')]), [
          ['bottom_up'],
          ['bottom_left'],
        ]);
      });

      test('a position holds one banner, the first: a second one set there stays out', () {
        expect(layout([at('bottom_up', 'first'), at('bottom_up', 'second'), at('bottom_left'), at('bottom_right'), at('bottom_down')]), [
          ['first'],
          ['bottom_left', 'bottom_right'],
          ['bottom_down'],
        ]);
      });

      test('a second banner never moves to a free position', () {
        expect(layout([at('bottom_up', 'first'), at('bottom_up', 'second')]), [
          ['first'],
        ]);
      });

      test('the same picture never shows twice', () {
        expect(layout([at('bottom_up', 'same'), at('bottom_down', 'same'), at('bottom_down', 'other')]), [
          ['same'],
          ['other'],
        ]);
      });

      test('a picture left out with a second banner can still fill its own position', () {
        expect(layout([at('bottom_up', 'a'), at('bottom_up', 'b'), at('bottom_down', 'b')]), [
          ['a'],
          ['b'],
        ]);
      });

      test('never more than four, with older banners taking the places left free', () {
        expect(layout([at('bottom', 'o1'), at('bottom', 'o2'), at('bottom', 'o3')]), [
          ['o1'],
          ['o2', 'o3'],
        ]);
        expect(layout([at('bottom_down', 'down'), at('bottom', 'o1'), at(null, 'o2'), at('bottom_up', 'up'), at('bottom', 'o3')]), [
          ['up'],
          ['o1', 'o2'],
          ['down'],
        ]);
        expect(layout([at('bottom', 'o1'), at('bottom', 'o2'), at('bottom', 'o3'), at('bottom', 'o4'), at('bottom', 'o5')]), [
          ['o1'],
          ['o2', 'o3'],
          ['o4'],
        ]);
      });

      test('no banner, no row', () {
        expect(layout(const []), isEmpty);
      });
    });

    group('a tap opens', () {
      BannerTarget target(String? type, String? id, [String? section]) => HomeBanner(imageUrl: 'x', redirectType: type, redirectId: id).targetIn(section);

      test('the store, the product or the link it points at', () {
        expect(target('store', 'v1', 'delivery-service'), BannerTarget.store);
        expect(target('product', 'p1', 'ecommerce-service'), BannerTarget.product);
        expect(target('external_link', 'https://x', 'delivery-service'), BannerTarget.link);
        expect(target('service', 's1', 'delivery-service'), BannerTarget.service);
      });

      test('in On Demand, one of its services', () {
        expect(target('store', 's1', 'ondemand-service'), BannerTarget.service);
      });

      test('only the section when it points at nothing', () {
        expect(target('', '', 'delivery-service'), BannerTarget.none);
        expect(target('store', ' ', 'delivery-service'), BannerTarget.none);
        expect(target(null, null, 'delivery-service'), BannerTarget.none);
        expect(target('other', 'x', 'delivery-service'), BannerTarget.none);
      });

      test('the banner reads where it points from the admin\'s fields', () {
        final HomeBanner? b = HomeBanner.parse({'photo': 'x', 'sectionId': 's1', 'position': 'bottom_up', 'redirect_type': 'store', 'redirect_id': 'v1'});
        expect(b?.position, 'bottom_up');
        expect(b?.redirectType, 'store');
        expect(b?.redirectId, 'v1');
        expect(HomeBanner.parse({'photo': 'x', 'redirect_type': '', 'redirect_id': ''})?.redirectId, isNull);
      });
    });

    group('a store is in reach', () {
      final List<ZoneModel> zones = [
        ZoneModel(id: 'z1', area: const [GeoPoint(0, 0), GeoPoint(0, 10), GeoPoint(10, 10), GeoPoint(10, 0)]),
      ];

      test('when its zone covers the customer', () {
        expect(HomeServices.zoneCovers('z1', zones, 5, 5), isTrue);
        expect(HomeServices.zoneCovers('z1', zones, 50, 50), isFalse);
      });

      test('when that is not known', () {
        expect(HomeServices.zoneCovers('gone', zones, 50, 50), isTrue);
        expect(HomeServices.zoneCovers('z1', zones, null, null), isTrue);
      });
    });

  });

  test('a service a banner opens may have no sub-category', () async {
    expect(await FireStoreUtils.getSubCategoryById(''), isNull);
  });
}

class _BrokenFirestore extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
}
