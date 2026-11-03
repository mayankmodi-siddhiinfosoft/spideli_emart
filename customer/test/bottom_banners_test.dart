import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cab_home_controller.dart';
import 'package:customer/controllers/home_parcel_controller.dart';
import 'package:customer/controllers/rental_home_controller.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// The section's "bottom" banners at the foot of its home (client point 86), also
/// on the parcel, cab and rental homes: published, of that section, its region.
void main() {
  late FakeFirebaseFirestore db;

  Future<void> banner(String id, {String position = 'bottom', String section = 's1', bool published = true, List<String>? regions}) => db.collection('banner_items').doc(id).set({
    'id': id,
    'title': id,
    'photo': 'https://x/$id.jpg',
    'position': position,
    'sectionId': section,
    'is_publish': published,
    'set_order': 0,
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
}
