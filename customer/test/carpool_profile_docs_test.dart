import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/carpool/carpool_profile_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The carpool profile's header counts carpool's own documents only
/// (COMMODITIES-DESIGN D10): `documents_verify/{uid}` also holds the
/// Commodities documents (and the other apps'), and a refused or sent
/// Commodities document must not change what the carpool header says.
void main() {
  const CpDocUpload carpoolSent = CpDocUpload(documentId: 'licence', frontImage: 'https://x/l.jpg', status: 'uploaded');
  const CpDocUpload carpoolRefused = CpDocUpload(documentId: 'licence', frontImage: 'https://x/l.jpg', status: 'rejected');
  const CpDocUpload comRefused = CpDocUpload(documentId: 'trade_reg', frontImage: 'https://x/t.jpg', status: 'rejected');
  const CpDocUpload comSent = CpDocUpload(documentId: 'trade_reg', frontImage: 'https://x/t.jpg', status: 'uploaded');
  const List<String> carpool = ['licence'];

  group('cpProfileDocsState', () {
    test('a refused Commodities document does not say a carpool one was refused', () {
      expect(cpProfileDocsState(false, {'licence': carpoolSent, 'trade_reg': comRefused}, carpool), ("Waiting for Spideli's review", DsTone.warning));
      expect(cpProfileDocsState(false, {'licence': carpoolRefused, 'trade_reg': comSent}, carpool), ("A document was refused", DsTone.danger));
    });

    test('a sent Commodities document does not say carpool\'s were sent', () {
      expect(cpProfileDocsState(false, {'trade_reg': comSent}, carpool), ("Documents not sent", DsTone.neutral));
      expect(cpProfileDocsState(false, {'licence': carpoolSent}, carpool), ("Waiting for Spideli's review", DsTone.warning));
    });

    test('approved and never sent as before; until the uploads and the types are read: waiting', () {
      expect(cpProfileDocsState(true, {'trade_reg': comRefused}, carpool), ("Documents approved", DsTone.success));
      expect(cpProfileDocsState(null, {'licence': carpoolSent}, carpool), ("Documents not sent", DsTone.neutral));
      expect(cpProfileDocsState(false, null, carpool), ("Waiting for Spideli's review", DsTone.warning));
      expect(cpProfileDocsState(false, {'licence': carpoolRefused}, null), ("Waiting for Spideli's review", DsTone.warning));
      for (final String key in ["Documents approved", "A document was refused", "Documents not sent", "Waiting for Spideli's review"]) {
        expect(enUS[key], key);
      }
    });
  });

  group('the profile screen', () {
    late FakeFirebaseFirestore db;
    UserModel? userBefore;

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      CarpoolService.uidSource = () => 'alice';
      CarpoolService.clearCaches();
      NetworkMonitor.probe = () async => true;
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
      userBefore = Constant.userModel;
      Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
      await db.doc('users/alice').set({'firstName': 'Alice', 'carpoolDocumentVerify': false, 'commoditiesDocumentVerify': false});
      await db.doc('documents/licence').set({'type': 'carpool', 'enable': true, 'title': 'Driving licence', 'frontSide': true, 'backSide': false});
      await db.doc('documents/trade_reg').set({'type': 'commodities', 'enable': true, 'title': 'Trade register', 'frontSide': true, 'backSide': false});
    });

    tearDown(() {
      Constant.userModel = userBefore;
    });

    Future<String> header(WidgetTester tester, List<Map<String, dynamic>> docs) async {
      await tester.runAsync(() => db.doc('documents_verify/alice').set({'id': 'alice', 'type': 'customer', 'documents': docs}));
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: const CarpoolProfileScreen(sectionId: 'sec_cp'),
      ));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return tester.widget<DsBadge>(find.byKey(const Key('cp_profile_state'))).label;
    }

    testWidgets('a refused Commodities document leaves carpool\'s header waiting for the review', (tester) async {
      expect(
        await header(tester, [
          {'documentId': 'licence', 'frontImage': 'https://x/l.jpg', 'status': 'uploaded'},
          {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'rejected', 'rejectReason': 'Blurred'},
        ]),
        "Waiting for Spideli's review",
      );
      expect(find.byKey(const Key('cp_doc_trade_reg')), findsNothing, reason: 'carpool lists its own documents only');
      expect(find.text('Waiting for review'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('only a Commodities document sent: carpool\'s are not sent', (tester) async {
      expect(
        await header(tester, [
          {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'uploaded'},
        ]),
        "Documents not sent",
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refused carpool document still says so', (tester) async {
      expect(
        await header(tester, [
          {'documentId': 'licence', 'frontImage': 'https://x/l.jpg', 'status': 'rejected', 'rejectReason': 'Expired'},
          {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'uploaded'},
        ]),
        "A document was refused",
      );
      expect(tester.takeException(), isNull);
    });
  });
}
