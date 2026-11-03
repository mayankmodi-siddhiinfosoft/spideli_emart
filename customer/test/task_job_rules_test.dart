import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rules of a job over several days (client point 88, final answers of
/// 3 Nov 2026), the same in the Customer, Provider and Worker apps.
void main() {
  BookingTask task(String id, double price, {String status = BookingTask.pending, bool paid = false, String method = '', String? workerId}) =>
      BookingTask(id: id, title: id, price: price, status: status, paid: paid, paidMethod: method, workerId: workerId);

  Map<String, dynamic> booking({String status = 'Order Ongoing', String? payment, double total = 0, double paid = 0, int count = 0, int done = 0, bool hasTasks = true, String? workerId}) => {
    'status': status,
    TaskJob.hasTasks: hasTasks,
    'taskPayment': ?payment,
    TaskJob.tasksTotal: total,
    TaskJob.tasksPaid: paid,
    TaskJob.tasksCount: count,
    TaskJob.tasksDone: done,
    'workerId': ?workerId,
  };

  group('which booking is a task job', () {
    test('it says so; anything else is an ordinary booking', () {
      expect(TaskJob.isTaskJob({TaskJob.hasTasks: true}), isTrue);
      expect(TaskJob.isTaskJob({TaskJob.hasTasks: false}), isFalse);
      expect(TaskJob.isTaskJob({}), isFalse);
      expect(TaskJob.isTaskJob(null), isFalse);
    });

    test('paid at the end unless the provider chose task by task', () {
      expect(TaskJob.isPerTask(booking(payment: TaskJob.payPerTask)), isTrue);
      expect(TaskJob.isPerTask(booking(payment: TaskJob.payAtEnd)), isFalse);
      expect(TaskJob.isPerTask(booking()), isFalse);
    });
  });

  group('when tasks can change', () {
    test('while the booking is open', () {
      for (final s in ['Order Placed', 'Order Accepted', 'Order Assigned', 'Order Ongoing']) {
        expect(TaskJob.canChangeTasks(booking(status: s)), isTrue, reason: s);
      }
      for (final s in ['Order Completed', 'Order Cancelled', 'Order Rejected']) {
        expect(TaskJob.canChangeTasks(booking(status: s)), isFalse, reason: s);
      }
    });

    test('the payment choice locks once a task is paid', () {
      expect(TaskJob.canChoosePayment(booking()), isTrue);
      expect(TaskJob.canChoosePayment(booking(paid: 100)), isFalse);
      expect(TaskJob.canChoosePayment(booking(status: 'Order Completed')), isFalse);
    });

    test('a task is edited or removed while it is neither done nor paid', () {
      expect(task('a', 1).canEdit, isTrue);
      expect(task('a', 1, status: BookingTask.inProgress).canEdit, isTrue);
      expect(task('a', 1, status: BookingTask.done).canEdit, isFalse);
      expect(task('a', 1, paid: true).canEdit, isFalse);
    });
  });

  group('the counters, on every task write', () {
    test('the first write makes the booking a task job, paid at the end', () {
      final f = TaskJob.fieldsAfterWrite({'status': 'Order Accepted'}, after: task('a', 100));
      expect(f, {TaskJob.hasTasks: true, TaskJob.taskPayment: TaskJob.payAtEnd, TaskJob.tasksTotal: 100.0, TaskJob.tasksDone: 0, TaskJob.tasksCount: 1, TaskJob.tasksPaid: 0.0});
    });

    test('the provider\'s choice stays', () {
      expect(TaskJob.fieldsAfterWrite(booking(payment: TaskJob.payPerTask, total: 100, count: 1), after: task('b', 50))[TaskJob.taskPayment], TaskJob.payPerTask);
    });

    test('adding, editing and removing keep the total and the count', () {
      final stored = booking(total: 300, count: 2, done: 1, paid: 100);
      final added = TaskJob.fieldsAfterWrite(stored, after: task('c', 50));
      expect(added[TaskJob.tasksTotal], 350);
      expect(added[TaskJob.tasksCount], 3);
      expect(added[TaskJob.tasksPaid], 100);
      final edited = TaskJob.fieldsAfterWrite(stored, before: task('c', 50), after: task('c', 80));
      expect(edited[TaskJob.tasksTotal], 330);
      expect(edited[TaskJob.tasksCount], 2);
      final removed = TaskJob.fieldsAfterWrite(stored, before: task('c', 50));
      expect(removed[TaskJob.tasksTotal], 250);
      expect(removed[TaskJob.tasksCount], 1);
    });

    test('a task done counts once', () {
      final stored = booking(total: 100, count: 1);
      final f = TaskJob.fieldsAfterWrite(stored, before: task('a', 100, status: BookingTask.inProgress), after: task('a', 100, status: BookingTask.done));
      expect(f[TaskJob.tasksDone], 1);
      expect(f[TaskJob.tasksCount], 1);
      expect(f[TaskJob.tasksTotal], 100);
    });

    test('never below zero; removing the last task leaves a task job with none', () {
      final f = TaskJob.fieldsAfterWrite(booking(total: 10, count: 1), before: task('a', 50));
      expect(f[TaskJob.tasksTotal], 0);
      expect(f[TaskJob.tasksCount], 0);
      expect(f[TaskJob.hasTasks], isTrue);
    });

    test('the next task goes last', () {
      expect(TaskJob.nextOrder(const []), 0);
      expect(TaskJob.nextOrder([BookingTask(id: 'a', order: 4), BookingTask(id: 'b', order: 1)]), 5);
    });
  });

  group('what the customer can pay', () {
    final List<BookingTask> tasks = [task('a', 100, status: BookingTask.done, paid: true), task('b', 200, status: BookingTask.done), task('c', 50)];

    test('task by task: every task done and not paid, at any time', () {
      expect(TaskJob.payable(booking(payment: TaskJob.payPerTask), tasks).map((t) => t.id), ['b']);
    });

    test('at the end: nothing until all are done, then every unpaid task', () {
      expect(TaskJob.payable(booking(payment: TaskJob.payAtEnd), tasks), isEmpty);
      expect(TaskJob.payable(booking(), tasks), isEmpty, reason: 'missing reads as at the end');
      final all = [task('a', 100, status: BookingTask.done, paid: true), task('b', 200, status: BookingTask.done), task('c', 50, status: BookingTask.done)];
      expect(TaskJob.payable(booking(payment: TaskJob.payAtEnd), all).map((t) => t.id), ['b', 'c']);
      expect(TaskJob.priceOf(TaskJob.payable(booking(payment: TaskJob.payAtEnd), all)), 250);
    });

    test('only while it is accepted, assigned or ongoing', () {
      final done = [task('a', 100, status: BookingTask.done)];
      for (final s in ['Order Accepted', 'Order Assigned', 'Order Ongoing']) {
        expect(TaskJob.payable(booking(status: s, payment: TaskJob.payPerTask), done), hasLength(1), reason: s);
      }
      for (final s in ['Order Placed', 'Order Completed', 'Order Cancelled', 'Order Rejected']) {
        expect(TaskJob.payable(booking(status: s, payment: TaskJob.payPerTask), done), isEmpty, reason: s);
      }
    });

    test('an ordinary booking, or a job with no tasks, has nothing to pay', () {
      expect(TaskJob.payable(booking(hasTasks: false), [task('a', 1, status: BookingTask.done)]), isEmpty);
      expect(TaskJob.payable(booking(), const []), isEmpty);
    });

    test('paying marks the task, with how it was paid', () {
      final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 3));
      expect(TaskJob.taskPaidFields(method: 'wallet', at: at), {'paid': true, 'paidAt': at, 'paidMethod': 'wallet', 'updatedAt': at});
    });
  });

  group('completing the job', () {
    test('refused while any task is unpaid', () {
      expect(TaskJob.completionProblem(booking(total: 300, paid: 100)), 'Payment is pending.');
      expect(TaskJob.leftToPay(booking(total: 300, paid: 100)), 200);
    });

    test('allowed once everything is paid, or there is nothing to pay', () {
      expect(TaskJob.completionProblem(booking(total: 300, paid: 300)), isNull);
      expect(TaskJob.completionProblem(booking()), isNull);
      expect(TaskJob.leftToPay(booking(total: 100, paid: 150)), 0);
    });

    test('an ordinary booking is not its concern', () {
      expect(TaskJob.completionProblem(booking(hasTasks: false, total: 300)), isNull);
    });
  });

  group('the money', () {
    final List<BookingTask> tasks = [
      task('wallet', 100, status: BookingTask.done, paid: true, method: 'wallet'),
      task('gateway', 200, status: BookingTask.done, paid: true, method: 'stripe'),
      task('cash', 40, status: BookingTask.done, paid: true, method: 'cod'),
      task('panel', 10, status: BookingTask.done, paid: true),
      task('unpaid', 7, status: BookingTask.done),
    ];

    test('the provider is credited the paid tasks, less cash they already hold', () {
      final s = TaskSettlement.of(tasks);
      expect(s.credit, 310);
      expect(s.commissionBase, 350, reason: 'cash counts for the commission');
    });

    test('cancelling gives back what came through the app', () {
      expect(TaskJob.refundOf(tasks), 310);
      expect(TaskJob.refundOf(const []), 0);
    });
  });

  group('a worker and their tasks', () {
    test('their own task; the booking\'s worker for a task with none', () {
      final stored = booking(workerId: 'w1');
      expect(TaskJob.isWorkersTask(stored, task('a', 1, workerId: 'w2'), 'w2'), isTrue);
      expect(TaskJob.isWorkersTask(stored, task('a', 1, workerId: 'w2'), 'w1'), isFalse);
      expect(TaskJob.isWorkersTask(stored, task('a', 1), 'w1'), isTrue);
      expect(TaskJob.isWorkersTask(stored, task('a', 1), 'w2'), isFalse);
      expect(TaskJob.isWorkersTask(stored, task('a', 1), ''), isFalse);
    });
  });

  group('a task', () {
    test('reads back what it writes', () {
      final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 3));
      final BookingTask written = BookingTask(
        id: 'a',
        title: 'Walls',
        description: 'Two coats',
        date: at,
        price: 120,
        files: const [TaskFile(url: 'https://x/a.jpg', name: 'a.jpg')],
        order: 2,
        workerId: 'w1',
        status: BookingTask.done,
        doneAt: at,
        doneBy: 'w1',
        paid: true,
        paidAt: at,
        paidMethod: 'wallet',
        createdBy: 'p1',
        createdAt: at,
        updatedAt: at,
      );
      final BookingTask read = BookingTask.fromJson(written.toJson());
      expect(read.toJson(), written.toJson());
      expect(written.toJson().keys, containsAll(['id', 'title', 'description', 'date', 'price', 'files', 'order', 'workerId', 'status', 'doneAt', 'doneBy', 'paid', 'paidAt', 'createdBy', 'createdAt', 'updatedAt']));
    });

    test('an unknown status reads as pending; a panel records no payment method', () {
      expect(BookingTask.fromJson(const {'status': 'weird'}, id: 'a').status, BookingTask.pending);
      expect(BookingTask.fromJson(const {'paid': true}, id: 'a').paidInCash, isFalse);
      expect(BookingTask.fromJson(const {'paid': true}, id: 'a').toJson().containsKey('paidMethod'), isFalse);
    });

    test('a task\'s worker is changed or cleared', () {
      expect(task('a', 1, workerId: 'w1').copyWith(workerId: 'w2').workerId, 'w2');
      expect(task('a', 1, workerId: 'w1').copyWith(workerId: '').workerId, isNull);
      expect(task('a', 1, workerId: 'w1').copyWith(title: 'x').workerId, 'w1');
    });
  });

  group('files', () {
    test('go where the panels keep them', () {
      expect(TaskJob.storageFolder('b1', 't1'), 'images/tasks/b1/t1');
    });

    test('a photo or a document, by its name', () {
      expect(TaskFile.typeOf('plan.pdf'), TaskFile.document);
      expect(TaskFile.typeOf('wall.jpg'), TaskFile.image);
      expect(TaskFile.contentTypeOf('plan.pdf'), 'application/pdf');
    });

    test('one without a link is left out', () {
      expect(TaskFile.tryParse({'name': 'x'}), isNull);
      expect(TaskFile.tryParse('bad'), isNull);
      expect(TaskFile.tryParse({'url': 'https://x', 'type': 'document'})!.isImage, isFalse);
    });
  });

  group('a comment', () {
    test('says who wrote it', () {
      final c = TaskComment.fromJson(const {'userId': 'u1', 'role': 'worker', 'text': 'Done'}, id: 'c1');
      expect(c.roleLabel, 'Worker');
      expect(c.text, 'Done');
      expect(c.id, 'c1');
    });
  });
}
