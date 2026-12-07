import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/on_demand_review_controller.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/deleted_account.dart';
import 'package:customer/utils/service_hours.dart';
import 'package:customer/utils/wholesale_pricing.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spec F30 section 4.8 and 5: people, stores and services whose account is
/// gone.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeFirebaseFirestore db;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    FireStoreUtils.signedInUid = () => 'u1';
  });

  test('the name saved with the line, else "Deleted account"', () {
    expect(DeletedAccount.nameOf(' Ama Koffi '), 'Ama Koffi');
    for (final String? none in [null, '', ' ', 'null']) {
      expect(DeletedAccount.nameOf(none), 'Deleted account');
    }
  });

  test('a profile the admin marked deleted reads as none', () {
    expect(DeletedAccount.isMarked({'isDeleted': true}), isTrue);
    expect(DeletedAccount.isMarked({'isDeleted': false}), isFalse);
    expect(DeletedAccount.isMarked({'firstName': 'Ama'}), isFalse);
    expect(DeletedAccount.isMarked(null), isFalse);
  });

  test('the other side of a chat: found, or no longer there', () async {
    await db.doc('users/d1').set({'id': 'd1', 'firstName': 'Ali', 'lastName': 'Ba'});
    await db.doc('providers_workers/w1').set({'id': 'w1', 'firstName': 'Wo', 'lastName': 'Ker'});
    expect((await FireStoreUtils.personOf('d1'))?.fullName(), 'Ali Ba');
    expect((await FireStoreUtils.personOf('w1', worker: true))?.fullName(), 'Wo Ker');
    expect((await FireStoreUtils.personOf('d1', worker: true))?.fullName(), 'Ali Ba');
    expect(await FireStoreUtils.personOf('gone'), isNull);
    expect(await FireStoreUtils.personOf('gone', worker: true), isNull);
    expect(await FireStoreUtils.personOf(''), isNull);
    expect(await FireStoreUtils.workerGone('gone'), isTrue);
    expect(await FireStoreUtils.workerGone('w1'), isFalse);
  });

  test('a save never brings a deleted profile back; sign-up still makes one', () async {
    expect(await FireStoreUtils.updateUser(UserModel(id: 'gone', firstName: 'Ama')), isFalse);
    expect((await db.doc('users/gone').get()).exists, isFalse);
    await db.doc('users/u1').set({'id': 'u1', 'firstName': 'Old', 'wallet_amount': 500, 'regionId': 'r1'});
    expect(await FireStoreUtils.updateUser(UserModel(id: 'u1', firstName: 'New')), isTrue);
    final u1 = (await db.doc('users/u1').get()).data()!;
    expect((u1['firstName'], u1['wallet_amount'], u1['regionId']), ('New', 500, 'r1'));
    expect(await FireStoreUtils.updateUser(UserModel(id: 'new', firstName: 'Ama'), create: true), isTrue);
    // (The fake replaces the document on a mergeFields set: the wallet's 0,
    // written first, is checked by the sign-up tests on a real merge.)
    expect((await db.doc('users/new').get()).data()?['firstName'], 'Ama');
  });

  group('a store whose owner deleted their account', () {
    VendorModel store(String id, {bool? ownerDeleted, String lat = '3.84', String lng = '11.50'}) =>
        VendorModel.fromJson({'id': id, 'latitude': lat, 'longitude': lng, 'ownerDeleted': ?ownerDeleted});

    test('is not listed', () {
      final listed = VendorModel.withUnplacedLast(
        [store('a'), store('b', ownerDeleted: true), store('c', ownerDeleted: false)],
        [store('d', lat: '', lng: ''), store('e', lat: '', lng: '', ownerDeleted: true)],
      );
      expect(listed.map((v) => v.id), ['a', 'c', 'd']);
    });

    test('is closed at any hour, and the mark is never written back', () {
      final closed = store('b', ownerDeleted: true);
      expect(Constant.statusCheckOpenORClose(vendorModel: closed), isFalse);
      expect(closed.toJson().containsKey('ownerDeleted'), isFalse);
    });

    test('a past order is not put back in the cart', () async {
      CartProductModel line() => CartProductModel(id: 'p1', name: 'Rice', price: '10', discountPrice: '0', vendorID: 'v1', quantity: 1, extrasPrice: '0');
      await db.doc('vendors/v1').set({'id': 'v1'});
      expect(await WholesalePricing.reorderLine(line(), vendor: store('v1')), isNotNull);
      await db.doc('vendors/v1').update({'ownerDeleted': true});
      expect(await WholesalePricing.reorderLine(line(), vendor: store('v1')), isNull);
    });
  });

  group('a service whose provider deleted their account', () {
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

    test('is closed at any hour', () {
      final noon = DateTime(2026, 12, 4, 12);
      bool open({bool publish = true, bool ownerDeleted = false}) =>
          ServiceHours.isOpenAt(ProviderServiceModel(days: days, startTime: '00:00', endTime: '23:59', publish: publish, ownerDeleted: ownerDeleted), noon);
      expect(open(), isTrue);
      expect(open(publish: false), isFalse);
      expect(open(ownerDeleted: true), isFalse);
    });

    test('is not opened from a link, nor booked', () async {
      await db.doc('providers_services/s1').set({'id': 's1', 'title': 'Cleaning', 'publish': true});
      expect((await FireStoreUtils.getProviderServiceById('s1'))?.title, 'Cleaning');
      await db.doc('providers_services/s1').update({'publish': false, 'ownerDeleted': true});
      expect(await FireStoreUtils.getProviderServiceById('s1'), isNull);
    });

    test("a review only changes the service's totals", () async {
      await db.doc('providers_services/s1').set({'id': 's1', 'title': 'Cleaning', 'publish': false, 'ownerDeleted': true});
      await FireStoreUtils.updateProvider(ProviderServiceModel(id: 's1', title: 'Old', reviewsCount: 3, reviewsSum: 12));
      final data = (await db.doc('providers_services/s1').get()).data()!;
      expect((data['title'], data['publish'], data['ownerDeleted'], data['reviewsCount'], data['reviewsSum']), ('Cleaning', false, true, 3, 12));
    });
  });

  group('reviewing a booking whose person is gone', () {
    OnDemandReviewController controller(String reviewFor) => OnDemandReviewController()
      ..order.value = OnProviderOrderModel(
        id: 'o1',
        authorID: 'c1',
        status: Constant.orderCompleted,
        workerId: 'w1',
        provider: ProviderServiceModel(id: 's1', title: 'Cleaning', author: 'p1', authorName: 'Pro Vider'),
      )
      ..reviewFor.value = reviewFor
      ..ratings.value = 4;

    test('the name the booking kept, else "Deleted account"', () {
      expect(controller('Provider').personName, 'Pro Vider');
      expect(controller('Worker').personName, 'Deleted account');
    });

    for (final String who in ['Provider', 'Worker']) {
      testWidgets('$who: the review is saved, no profile is made', (tester) async {
        await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
        final c = controller(who)..getReview();
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(c.isLoading.value, isFalse);
        c.submitReview();
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect((await db.collection('items_review').get()).docs, hasLength(1));
        expect((await db.collection('users').get()).docs, isEmpty);
        expect((await db.collection('providers_workers').get()).docs, isEmpty);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(const SizedBox());
      });
    }
  });
}
