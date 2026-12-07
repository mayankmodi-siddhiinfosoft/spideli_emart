import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/task_job_service.dart';
import 'package:spideliworker/utils/booking_amount.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';

/// What completing a job credits the provider, and what the worker does to its
/// tasks (client points 87 and 88).
void main() {
  late FakeFirebaseFirestore db;

  const Map<String, dynamic> vat = {'enable': true, 'type': 'percent', 'tax': '10', 'title': 'VAT'};

  Map<String, dynamic> booking({String method = 'wallet', String unit = 'Hourly', Map<String, dynamic> extra = const {}}) => {
    'id': 'b1',
    'sectionId': 's1',
    'status': 'Order Ongoing',
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 2,
    'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': unit, 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
    'author': {'id': 'c1'},
    'authorID': 'c1',
    'workerId': 'w1',
    'discount': '0',
    'discountLabel': '',
    'discountType': '',
    'payment_method': method,
    'paymentStatus': true,
    'adminCommission': '10',
    'adminCommissionType': 'percentage',
    'taxSetting': [vat],
    'productServiceCommissionType': 'percentage',
    'productServiceCommissionValue': 5.0,
    ...extra,
  };

  Future<OnProviderOrderModel> seed(Map<String, dynamic> data) async {
    await db.collection('provider_orders').doc('b1').set(data);
    return OnProviderOrderModel.fromJson(data);
  }

  Future<num> balance() async => (await db.collection('users').doc('p1').get()).data()!['wallet_amount'] as num;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'w1';
    await db.collection('users').doc('p1').set({'id': 'p1', 'wallet_amount': 1000, 'bankDetails': 'kept'});
  });

  test('an hourly job: both commissions off the credit, once, wherever it is completed', () async {
    final order = await seed(booking());
    await FireStoreUtils.completeBooking(order);
    await FireStoreUtils.completeBooking(order);
    expect(await balance(), closeTo(1000 + 220 - 20 - 10, 0.001));
    final commission = (await db.collection('wallet').doc('pscommission_b1').get()).data()!;
    expect(commission['amount'], 10);
    expect(commission['transactionUser'], 'provider');
    expect((await db.collection('users').doc('p1').get()).data()!['bankDetails'], 'kept', reason: 'only the wallet moves');
    expect((await db.collection('wallet').where('order_id', isEqualTo: 'b1').get()).docs, hasLength(3));
  });

  test('the provider app having credited first, the worker pays nothing', () async {
    final order = await seed(booking(extra: const {'providerCredited': true}));
    await FireStoreUtils.completeBooking(order);
    expect(await balance(), 1000);
  });

  test('a fixed-price job was credited at Accept', () async {
    await FireStoreUtils.completeBooking(await seed(booking(unit: 'Fixed')));
    expect(await balance(), 1000);
  });

  test('a fixed-price job: the paid extra charges at completion, once, without commission', () async {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 2));
    final order = await seed(booking(unit: 'Fixed', extra: {
      'providerCredited': true,
      'extraChargesList': [
        {'amount': 40, 'description': 'Cable', 'addedAt': at, 'paid': true},
        {'amount': 60, 'description': 'Paint', 'addedAt': at, 'paid': false},
      ],
    }));
    await FireStoreUtils.completeBooking(order);
    await FireStoreUtils.completeBooking(order);
    expect(await balance(), 1040);
    expect((await db.collection('provider_orders').doc('b1').get()).data()!['extraChargesCredited'], 40);
  });

  test('cash: the commissions, no credit', () async {
    await FireStoreUtils.completeBooking(await seed(booking(method: 'cod')));
    expect(await balance(), closeTo(1000 - 20 - 10, 0.001));
  });

  test('the current commission shown matches the credit, as the panels store its type', () {
    double shown(String type, String value) => BookingAmounts.of(OnProviderOrderModel.fromJson(booking(extra: {'adminCommissionType': type, 'adminCommission': value}))).adminComm;
    expect(shown('percentage', '10'), 20);
    expect(shown('Percent', '10'), 20);
    expect(shown('fixed', '10'), 10);
  });

  test('an order that records no rule is not charged', () async {
    final Map<String, dynamic> data = booking()
      ..remove('productServiceCommissionType')
      ..remove('productServiceCommissionValue');
    await FireStoreUtils.completeBooking(await seed(data));
    expect(await balance(), closeTo(1000 + 220 - 20, 0.001));
  });

  test('a panel took it: not again', () async {
    await FireStoreUtils.completeBooking(await seed(booking(extra: const {'productServiceCommission': 7.0})));
    expect(await balance(), closeTo(1000 + 220 - 20, 0.001));
    expect((await db.collection('provider_orders').doc('b1').get()).data()!['productServiceCommission'], 7);
  });

  test('hourly, a fixed commission is once, whatever its hours', () async {
    await FireStoreUtils.completeBooking(await seed(booking(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0})));
    expect(await balance(), closeTo(1000 + 220 - 20 - 15, 0.001));
  });

  group('a task job', () {
    const BookingTask walls = BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done, paid: true, paidMethod: 'wallet');
    const BookingTask doors = BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, status: BookingTask.done, paid: true, paidMethod: 'stripe');

    Map<String, dynamic> job({String method = 'wallet', String unit = 'Hourly', Map<String, dynamic> extra = const {}}) => booking(
      method: method,
      unit: unit,
      extra: {TaskJob.hasTasks: true, TaskJob.taskPayment: TaskJob.payAtEnd, TaskJob.tasksTotal: 300.0, TaskJob.tasksCount: 2, TaskJob.tasksDone: 2, TaskJob.tasksPaid: 300.0, ...extra},
    );

    Future<OnProviderOrderModel> seedJob(Map<String, dynamic> data, [List<BookingTask> tasks = const [walls, doors]]) async {
      final OnProviderOrderModel order = await seed(data);
      for (final BookingTask task in tasks) {
        await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc(task.id).set(task.toJson());
      }
      return order;
    }

    test('hourly: the service and its paid tasks, with the commission on each, once', () async {
      final OnProviderOrderModel order = await seedJob(job());
      await FireStoreUtils.completeBooking(order);
      await FireStoreUtils.completeBooking(order);
      expect(await balance(), closeTo(1000 + 220 - 20 - 10 + 300 - 15, 0.001));
      final stored = (await db.collection('provider_orders').doc('b1').get()).data()!;
      expect(stored[TaskJob.tasksCredited], isTrue);
      expect(stored['productServiceCommission'], 25);
      expect((await db.collection('wallet').doc('pscommission_tasks_b1').get()).data()!['amount'], 15);
    });

    test('fixed price: the service was credited at Accept, the tasks now', () async {
      await FireStoreUtils.completeBooking(await seedJob(job(unit: 'Fixed', extra: const {'providerCredited': true, 'productServiceCommission': 10.0})));
      expect(await balance(), closeTo(1000 + 300 - 15, 0.001));
    });

    test('the provider app having credited the tasks: nothing twice', () async {
      await FireStoreUtils.completeBooking(await seedJob(job(extra: const {'providerCredited': true, TaskJob.tasksCredited: true})));
      expect(await balance(), 1000);
    });

    test('a task paid in cash stays with the provider, the commission is still on it', () async {
      const BookingTask wallsInCash = BookingTask(id: 'a', title: 'Walls', price: 100, status: BookingTask.done, paid: true, paidMethod: 'cod');
      await FireStoreUtils.completeBooking(await seedJob(job(unit: 'Fixed', extra: const {'providerCredited': true, 'productServiceCommission': 10.0}), [wallsInCash, doors]));
      expect(await balance(), closeTo(1000 + 200 - 15, 0.001));
    });

    test('its price stays the service\'s; the tasks are added to it, apart', () {
      final amounts = BookingAmounts.of(OnProviderOrderModel.fromJson(job()));
      expect(amounts.price, 200);
      expect(amounts.subTotal, 200);
      expect(amounts.totalAmount, 220);
      expect(OnProviderOrderModel.fromJson(job()).tasksTotal, 300);
      expect(OnProviderOrderModel.fromJson(job()).tasksPaid, 300);
    });

    test('it cannot be completed with tasks left to pay', () {
      expect(TaskJob.completionProblem(job()), isNull);
      expect(TaskJob.completionProblem(job(extra: const {TaskJob.tasksPaid: 100.0})), 'Payment is pending.');
      expect(TaskJob.completionProblem(booking()), isNull);
    });

    group('the jobs a worker sees beyond their own', () {
      Stream<List<OnProviderOrderModel>> of(String workerId, {String provider = 'p1', List<String> statuses = const ['Order Ongoing']}) => TaskJobService.taskJobsOf(providerId: provider, workerId: workerId, statuses: statuses);

      setUp(() async {
        await seedJob(job());
        await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('b').update({'workerId': 'w2'});
      });

      test('where they do a task', () async {
        expect((await of('w2').first).map((j) => j.id), ['b1']);
      });

      test('not one with no task of theirs', () async {
        expect(await of('w3').first, isEmpty);
      });

      test('not the booking\'s own worker, it is in their list already', () async {
        expect(await of('w1').first, isEmpty);
      });

      test('not in another status, or of another provider', () async {
        expect(await of('w2', statuses: const ['Order Completed']).first, isEmpty);
        expect(await of('w2', provider: 'p2').first, isEmpty);
        expect(await of('').first, isEmpty);
      });
    });
  });

  test('whose task it is', () {
    const BookingTask unnamed = BookingTask(id: 'a', title: 'Walls', price: 100);
    const BookingTask named = BookingTask(id: 'b', title: 'Doors', price: 100, workerId: 'w2');
    expect(TaskJob.isWorkersTask(booking(), unnamed, 'w1'), isTrue, reason: 'no worker named: the booking\'s');
    expect(TaskJob.isWorkersTask(booking(), unnamed, 'w2'), isFalse);
    expect(TaskJob.isWorkersTask(booking(), named, 'w1'), isFalse, reason: 'it names another');
    expect(TaskJob.isWorkersTask(booking(), named, 'w2'), isTrue);
    expect(TaskJob.isWorkersTask(booking(), unnamed, ''), isFalse);
  });

  group('what the worker does to a task', () {
    Future<Map<String, dynamic>> stored() async => (await db.collection('provider_orders').doc('b1').get()).data()!;

    setUp(() async {
      await seed(booking(extra: const {TaskJob.hasTasks: true, TaskJob.taskPayment: TaskJob.payAtEnd, TaskJob.tasksTotal: 100.0, TaskJob.tasksCount: 1, TaskJob.tasksDone: 0, TaskJob.tasksPaid: 0.0}));
      await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', price: 100).toJson());
    });

    test('in progress, then done: counted once, by whom and when', () async {
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.inProgress, by: 'w1');
      expect((await stored())[TaskJob.tasksDone], 0);
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'w1');
      await TaskJobService.setStatus(bookingId: 'b1', taskId: 'a', status: BookingTask.done, by: 'w1');
      expect((await stored())[TaskJob.tasksDone], 1);
      final task = await TaskJobService.taskStream('b1', 'a').first;
      expect(task!.isDone, isTrue);
      expect(task.doneBy, 'w1');
      expect(task.doneAt, isNotNull);
    });

    test('files are added after the ones it has', () async {
      await TaskJobService.addFiles(bookingId: 'b1', taskId: 'a', files: const [TaskFile(url: 'https://x/a.jpg', name: 'a.jpg')]);
      await TaskJobService.addFiles(bookingId: 'b1', taskId: 'a', files: const [TaskFile(url: 'https://x/b.pdf', name: 'b.pdf', type: TaskFile.document)]);
      expect((await TaskJobService.taskStream('b1', 'a').first)!.files.map((f) => f.name), ['a.jpg', 'b.pdf']);
    });

    test('a comment records the worker', () async {
      await TaskJobService.addComment(bookingId: 'b1', taskId: 'a', userId: 'w1', text: 'First coat done');
      final comment = (await TaskJobService.commentsStream('b1', 'a').first).single;
      expect(comment.role, TaskJob.roleWorker);
      expect(comment.userId, 'w1');
    });
  });
}
