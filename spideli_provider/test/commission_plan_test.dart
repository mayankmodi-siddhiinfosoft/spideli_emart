import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/subscription_controller.dart';
import 'package:spideliprovider/model/admin_commission_model.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/services/firebase_helper.dart';

/// A section's commission plan is found by its flag (`isCommissionPlan`),
/// never by its name: the admin can rename it, as the section names (F62).
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    isSubscriptionModelApplied = false;
    await db.collection(subscriptionPlans).doc('c1').set({'id': 'c1', 'name': 'Forfait commission', 'isCommissionPlan': true, 'sectionId': 's1', 'isEnable': true, 'type': 'free'});
  });

  Future<List<String?>> offered({required bool commission}) async {
    final SubscriptionController controller = SubscriptionController();
    controller.selectedSectionModeldata.value = SectionModel(id: 's1', adminCommision: AdminCommissionModel(enable: commission));
    await controller.getSubscriptionPlanList();
    return controller.subscriptionPlanList.map((p) => p.id).toList();
  }

  test('a renamed commission plan is still offered', () async {
    expect(await offered(commission: true), ['c1']);
  });

  test('no commission on the section: no commission plan', () async {
    expect(await offered(commission: false), isEmpty);
  });
}
