import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';
import 'package:uuid/uuid.dart';

/// The worker's side of a task job (client point 88): they see the job's tasks,
/// mark their own in progress or done, add files and comment. The provider
/// creates them, and names each task's worker.
abstract final class TaskJobService {
  static DocumentReference<Map<String, dynamic>> _booking(String bookingId) => FireStoreUtils.firestore.collection(PROVIDER_ORDER).doc(bookingId);

  static DocumentReference<Map<String, dynamic>> _task(String bookingId, String taskId) => _booking(bookingId).collection(TaskJob.tasks).doc(taskId);

  /// The task jobs of the worker's provider in [statuses] where [workerId] does a
  /// task without being the booking's worker. Read per job, so nothing beyond
  /// the rules is needed. A failure leaves the worker's own jobs on the list.
  static Stream<List<OnProviderOrderModel>> taskJobsOf({required String providerId, required String workerId, required List<String> statuses}) {
    if (providerId.isEmpty || workerId.isEmpty) return Stream.value(const []);
    return FireStoreUtils.firestore
        .collection(PROVIDER_ORDER)
        .where('provider.author', isEqualTo: providerId)
        .where(TaskJob.hasTasks, isEqualTo: true)
        .where('status', whereIn: statuses)
        .snapshots()
        .asyncMap((snapshot) async {
          final List<OnProviderOrderModel> jobs = [];
          for (final doc in snapshot.docs) {
            if (doc.data()['workerId'] == workerId) continue;
            final mine = await doc.reference.collection(TaskJob.tasks).where('workerId', isEqualTo: workerId).limit(1).get();
            if (mine.docs.isNotEmpty) jobs.add(OnProviderOrderModel.fromJson(doc.data()));
          }
          return jobs;
        })
        .handleError((Object e) => log('Task jobs of the worker not read: $e'));
  }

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

  /// Moves [taskId] to [status], with the booking's counts in the same
  /// transaction. Refused once it is done: done is final for the worker.
  static Future<void> setStatus({required String bookingId, required String taskId, required String status, required String by, FutureOr<void> Function()? onLate}) {
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    final DocumentReference<Map<String, dynamic>> taskRef = _task(bookingId, taskId);
    return TransactionGuard.run<void>(
      () => FireStoreUtils.firestore.runTransaction<void>((transaction) async {
        final Map<String, dynamic> stored = (await transaction.get(bookingRef)).data() ?? const {};
        final Map<String, dynamic>? raw = (await transaction.get(taskRef)).data();
        if (raw == null) throw StateError('task $taskId not found');
        final BookingTask before = BookingTask.fromJson(raw, id: taskId);
        if (before.isDone || !TaskJob.canChangeTasks(stored)) return;
        final bool done = status == BookingTask.done;
        final Timestamp now = Timestamp.now();
        final BookingTask after = before.copyWith(status: status, doneAt: done ? now : null, doneBy: done ? by : null);
        transaction.update(taskRef, {'status': status, 'doneAt': after.doneAt, 'doneBy': after.doneBy, 'updatedAt': now});
        transaction.update(bookingRef, TaskJob.fieldsAfterWrite(stored, before: before, after: after));
      }, timeout: TransactionGuard.firestoreLimit),
      scope: 'task:$status:$taskId',
      id: taskId,
      label: 'Request',
      checks: [GuardCheck('$PROVIDER_ORDER/$bookingId/${TaskJob.tasks}/$taskId', field: 'status', values: [status, BookingTask.done])],
      onLate: onLate,
    );
  }

  /// Adds [files] to the task, after the ones it has.
  static Future<void> addFiles({required String bookingId, required String taskId, required List<TaskFile> files}) {
    return _task(bookingId, taskId).update({'files': FieldValue.arrayUnion(files.map((f) => f.toJson()).toList()), 'updatedAt': Timestamp.now()}).timeout(TransactionGuard.firestoreLimit);
  }

  /// Never started offline, and never waited for endlessly.
  static Future<TaskFile> uploadFile({required String bookingId, required String taskId, required File file, required String name}) async {
    final String safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final Reference ref = FirebaseStorage.instance.ref().child('${TaskJob.storageFolder(bookingId, taskId)}/${const Uuid().v4()}_$safeName');
    await TransactionGuard.requireOnline();
    final String url = await FireStoreUtils.beforeSending(() async {
      final TaskSnapshot upload = await ref.putFile(file, SettableMetadata(contentType: TaskFile.contentTypeOf(name)));
      return upload.ref.getDownloadURL();
    }, limit: const Duration(seconds: 60));
    return TaskFile(url: url, name: name, type: TaskFile.typeOf(name));
  }

  static Future<void> addComment({required String bookingId, required String taskId, required String userId, required String text}) {
    final DocumentReference<Map<String, dynamic>> ref = _task(bookingId, taskId).collection(TaskJob.comments).doc();
    return ref.set({'id': ref.id, 'userId': userId, 'role': TaskJob.roleWorker, 'text': text, 'createdAt': FieldValue.serverTimestamp()});
  }
}
