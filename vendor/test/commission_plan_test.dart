import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/subscription_controller.dart';
import 'package:vendor/models/admin_commission_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';

/// A section's commission plan is found by its flag (`isCommissionPlan`),
/// never by its name: the admin can rename it, as the section names (F62).
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.isSubscriptionModelApplied = false;
    // Renamed in the admin panel: it was found only as "Commission Base Plan".
    await db.collection(CollectionName.subscriptionPlans).doc('c1').set({'id': 'c1', 'name': 'Forfait commission', 'isCommissionPlan': true, 'sectionId': 's1', 'isEnable': true, 'type': 'free', 'price': '0'});
  });

  tearDown(() => Constant.isSubscriptionModelApplied = false);

  Future<SubscriptionController> offered({required bool commission}) async {
    final SubscriptionController controller = SubscriptionController();
    controller.selectedSectionModel.value = SectionModel(id: 's1', adminCommision: AdminCommission(isEnabled: commission));
    await controller.getSubscriptionPlanList();
    return controller;
  }

  test('a renamed commission plan is still offered, and chosen', () async {
    final SubscriptionController controller = await offered(commission: true);
    expect(controller.subscriptionPlanList.map((p) => p.id).toList(), ['c1']);
    expect(controller.selectedSubscriptionPlan.value.id, 'c1');
  });

  test('no commission on the section: no commission plan, and no error with no plan at all', () async {
    final SubscriptionController controller = await offered(commission: false);
    expect(controller.subscriptionPlanList, isEmpty);
    expect(controller.selectedSubscriptionPlan.value.id, isNull);
  });
}
