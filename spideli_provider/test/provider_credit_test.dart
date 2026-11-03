import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';

/// The provider's credit, with the Admin Product & Service Commission (point 87)
/// and task jobs (point 88): one transaction, once per booking.
void main() {
  late FakeFirebaseFirestore db;

  const Map<String, dynamic> vat = {'enable': true, 'type': 'percent', 'tax': '10', 'title': 'VAT'};
  const Map<String, dynamic> fivePercent = {'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0};

  Map<String, dynamic> booking({String method = 'wallet', String unit = 'Fixed', Map<String, dynamic> extra = fivePercent}) => {
    'id': 'b1',
    'sectionId': 's1',
    'status': 'Order Accepted',
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 1,
    'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': unit, 'author': 'p1'},
    'discount': '0',
    'discountLabel': '',
    'discountType': '',
    'payment_method': method,
    'paymentStatus': true,
    'adminCommission': '10',
    'adminCommissionType': 'percentage',
    'taxSetting': [vat],
    ...extra,
  };

  Future<OnProviderOrderModel> seed(Map<String, dynamic> data) async {
    await db.collection('provider_orders').doc('b1').set(data);
    return OnProviderOrderModel.fromJson(data);
  }

  Future<num> balance() async => (await db.collection('users').doc('p1').get()).data()!['wallet_amount'] as num;

  Future<List<Map<String, dynamic>>> rows() async => (await db.collection('wallet').where('order_id', isEqualTo: 'b1').get()).docs.map((d) => d.data()).toList();

  Map<String, dynamic>? rowWithNote(List<Map<String, dynamic>> all, String note) {
    final matches = all.where((r) => r['note'] == note);
    return matches.isEmpty ? null : matches.first;
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    await db.collection('users').doc('p1').set({'id': 'p1', 'wallet_amount': 1000});
  });

  group('an ordinary booking', () {
    test('credited with both commissions and their rows, in one go', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      expect(await balance(), closeTo(1000 + 110 - 10 - 5, 0.001));
      final all = await rows();
      expect(all, hasLength(3));
      expect(rowWithNote(all, 'Booking Amount')!['amount'], 110);
      expect(rowWithNote(all, 'Booking Amount')!['isTopUp'], isTrue);
      expect(rowWithNote(all, 'Admin commission Deducted')!['amount'], 10);
      final commission = (await db.collection('wallet').doc('pscommission_b1').get()).data()!;
      expect(commission['amount'], 5);
      expect(commission['isTopUp'], isFalse);
      expect(commission['transactionUser'], 'provider');
      expect(commission['serviceType'], 'ondemand-service');
      expect(commission['note'], ProductServiceCommission.deductedNote);
      final stored = (await db.collection('provider_orders').doc('b1').get()).data()!;
      expect(stored['providerCredited'], isTrue);
      expect(stored['productServiceCommission'], 5);
    });

    test('a second call pays nothing', () async {
      final order = await seed(booking());
      await FireStoreUtils.providerWalletSet(order, true);
      final after = await balance();
      await FireStoreUtils.providerWalletSet(order, true);
      expect(await balance(), after);
      expect(await rows(), hasLength(3));
    });

    test('not sent: nothing happens (an hourly booking at Accept)', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking(unit: 'Hourly')), false);
      expect(await balance(), 1000);
      expect(await rows(), isEmpty);
    });

    test('cash: no credit, the commissions are still taken', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking(method: 'cod')), true);
      expect(await balance(), closeTo(1000 - 10 - 5, 0.001));
      expect(rowWithNote(await rows(), 'Booking Amount'), isNull);
    });

    test('a booking that records no rule is not charged, whatever is set now', () async {
      await db.collection('users').doc('p1').set({'productServiceCommission': {'enable': true, 'type': 'percentage', 'commission': 20}}, SetOptions(merge: true));
      await db.collection('settings').doc('AdminProductServiceCommission').set({'isEnabled': true});
      await FireStoreUtils.providerWalletSet(await seed(booking(extra: const {})), true);
      expect(await balance(), closeTo(1000 + 110 - 10, 0.001));
      expect((await db.collection('wallet').doc('pscommission_b1').get()).exists, isFalse);
      expect((await db.collection('provider_orders').doc('b1').get()).data()!.containsKey('productServiceCommission'), isFalse);
    });

    test('a rule of none: null and 0, nothing moves', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking(extra: const {'productServiceCommissionType': null, 'productServiceCommissionValue': 0.0})), true);
      expect(await balance(), closeTo(1000 + 110 - 10, 0.001));
    });

    test('above 0 on the booking, a panel took it: it is not taken again', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking(extra: const {...fivePercent, 'productServiceCommission': 5.0})), true);
      expect(await balance(), closeTo(1000 + 110 - 10, 0.001));
      expect((await db.collection('wallet').doc('pscommission_b1').get()).exists, isFalse);
    });

    test('a fixed amount is for each service ordered, and never more than the base', () async {
      final data = booking(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0})..['quantity'] = 3;
      await FireStoreUtils.providerWalletSet(await seed(data), true);
      expect((await db.collection('provider_orders').doc('b1').get()).data()!['productServiceCommission'], 45);
      await db.collection('provider_orders').doc('b1').delete();
      await db.collection('wallet').doc('pscommission_b1').delete();
      await FireStoreUtils.providerWalletSet(await seed(booking(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 150.0})), true);
      expect((await db.collection('provider_orders').doc('b1').get()).data()!['productServiceCommission'], 100);
    });

    test('a fixed amount on an hourly booking is once, whatever its hours', () async {
      final data = booking(unit: 'Hourly', extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0})..['quantity'] = 3;
      await FireStoreUtils.creditCompletedBooking(await seed(data));
      expect((await db.collection('provider_orders').doc('b1').get()).data()!['productServiceCommission'], 15);
    });

    test('the commission on an hourly booking follows the final price', () async {
      final data = booking(unit: 'Hourly')..['quantity'] = 3;
      await FireStoreUtils.creditCompletedBooking(await seed(data));
      expect(await balance(), closeTo(1000 + 330 - 30 - 15, 0.001));
    });

    test('a balance stored as text reads as its number', () async {
      await db.collection('users').doc('p1').set({'wallet_amount': '1000.00'}, SetOptions(merge: true));
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      expect(await balance(), closeTo(1095, 0.001));
    });

    test('a completed fixed-price booking is not credited again', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking()));
      expect(await balance(), 1000);
    });
  });

  group('extra charges on a fixed-price booking', () {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 2));
    Map<String, dynamic> charge(num amount, {bool paid = true}) => {'amount': amount, 'description': 'Cable', 'addedAt': at, 'paid': paid};

    test('credited at Accept, the charges paid during the job reach the provider at completion, once', () async {
      final data = booking();
      final order = await seed(data);
      await FireStoreUtils.providerWalletSet(order, true);
      expect(await balance(), closeTo(1095, 0.001));
      await db.collection('provider_orders').doc('b1').update({
        'extraChargesList': [charge(40), charge(60)],
        'extraPaymentStatus': true,
      });
      final completed = OnProviderOrderModel.fromJson((await db.collection('provider_orders').doc('b1').get()).data()!);
      await FireStoreUtils.creditCompletedBooking(completed);
      expect(await balance(), closeTo(1095 + 100, 0.001), reason: 'no commission on extra charges');
      await FireStoreUtils.creditCompletedBooking(completed);
      expect(await balance(), closeTo(1195, 0.001), reason: 'once');
      expect(rowWithNote(await rows(), 'Booking Extra charges')!['amount'], 100);
      expect(rowWithNote(await rows(), 'Booking Extra charges')!['isTopUp'], isTrue);
    });

    test('none: nothing moves', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking(extra: {...fivePercent, 'providerCredited': true})));
      expect(await balance(), 1000);
      expect(await rows(), isEmpty);
    });

    test('a charge not paid is not credited', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking(extra: {...fivePercent, 'providerCredited': true, 'extraChargesList': [charge(40), charge(60, paid: false)]})));
      expect(await balance(), 1040);
    });

    test('cash: the provider already holds it', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking(method: 'cod', extra: {...fivePercent, 'providerCredited': true, 'extraChargesList': [charge(40)]})));
      expect(await balance(), 1000);
    });

    test('an older booking with its one charge', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking(extra: {...fivePercent, 'providerCredited': true, 'extraCharges': '25', 'extraChargesDescription': 'Cable', 'extraPaymentStatus': true})));
      expect(await balance(), 1025);
    });

    test('charges already in the credit at Accept are not paid again', () async {
      final order = await seed(booking(extra: {...fivePercent, 'extraChargesList': [charge(40)]}));
      await FireStoreUtils.providerWalletSet(order, true);
      expect(await balance(), closeTo(1000 + 110 + 40 - 10 - 5, 0.001));
      final completed = OnProviderOrderModel.fromJson((await db.collection('provider_orders').doc('b1').get()).data()!);
      await FireStoreUtils.creditCompletedBooking(completed);
      expect(await balance(), closeTo(1135, 0.001));
    });

    test('an hourly booking is credited its charges once, with the booking', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking(unit: 'Hourly', extra: {...fivePercent, 'extraChargesList': [charge(40)]})));
      expect(await balance(), closeTo(1000 + 110 + 40 - 10 - 5, 0.001));
    });
  });

  group('a customer cancels after Accept', () {
    final Timestamp after = Timestamp.fromDate(DateTime.utc(2026, 11, 3, 9));
    Map<String, dynamic> cancelled = const {};

    Future<void> cancel({String by = 'customer', Timestamp? at}) async {
      await db.collection('provider_orders').doc('b1').update({'status': 'Order Cancelled', 'cancelledBy': by, 'cancelledAt': at ?? after});
      cancelled = (await db.collection('provider_orders').doc('b1').get()).data()!;
    }

    test('the provider gives back the credit and gets both commissions back, once', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      expect(await balance(), closeTo(1095, 0.001));
      await cancel();
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1000, 0.001));
      expect(cancelled.containsKey('providerCreditReversed'), isFalse);
      expect((await db.collection('provider_orders').doc('b1').get()).data()!['providerCreditReversed'], isTrue);
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1000, 0.001), reason: 'once');
      final all = await rows();
      expect(rowWithNote(all, 'Booking Amount Refund')!['amount'], 110);
      expect(rowWithNote(all, 'Booking Amount Refund')!['isTopUp'], isFalse);
      expect(rowWithNote(all, 'Admin commission refund')!['amount'], 10);
      expect(rowWithNote(all, 'Admin commission refund')!['isTopUp'], isTrue);
      final commission = (await db.collection('wallet').doc('pscommission_reversal_b1').get()).data()!;
      expect(commission['amount'], 5);
      expect(commission['isTopUp'], isTrue);
      expect(commission['note'], ProductServiceCommission.refundNote);
    });

    test('cash: there was no credit, so only the commissions come back', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking(method: 'cod')), true);
      expect(await balance(), closeTo(985, 0.001));
      await cancel();
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1000, 0.001));
    });

    test('rows that moved nothing (older customer builds) do not count', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await db.collection('wallet').doc('phantom1').set({'order_id': 'b1', 'user_id': 'p1', 'transactionUser': 'provider', 'payment_method': 'wallet', 'isTopUp': false, 'amount': 115, 'note': 'Booking Amount Refund'});
      await db.collection('wallet').doc('phantom2').set({'order_id': 'b1', 'user_id': 'p1', 'transactionUser': 'provider', 'payment_method': 'wallet', 'isTopUp': true, 'amount': 11.5, 'note': 'Admin commission refund'});
      await cancel();
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1000, 0.001));
    });

    test('never credited (an hourly booking, or cancelled before Accept): nothing', () async {
      await seed(booking(unit: 'Hourly'));
      await cancel();
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), 1000);
      expect(await rows(), isEmpty);
    });

    test('a cancellation before the reversal existed stays as it is', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await cancel(at: Timestamp.fromDate(DateTime.utc(2026, 11, 2, 23)));
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1095, 0.001));
    });

    test("an admin's cancellation is the panel's to settle", () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await cancel(by: 'admin');
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1095, 0.001));
    });

    test('a booking that is not cancelled, or that a panel already settled, is left alone', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1095, 0.001));
      await cancel();
      await db.collection('provider_orders').doc('b1').update({'providerCreditReversed': true});
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1095, 0.001));
    });

    test('another provider\'s booking is not touched', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await cancel();
      await db.collection('users').doc('p2').set({'id': 'p2', 'wallet_amount': 50});
      await FireStoreUtils.reverseCancelledCredits('p2');
      expect((await db.collection('users').doc('p2').get()).data()!['wallet_amount'], 50);
      expect(await balance(), closeTo(1095, 0.001));
    });

    test('a task job credited at Accept gives back the same: its tasks were not credited yet', () async {
      await FireStoreUtils.providerWalletSet(await seed(booking()), true);
      await TaskJobService.addTask('b1', const BookingTask(id: 'a', title: 'Walls', price: 300));
      await cancel();
      await FireStoreUtils.reverseCancelledCredits('p1');
      expect(await balance(), closeTo(1000, 0.001));
    });
  });

  group('a task job', () {
    const BookingTask walls = BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done, paid: true, paidMethod: 'wallet');
    const BookingTask doors = BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, status: BookingTask.done, paid: true, paidMethod: 'stripe');

    Map<String, dynamic> job({String method = 'wallet', String unit = 'Fixed', Map<String, dynamic> extra = const {}}) => booking(
      method: method,
      unit: unit,
      extra: {...fivePercent, TaskJob.hasTasks: true, TaskJob.taskPayment: TaskJob.payAtEnd, TaskJob.tasksTotal: 300.0, TaskJob.tasksCount: 2, TaskJob.tasksDone: 2, TaskJob.tasksPaid: 300.0, ...extra},
    );

    Future<OnProviderOrderModel> seedJob(Map<String, dynamic> data, [List<BookingTask> tasks = const [walls, doors]]) async {
      final OnProviderOrderModel order = await seed(data);
      for (final BookingTask task in tasks) {
        await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc(task.id).set(task.toJson());
      }
      return order;
    }

    test('at Accept a fixed-price job is credited as any booking, on the service', () async {
      await FireStoreUtils.providerWalletSet(await seedJob(job()), true);
      expect(await balance(), closeTo(1000 + 110 - 10 - 5, 0.001));
    });

    test('at completion: its paid tasks, at their price, with the commission on them, once', () async {
      final OnProviderOrderModel order = await seedJob(job());
      await FireStoreUtils.providerWalletSet(order, true);
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 95 + 300 - 15, 0.001), reason: 'no current commission on tasks, as for extra charges');
      final all = await rows();
      expect(rowWithNote(all, TaskJob.creditedNote)!['amount'], 300);
      final commission = (await db.collection('wallet').doc('pscommission_tasks_b1').get()).data()!;
      expect(commission['amount'], 15);
      expect(commission['serviceType'], 'ondemand-service');
      final stored = (await db.collection('provider_orders').doc('b1').get()).data()!;
      expect(stored[TaskJob.tasksCredited], isTrue);
      expect(stored['productServiceCommission'], 20, reason: 'the service and the tasks');
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 95 + 300 - 15, 0.001));
    });

    test('hourly: the service as ever at completion, its tasks with it', () async {
      final data = job(unit: 'Hourly')..['quantity'] = 2;
      await FireStoreUtils.creditCompletedBooking(await seedJob(data));
      expect(await balance(), closeTo(1000 + 220 - 20 - 10 + 300 - 15, 0.001));
    });

    test('tasks paid in cash stay with the provider; the commission is still on them', () async {
      const BookingTask wallsInCash = BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done, paid: true, paidMethod: 'cod');
      final order = await seedJob(job(), [wallsInCash, doors]);
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 200 - 15, 0.001));
    });

    test('a cash booking: tasks paid through the app are still the provider\'s', () async {
      final order = await seedJob(job(method: 'cod'));
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 300 - 15, 0.001));
    });

    test('a fixed commission is for each service: the tasks add none', () async {
      final order = await seedJob(job(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0}));
      await FireStoreUtils.providerWalletSet(order, true);
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 110 - 10 - 15 + 300, 0.001));
    });

    test('a panel took it at Accept: the tasks\' part is still taken', () async {
      final order = await seedJob(job(extra: const {'productServiceCommission': 5.0, 'providerCredited': true}));
      await FireStoreUtils.creditCompletedBooking(order);
      expect(await balance(), closeTo(1000 + 300 - 15, 0.001));
      expect((await db.collection('provider_orders').doc('b1').get()).data()!['productServiceCommission'], 20);
    });

    test('an ordinary booking has nothing to do with it', () async {
      await FireStoreUtils.creditCompletedBooking(await seed(booking()));
      expect((await db.collection('provider_orders').doc('b1').get()).data()!.containsKey(TaskJob.tasksCredited), isFalse);
    });
  });

  group('the task service keeps the booking in step', () {
    BookingTask task(String id, double price, {String? workerId}) => BookingTask(id: id, title: id, price: price, order: 0, createdBy: 'p1', workerId: workerId);
    Future<Map<String, dynamic>> stored() async => (await db.collection('provider_orders').doc('b1').get()).data()!;

    test('the first task makes it a task job, the next add to it', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100, workerId: 'w1'));
      Map<String, dynamic> now = await stored();
      expect(now[TaskJob.hasTasks], isTrue);
      expect(now[TaskJob.taskPayment], TaskJob.payAtEnd);
      expect(now[TaskJob.tasksTotal], 100);
      expect(now[TaskJob.tasksCount], 1);
      expect(now[TaskJob.tasksDone], 0);
      expect(now[TaskJob.tasksPaid], 0);
      await TaskJobService.addTask('b1', task('b', 200));
      now = await stored();
      expect(now[TaskJob.tasksTotal], 300);
      expect(now[TaskJob.tasksCount], 2);
      expect(now['paymentStatus'], isTrue, reason: 'the service is paid as it always is');
      final written = (await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').get()).data()!;
      expect(written['workerId'], 'w1');
    });

    test('how the customer pays is chosen until a task is paid', () async {
      await seed(booking());
      await TaskJobService.setPayment('b1', TaskJob.payPerTask);
      expect((await stored())[TaskJob.taskPayment], TaskJob.payPerTask);
      expect((await stored())[TaskJob.hasTasks], isTrue);
      await TaskJobService.addTask('b1', task('a', 100));
      expect((await stored())[TaskJob.taskPayment], TaskJob.payPerTask);
      await db.collection('provider_orders').doc('b1').update({TaskJob.tasksPaid: 100.0});
      await expectLater(TaskJobService.setPayment('b1', TaskJob.payAtEnd), throwsA(anything));
      expect((await stored())[TaskJob.taskPayment], TaskJob.payPerTask);
    });

    test('no tasks on a finished booking', () async {
      await seed({...booking(), 'status': 'Order Completed'});
      await expectLater(TaskJobService.addTask('b1', task('a', 100)), throwsA(anything));
    });

    test('an edit moves the total and can change the worker; a done task can no longer be edited', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100, workerId: 'w1'));
      await TaskJobService.updateTask('b1', task('a', 150).copyWith(workerId: 'w2'));
      expect((await stored())[TaskJob.tasksTotal], 150);
      expect((await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').get()).data()!['workerId'], 'w2');
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'p1');
      await expectLater(TaskJobService.updateTask('b1', task('a', 900)), throwsA(anything));
      expect((await stored())[TaskJob.tasksTotal], 150);
    });

    test('done is final, and counted once', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100));
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.inProgress, by: 'p1');
      expect((await stored())[TaskJob.tasksDone], 0);
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'p1');
      expect((await stored())[TaskJob.tasksDone], 1);
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'p1');
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.inProgress, by: 'p1');
      expect((await stored())[TaskJob.tasksDone], 1);
      final raw = (await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').get()).data()!;
      expect(raw['status'], BookingTask.done);
      expect(raw['doneBy'], 'p1');
    });

    test('a finished booking\'s tasks stay as they are', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100));
      await db.collection('provider_orders').doc('b1').update({'status': 'Order Completed'});
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'p1');
      expect((await stored())[TaskJob.tasksDone], 0);
    });

    test('removing a task, comments and all; the last one leaves a task job with none', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100));
      await TaskJobService.addComment(bookingId: 'b1', taskId: 'a', userId: 'p1', text: 'Note');
      await TaskJobService.removeTask('b1', 'a');
      final now = await stored();
      expect(now[TaskJob.hasTasks], isTrue);
      expect(now[TaskJob.tasksCount], 0);
      expect(now[TaskJob.tasksTotal], 0);
      expect((await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).get()).docs, isEmpty);
    });

    test('a task done or paid cannot be removed', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100));
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'p1');
      await expectLater(TaskJobService.removeTask('b1', 'a'), throwsA(anything));
    });

    test('a service says whether its bookings use tasks', () async {
      await db.collection('providers_services').doc('s1').set({'tasksEnabled': true});
      await db.collection('providers_services').doc('s2').set({'title': 'Older'});
      expect(await TaskJobService.serviceUsesTasks('s1').first, isTrue);
      expect(await TaskJobService.serviceUsesTasks('s2').first, isFalse);
      expect(await TaskJobService.serviceUsesTasks('').first, isFalse);
    });

    test('a comment records who and in what role', () async {
      await seed(booking(unit: 'Hourly'));
      await TaskJobService.addTask('b1', task('a', 100));
      await TaskJobService.addComment(bookingId: 'b1', taskId: 'a', userId: 'p1', text: 'Starting Monday');
      final List<TaskComment> comments = await TaskJobService.commentsStream('b1', 'a').first;
      expect(comments.single.role, TaskJob.roleProvider);
      expect(comments.single.text, 'Starting Monday');
    });
  });

  group('what the booking screens read', () {
    test('the commission shown: what was taken, else what the rule will take', () {
      OnProviderOrderModel of(Map<String, dynamic> extra, {String unit = 'Hourly'}) => OnProviderOrderModel.fromJson(booking(unit: unit, extra: {...fivePercent, ...extra})..addAll(extra));
      expect(of(const {'quantity': 4}).productServiceCommission, 20);
      expect(of(const {'quantity': 4, 'providerCredited': true, 'productServiceCommission': 7.0}).productServiceCommission, 7);
      expect(of(const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 300.0}).productServiceCommission, 20, reason: 'the service and its tasks');
      expect(of(const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 300.0, TaskJob.tasksCredited: true, 'productServiceCommission': 20.0}).productServiceCommission, 20);
      expect(OnProviderOrderModel.fromJson(booking(extra: const {})).productServiceCommission, 0);
    });

    test('the rule reads next to it', () {
      expect(OnProviderOrderModel.fromJson(booking()).productServiceRule, '5%');
      expect(OnProviderOrderModel.fromJson(booking(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 300.0})).productServiceRule, '');
    });

    test('its price stays the service\'s; the tasks are added to it, apart', () {
      final order = OnProviderOrderModel.fromJson(booking(extra: const {TaskJob.hasTasks: true, TaskJob.tasksTotal: 300.0, TaskJob.tasksPaid: 100.0, TaskJob.tasksDone: 1, TaskJob.tasksCount: 2}));
      expect(order.jobPrice, 100);
      expect(order.tasksTotal, 300);
      expect(order.tasksPaid, 100);
      expect(order.tasksDone, 1);
      expect(order.tasksCount, 2);
    });

    test('its save never writes the fields other writes own', () {
      final json = OnProviderOrderModel.fromJson(booking(extra: const {...fivePercent, TaskJob.hasTasks: true, TaskJob.tasksTotal: 300.0})).toJsonWithoutCharges();
      expect(json.keys, isNot(contains(TaskJob.hasTasks)));
      expect(json.keys, isNot(contains(TaskJob.tasksTotal)));
      expect(json.keys, isNot(contains(ProductServiceCommission.amountField)));
    });
  });
}
