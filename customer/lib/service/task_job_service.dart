import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

import '../constant/collection_name.dart';
import '../utils/task_job_rules.dart';
import '../utils/transaction_guard.dart';
import 'fire_store_utils.dart';

/// The customer's side of a task job (client point 88): they see the tasks and
/// their progress, comment on them and pay. They approve nothing and never
/// change a task, except marking it paid in the payment's own transaction.
abstract final class TaskJobService {
  static DocumentReference<Map<String, dynamic>> _booking(String bookingId) => FireStoreUtils.fireStore.collection(CollectionName.providerOrders).doc(bookingId);

  static DocumentReference<Map<String, dynamic>> _task(String bookingId, String taskId) => _booking(bookingId).collection(TaskJob.tasks).doc(taskId);

  static Stream<Map<String, dynamic>?> bookingStream(String bookingId) => _booking(bookingId).snapshots().map((snapshot) => snapshot.data());

  static Stream<List<BookingTask>> tasksStream(String bookingId) => _booking(bookingId)
      .collection(TaskJob.tasks)
      .orderBy('order')
      .snapshots()
      .map((snapshot) => snapshot.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList());

  static Stream<BookingTask?> taskStream(String bookingId, String taskId) =>
      _task(bookingId, taskId).snapshots().map((snapshot) => snapshot.data() == null ? null : BookingTask.fromJson(snapshot.data()!, id: snapshot.id));

  static Stream<List<TaskComment>> commentsStream(String bookingId, String taskId) => _task(bookingId, taskId)
      .collection(TaskJob.comments)
      .orderBy('createdAt')
      .snapshots()
      .map((snapshot) => snapshot.docs.map((doc) => TaskComment.fromJson(doc.data(), id: doc.id)).toList());

  static Future<void> addComment({required String bookingId, required String taskId, required String text}) {
    final DocumentReference<Map<String, dynamic>> ref = _task(bookingId, taskId).collection(TaskJob.comments).doc();
    return ref.set({'id': ref.id, 'userId': FireStoreUtils.getCurrentUid(), 'role': TaskJob.roleCustomer, 'text': text, 'createdAt': FieldValue.serverTimestamp()});
  }

  /// What the customer can pay now, read afresh: the amount is never the one on
  /// the page.
  static Future<List<BookingTask>> payableNow(String bookingId) async {
    final Map<String, dynamic> booking = (await _booking(bookingId).get()).data() ?? const {};
    return TaskJob.payable(booking, await tasksOnce(bookingId));
  }

  static Future<List<BookingTask>> tasksOnce(String bookingId) async {
    final snapshot = await _booking(bookingId).collection(TaskJob.tasks).orderBy('order').get();
    return snapshot.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList();
  }

  /// What a payment for [taskIds] writes, together with its wallet debit if any:
  /// each task still unpaid, and `tasksPaid` by their price. A task already paid
  /// is skipped; a wallet payment [refuseIfPaid] instead, so no money is taken
  /// for it. [at]: when, the same in [paidCheck].
  static List<WalletOrderWrite> paymentWrites({required String bookingId, required List<String> taskIds, required String method, bool refuseIfPaid = false, Timestamp? at}) {
    final Timestamp now = at ?? Timestamp.now();
    // Built up by the task writes, in order, for the booking's. Firestore may
    // re-run the whole transaction: the booking's write starts it again.
    double paying = 0;
    return [
      for (final String id in taskIds)
        WalletOrderWrite.update(
          _task(bookingId, id),
          {'updatedAt': now},
          fromStored: (stored) {
            if (stored['paid'] == true) {
              if (refuseIfPaid) throw AlreadyDoneException(id);
              return const {};
            }
            paying += TaskJob.number(stored['price']);
            return TaskJob.taskPaidFields(method: method, at: now);
          },
        ),
      WalletOrderWrite.update(
        _booking(bookingId),
        const {},
        fromStored: (stored) {
          final Map<String, dynamic> fields = {TaskJob.tasksPaid: TaskJob.number(stored[TaskJob.tasksPaid]) + paying};
          paying = 0;
          return fields;
        },
      ),
    ];
  }

  /// Proves the payment made [at] for [taskIds] ([paymentWrites]).
  static GuardCheck paidCheck({required String bookingId, required List<String> taskIds, required Timestamp at}) =>
      GuardCheck(_task(bookingId, taskIds.first).path, field: 'paidAt', values: ['$at']);

  /// [paymentWrites] of a payment a gateway has taken, to be saved later
  /// (`BookingPayment.record`): [amount] is the tasks' price.
  static List<GuardWrite> guardWrites({required String bookingId, required List<String> taskIds, required String method, required double amount, required Timestamp at}) => [
        for (final String id in taskIds) GuardWrite.update(_task(bookingId, id).path, TaskJob.taskPaidFields(method: method, at: at)),
        GuardWrite.update(_booking(bookingId).path, const {}, increments: {TaskJob.tasksPaid: amount}),
      ];
}
