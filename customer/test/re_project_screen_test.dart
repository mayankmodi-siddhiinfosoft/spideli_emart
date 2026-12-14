import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/real_estate/re_projects_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/re_projects_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// RE6 3.2 in the Customer app: a project's page opens with the list's copy,
/// then follows the project live. When the live copy adds something above
/// the units (here "This is your own project."), the units stay shown: they
/// showed "Loading" for good on the AVD (11 Dec 2026), the units' list being
/// built anew while the old one still listened.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 11, 10);

  Map<String, dynamic> project({required String ownerId, String description = ''}) => {
        'title': 'Villa Makepe Duplex',
        'city': 'Douala',
        'agencyId': '',
        'ownerId': ownerId,
        'ownerStatus': ReOwnerStatus.accepted,
        'hidden': null,
        'sectionId': 'sec',
        'regionId': 'dla',
        'currency': 'XAF',
        'status': ReProjectStatus.active,
        'progress': 20,
        'description': description,
        'createdAt': Timestamp.fromDate(now),
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ReProjectsService.uidSource = () => 'me';
    ReProjectsService.now = () => now;
    EasyLoading.instance.animationDuration = Duration.zero;
    for (final (String id, String title, int price) in [('u1', 'Duplex left', 38000000), ('u2', 'Duplex right', 38500000)]) {
      await db.collection(ReCollections.presaleUnits).doc(id).set(
          {'projectId': 'p1', 'sectionId': 'sec', 'title': title, 'price': price, 'currency': 'XAF', 'status': ReUnitStatus.available, 'typeId': 'house'});
    }
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {required Map<String, dynamic> live, required Map<String, dynamic> listed}) async {
    await db.collection(ReCollections.projects).doc('p1').set(live);
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      builder: EasyLoading.init(),
      home: ReProjectScreen(projectId: 'p1', initial: ReProject.fromJson(listed, id: 'p1')),
    ));
    await frames(tester);
  }

  testWidgets('the live copy says it is the customer\'s own project: the units stay shown, without Reserve', (tester) async {
    await open(tester, live: project(ownerId: 'me'), listed: project(ownerId: 'paul'));
    expect(find.text('This is your own project.'), findsOneWidget);
    expect(find.text('Duplex left'), findsOneWidget);
    expect(find.text('Duplex right'), findsOneWidget);
    expect(find.byKey(const Key('re_unit_reserve_u1')), findsNothing);
  });

  testWidgets('a description added since the list loaded: the units stay shown, with Reserve', (tester) async {
    await open(tester, live: project(ownerId: 'paul', description: 'Flats and duplexes sold before completion.'), listed: project(ownerId: 'paul'));
    expect(find.text('Flats and duplexes sold before completion.'), findsOneWidget);
    expect(find.text('Duplex left'), findsOneWidget);
    expect(find.byKey(const Key('re_unit_reserve_u1')), findsOneWidget);
  });
}
