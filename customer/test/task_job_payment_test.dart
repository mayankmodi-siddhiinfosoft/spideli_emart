import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/task_job_service.dart';
import 'package:customer/utils/product_service_commission.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a customer's payment on a task job writes (client point 88), and that a
/// new booking records the commission's rule while a later save leaves it alone
/// (point 87).
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> booking({String mode = TaskJob.payPerTask, Map<String, dynamic> extra = const {}}) => {
    'id': 'b1',
    'status': 'Order Ongoing',
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 1,
    'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1'},
    'payment_method': '',
    'paymentStatus': true,
    TaskJob.hasTasks: true,
    TaskJob.taskPayment: mode,
    TaskJob.tasksTotal: 300.0,
    TaskJob.tasksCount: 2,
    TaskJob.tasksDone: 2,
    TaskJob.tasksPaid: 0.0,
    ...extra,
  };

  const BookingTask first = BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done);
  const BookingTask second = BookingTask(id: 'b', title: 'Doors', price: 200, status: BookingTask.done);

  Future<Map<String, dynamic>> stored() async => (await db.collection('provider_orders').doc('b1').get()).data()!;

  Future<Map<String, dynamic>> storedTask(String id) async => (await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc(id).get()).data()!;

  Future<void> seed(Map<String, dynamic> data) async {
    final ref = db.collection('provider_orders').doc('b1');
    await ref.set(data);
    await ref.collection(TaskJob.tasks).doc('a').set(first.toJson());
    await ref.collection(TaskJob.tasks).doc('b').set(second.toJson());
  }

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
  });

  test('every task paid is marked, and tasksPaid goes up by their price', () async {
    await seed(booking());
    await FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a', 'b'], method: 'stripe'));
    expect((await storedTask('a'))['paid'], isTrue);
    expect((await storedTask('a'))['paidAt'], isA<Timestamp>());
    expect((await storedTask('a'))['paidMethod'], 'stripe');
    expect((await storedTask('b'))['paid'], isTrue);
    expect((await stored())[TaskJob.tasksPaid], 300);
    expect(TaskJob.leftToPay(await stored()), 0);
    expect((await stored())['paymentStatus'], isTrue, reason: 'the service is paid as it always is');
    expect((await stored())['payment_method'], '', reason: 'the service\'s own method is left alone');
  });

  test('one task now, the other later: it adds up', () async {
    await seed(booking());
    await FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a'], method: 'cod'));
    expect((await stored())[TaskJob.tasksPaid], 100);
    expect((await storedTask('a'))['paidMethod'], 'cod');
    expect((await storedTask('b'))['paid'], isFalse);
    expect(TaskJob.leftToPay(await stored()), 200);
    await FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['b'], method: 'wallet'));
    expect((await stored())[TaskJob.tasksPaid], 300);
  });

  test('a task already paid is skipped: paying twice counts once', () async {
    await seed(booking());
    await FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a'], method: 'stripe'));
    await FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a', 'b'], method: 'stripe'));
    expect((await stored())[TaskJob.tasksPaid], 300);
  });

  test('a wallet payment refuses a task already paid: nothing moves', () async {
    await seed(booking());
    await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').update({'paid': true});
    await expectLater(FireStoreUtils.commitOrderWrites(TaskJobService.paymentWrites(bookingId: 'b1', taskIds: ['a', 'b'], method: 'wallet', refuseIfPaid: true)), throwsA(anything));
    expect((await stored())[TaskJob.tasksPaid], 0);
    expect((await storedTask('b'))['paid'], isFalse);
  });

  test('the amount is read afresh: what can be paid now, by the rule', () async {
    await seed(booking());
    expect(TaskJob.priceOf(await TaskJobService.payableNow('b1')), 300);
    await db.collection('provider_orders').doc('b1').update({TaskJob.taskPayment: TaskJob.payAtEnd});
    await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('b').update({'status': BookingTask.pending});
    expect(await TaskJobService.payableNow('b1'), isEmpty, reason: 'at the end: not until all are done');
  });

  test('the wallet row says what it paid', () {
    expect(TaskJob.debitedNote, 'Booking tasks debited');
  });

  group('what cancelling gives back', () {
    OnProviderOrderModel placed({String unit = 'Hourly', String method = '', bool? paid = true, Map<String, dynamic> extra = const {}}) => OnProviderOrderModel.fromJson({
      'id': 'b1',
      'status': 'Order Placed',
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
      'quantity': 1,
      'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': unit, 'author': 'p1'},
      'payment_method': method,
      'paymentStatus': paid,
      ...extra,
    });

    test('an hourly booking not yet paid: nothing, it was never paid', () {
      expect(placed().refundOnCancel(110), 0);
    });

    test('a fixed-price booking paid by wallet or a gateway: the bill', () {
      expect(placed(unit: 'Fixed', method: 'wallet').refundOnCancel(110), 110);
      expect(placed(unit: 'Fixed', method: 'stripe').refundOnCancel(110), 110);
    });

    test('cash is paid at the end: nothing', () {
      expect(placed(unit: 'Fixed', method: 'cod', paid: false).refundOnCancel(110), 0);
      expect(placed(unit: 'Fixed', method: 'COD', paid: false).refundOnCancel(110), 0);
    });

    test('a method but not paid: nothing', () {
      expect(placed(unit: 'Fixed', method: 'stripe', paid: false).refundOnCancel(110), 0);
    });

    test('an older paid booking with no payment status keeps its refund', () {
      expect(placed(unit: 'Fixed', method: 'wallet', paid: null).refundOnCancel(110), 110);
    });

    test('an hourly booking paid after its clock stopped: the bill', () {
      expect(placed(method: 'wallet').refundOnCancel(110), 110);
    });
  });

  group('the booking model', () {
    test('a new booking records the commission\'s rule; a later save leaves it alone', () {
      final OnProviderOrderModel order = OnProviderOrderModel(productServiceCommissionFields: ProductServiceCommission.orderFields(const ProductServiceCommission(ProductServiceCommission.fixed, 5)));
      expect(order.toJson()[ProductServiceCommission.typeField], 'fixed');
      expect(order.toJson()[ProductServiceCommission.valueField], 5);
      expect(order.toJson().keys, isNot(contains(ProductServiceCommission.amountField)), reason: 'above 0 it would read as already taken');
      expect(order.toJsonWithoutCharges()[ProductServiceCommission.valueField], 5, reason: 'a booking being created');
      final OnProviderOrderModel loaded = OnProviderOrderModel.fromJson(booking(extra: const {'productServiceCommission': 5.0, 'productServiceCommissionValue': 5.0}));
      expect(loaded.toJson().keys, isNot(contains(ProductServiceCommission.amountField)));
      expect(loaded.toJson().keys, isNot(contains(ProductServiceCommission.valueField)));
      expect(loaded.toJsonWithoutCharges().keys, isNot(contains(TaskJob.tasksTotal)));
    });

    test('a booking of a service with tasks is a task job from the start', () {
      final OnProviderOrderModel withTasks = OnProviderOrderModel.fromJson({
        'id': 'b1',
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
        'provider': {'title': 'Painting', 'price': '100', 'priceUnit': 'Fixed', 'tasksEnabled': true},
      });
      expect(withTasks.toJson()[TaskJob.hasTasks], isTrue);
      expect(withTasks.provider.toJson()[TaskJob.tasksEnabled], isTrue);
      final OnProviderOrderModel without = OnProviderOrderModel.fromJson(booking(extra: const {TaskJob.hasTasks: false, 'quantity': 2}));
      expect(without.toJson().keys, isNot(contains(TaskJob.hasTasks)));
    });

    test('its price stays the service\'s; the tasks are added to it, apart', () {
      final OnProviderOrderModel job = OnProviderOrderModel.fromJson(booking());
      expect(job.jobPrice, 100);
      expect(job.tasksTotal, 300);
      expect(job.tasksPaid, 0);
    });
  });
}
