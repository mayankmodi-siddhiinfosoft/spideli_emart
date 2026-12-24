import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/order_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// A delivery order's referral (17 Dec 2026): the referrer of a food,
/// grocery or e-commerce customer got a 0 row, because the Driver paid
/// `Constant.referralAmount`, which is never read ("0.0"). It now pays the
/// order's section amount, like a ride, parcel or rental, and only once.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    await db.collection('sections').doc('food').set({'id': 'food', 'name': 'Food', 'referralAmount': '500'});
    await db.collection('sections').doc('grocery').set({'id': 'grocery', 'name': 'Grocery', 'referralAmount': ''});
    await db.collection('referral').doc('c1').set({'id': 'c1', 'referralCode': '123456', 'referralBy': 'r1'});
    await db.collection('users').doc('r1').set({'id': 'r1', 'wallet_amount': 100});
  });

  OrderModel order(String id, String section) => OrderModel.fromJson({'id': id, 'authorID': 'c1', 'section_id': section});

  Future<num> balance() async => (await db.collection('users').doc('r1').get()).data()!['wallet_amount'] as num;

  test('the referrer gets the section\'s amount, in one row with the order\'s note', () async {
    await FireStoreUtils.updateReferralAmount(order('o1', 'food'));

    expect(await balance(), 600);
    final row = (await db.collection('wallet').doc('referral_o1').get()).data()!;
    expect(row['amount'], 500);
    expect(row['user_id'], 'r1');
    expect(row['isTopUp'], true);
    expect(row['note'], 'You referral user has complete his this order #o1');
  });

  test('a retried completion does not pay again', () async {
    await FireStoreUtils.updateReferralAmount(order('o1', 'food'));
    await FireStoreUtils.updateReferralAmount(order('o1', 'food'));
    expect(await balance(), 600);
  });

  test('a row an earlier version wrote (0) is not paid again', () async {
    await db.collection('wallet').doc('referral_o2').set({'id': 'referral_o2', 'amount': 0.0, 'user_id': 'r1'});
    await FireStoreUtils.updateReferralAmount(order('o2', 'food'));
    expect(await balance(), 100);
  });

  test('a section with no amount writes nothing (no 0 row)', () async {
    await FireStoreUtils.updateReferralAmount(order('o3', 'grocery'));
    expect(await balance(), 100);
    expect((await db.collection('wallet').doc('referral_o3').get()).exists, isFalse);
  });

  test('no referrer, or a referrer whose account is gone: nothing', () async {
    await db.collection('referral').doc('c1').set({'id': 'c1', 'referralCode': '123456', 'referralBy': ''});
    await FireStoreUtils.updateReferralAmount(order('o4', 'food'));
    await db.collection('referral').doc('c1').set({'id': 'c1', 'referralCode': '123456', 'referralBy': 'gone'});
    await FireStoreUtils.updateReferralAmount(order('o5', 'food'));
    expect((await db.collection('wallet').get()).docs, isEmpty);
  });

  // 21 Dec 2026: the row carried the order of the friend who used the code
  // (deliveries from 17 Dec, rides, parcels and rentals from 13 Oct), and the
  // referrer's Customer app opened that order from the wallet line.
  test('no row carries the order id: the order is the friend\'s, not the referrer\'s', () async {
    await FireStoreUtils.updateReferralAmount(order('o1', 'food'));
    await FireStoreUtils.updateReferralAmountCabService(CabOrderModel(id: 'r1', authorID: 'c1', sectionId: 'food'));
    await FireStoreUtils.updateParcelReferralAmount(ParcelOrderModel(id: 'p1', authorID: 'c1', sectionId: 'food'));
    await FireStoreUtils.updateRentalReferralAmount(RentalOrderModel(id: 'b1', authorID: 'c1', sectionId: 'food'));

    final rows = (await db.collection('wallet').get()).docs;
    expect(rows.map((r) => r.id), unorderedEquals(['referral_o1', 'referral_cab_r1', 'referral_parcel_p1', 'referral_rental_b1']));
    for (final r in rows) {
      expect(r.data()['order_id'] ?? '', isEmpty, reason: r.id);
      expect(r.data()['user_id'], 'r1', reason: r.id);
    }
    expect(await balance(), 2100);
  });

  test('a failed delivery referral is logged, not thrown: nothing retries it', () async {
    // A referral document that cannot be read (referralBy is not text).
    await db.collection('referral').doc('c1').set({'id': 'c1', 'referralCode': '123456', 'referralBy': 42});
    await expectLater(FireStoreUtils.updateReferralAmount(order('o6', 'food')), completes);
    expect((await db.collection('wallet').get()).docs, isEmpty);
    expect(await balance(), 100);
  });
}
