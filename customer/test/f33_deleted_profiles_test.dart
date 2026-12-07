import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/on_demand_order_details_controller.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/account_status.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A Firestore whose reads fail, as offline.
class _Failing extends Fake implements FirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
}

/// Spideli F33: a profile the admin marked deleted (`users.isDeleted`) is a
/// deleted account wherever the app already read it; a failed read is never
/// "Deleted account".
void main() {
  late FakeFirebaseFirestore db;

  setUp(() {
    Get.testMode = true;
    Get.addTranslations({'en_US': enUS});
    Get.locale = const Locale('en', 'US');
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    AccountMarks.reset();
  });

  tearDown(() {
    AccountStatus.reset();
    AccountMarks.reset();
  });

  group('UserModel.isDeleted', () {
    test('read from the profile, never written back', () {
      final UserModel marked = UserModel.fromJson({'id': 'u1', 'isDeleted': true});
      expect(marked.isDeleted, isTrue);
      expect(marked.toJson().containsKey('isDeleted'), isFalse);
      expect(UserModel.fromJson({'id': 'u2'}).isDeleted, isFalse);
      expect(UserModel.fromJson({'id': 'u3', 'isDeleted': 'true'}).isDeleted, isFalse, reason: 'only a real true');
    });
  });

  group('ChatVerified.mark with a receiver already read', () {
    test('marked deleted: black, without another read', () async {
      final UserModel receiver = UserModel.fromJson({'id': 'd1', 'isDeleted': true, 'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'd1', receiver: receiver), AccountMark.deleted);
      expect(await ChatVerified.mark(chatType: Constant.userRoleProvider, receivedId: 'd1', receiver: receiver), AccountMark.deleted);
      expect(await ChatVerified.mark(chatType: Constant.userRoleWorker, receivedId: 'd1', receiver: receiver), AccountMark.deleted);
    });

    test('not marked: its own flag', () async {
      final UserModel receiver = UserModel.fromJson({'id': 'd1', 'isDocumentVerify': true});
      expect(await ChatVerified.mark(chatType: Constant.userRoleDriver, receivedId: 'd1', receiver: receiver), AccountMark.verified);
    });
  });

  group('On-demand booking details: the provider', () {
    OnDemandOrderDetailsController controller({String kept = 'Awa Services'}) {
      final OnDemandOrderDetailsController c = OnDemandOrderDetailsController();
      c.onProviderOrder.value = OnProviderOrderModel(id: 'b1', provider: ProviderServiceModel(author: 'p1', authorName: kept));
      return c;
    }

    test('a profile there: its name, green or grey', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'firstName': 'Awa', 'lastName': 'Diop', 'isDocumentVerify': false});
      final c = controller();
      await c.readProvider('p1');
      expect(c.providerGone.value, isFalse);
      expect(c.providerName.trim(), 'Awa Diop');
      expect(await c.providerMark, AccountMark.unverified);
    });

    test('a profile marked deleted: gone, the kept name, black', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'firstName': 'Awa', 'isDeleted': true, 'isDocumentVerify': true});
      final c = controller();
      await c.readProvider('p1');
      expect(c.providerUser.value, isNull, reason: 'its phone and chat are not offered');
      expect(c.providerGone.value, isTrue);
      expect(c.providerName, 'Awa Services');
      expect(await c.providerMark, AccountMark.deleted);
    });

    test('no profile and no kept name: "Deleted account", black', () async {
      final c = controller(kept: '');
      await c.readProvider('p1');
      expect(c.providerGone.value, isTrue);
      expect(c.providerName, 'Deleted account');
      expect(await c.providerMark, AccountMark.deleted);
    });

    test('a failed read: unknown, never "Deleted account", no badge', () async {
      FireStoreUtils.fireStore = _Failing();
      AccountStatus.db = () => _Failing();
      final c = controller(kept: '');
      await c.readProvider('p1');
      expect(c.providerGone.value, isFalse);
      expect(c.providerName, isNot('Deleted account'));
      expect(await c.providerMark, AccountMark.none);
    });

    test('a profile read, then the server says deleted: black wins', () async {
      await db.collection('users').doc('p1').set({'id': 'p1', 'firstName': 'Awa', 'isDocumentVerify': true});
      final c = controller();
      await c.readProvider('p1');
      await db.collection('users').doc('p1').update({'isDeleted': true});
      expect(await c.providerMark, AccountMark.deleted);
    });
  });
}
