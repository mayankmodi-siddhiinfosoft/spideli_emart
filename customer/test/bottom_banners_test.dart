import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_home_controller.dart';
import 'package:customer/controllers/home_parcel_controller.dart';
import 'package:customer/controllers/rental_home_controller.dart';
import 'package:customer/models/section_model.dart';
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

    test("lays them out as in the client's mock-up: full, full, two side by side, full", () {
      expect(HomeServices.bannerRows([1, 2, 3, 4, 5]), [
        [1],
        [2],
        [3, 4],
        [5],
      ]);
    });

    test('then the same rows again', () {
      expect(HomeServices.bannerRows([1, 2, 3, 4, 5, 6, 7, 8, 9]), [
        [1],
        [2],
        [3, 4],
        [5],
        [6],
        [7],
        [8, 9],
      ]);
    });

    test('a banner left alone where two should go takes the full width', () {
      expect(HomeServices.bannerRows([1, 2, 3]), [
        [1],
        [2],
        [3],
      ]);
    });

    test('nothing to lay out', () {
      expect(HomeServices.bannerRows(const <int>[]), isEmpty);
    });
  });
}

class _BrokenFirestore extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
}
