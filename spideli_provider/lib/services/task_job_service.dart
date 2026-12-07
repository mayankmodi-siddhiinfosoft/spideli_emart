import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:uuid/uuid.dart';

/// The provider's side of a task job (client point 88): they turn tasks on per
/// service, create the tasks and choose how the customer pays, add more while
/// the work is going on, edit or remove one not yet done or paid, choose each
/// task's worker, mark it in progress or done, add files and comment. Every task
/// write moves the booking's counts in the same transaction, through
/// [TransactionGuard]: never an endless wait, and safe to send again.
abstract final class TaskJobService {
  static DocumentReference<Map<String, dynamic>> _booking(String bookingId) => FireStoreUtils.firestore.collection(PROVIDER_ORDER).doc(bookingId);

  static CollectionReference<Map<String, dynamic>> _tasks(String bookingId) => _booking(bookingId).collection(TaskJob.tasks);

  static String newTaskId(String bookingId) => _tasks(bookingId).doc().id;

  static String taskPath(String bookingId, String taskId) => '$PROVIDER_ORDER/$bookingId/${TaskJob.tasks}/$taskId';

  static Future<void> _send(Future<void> Function(Transaction transaction) write, {required String scope, required String id, required List<GuardCheck> checks, FutureOr<void> Function()? onLate}) => TransactionGuard.run<void>(
        () => FireStoreUtils.firestore.runTransaction<void>(write, timeout: TransactionGuard.firestoreLimit),
        scope: scope,
        id: id,
        label: 'Request',
        checks: checks,
        onLate: onLate,
      );

  static Stream<List<BookingTask>> tasksStream(String bookingId) =>
      _tasks(bookingId).orderBy('order').snapshots().map((snapshot) => snapshot.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList());

  static Stream<BookingTask?> taskStream(String bookingId, String taskId) =>
      _tasks(bookingId).doc(taskId).snapshots().map((snapshot) => snapshot.data() == null ? null : BookingTask.fromJson(snapshot.data()!, id: snapshot.id));

  static Stream<List<TaskComment>> commentsStream(String bookingId, String taskId) => _tasks(bookingId)
      .doc(taskId)
      .collection(TaskJob.comments)
      .orderBy('createdAt')
      .snapshots()
      .map((snapshot) => snapshot.docs.map((doc) => TaskComment.fromJson(doc.data(), id: doc.id)).toList());

  /// Whether the service's bookings use tasks, as it stands now: a booking placed
  /// before it was switched on shows the task card too.
  static Stream<bool> serviceUsesTasks(String? serviceId) {
    if ((serviceId ?? '').isEmpty) return Stream<bool>.value(false);
    return FireStoreUtils.firestore.collection(PROVIDERS_SERVICES).doc(serviceId).snapshots().map((snapshot) => snapshot.data()?[TaskJob.tasksEnabled] == true);
  }

  /// How the customer pays the job's tasks, until one of them is paid.
  static Future<void> setPayment(String bookingId, String payment) {
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    return _send((transaction) async {
      final Map<String, dynamic> stored = (await transaction.get(bookingRef)).data() ?? const {};
      if (!TaskJob.canChoosePayment(stored)) throw StateError('booking $bookingId has a task paid');
      transaction.update(bookingRef, {...TaskJob.fieldsAfterWrite(stored), TaskJob.taskPayment: payment});
    }, scope: 'task:payment:$bookingId:$payment', id: bookingId, checks: [GuardCheck('$PROVIDER_ORDER/$bookingId', field: TaskJob.taskPayment, values: [payment])]);
  }

  /// Everything a form sends about a task, in short: a retry of the same content
  /// is the same attempt, a changed content another one. [files] names the files
  /// (an upload has another address every time).
  static String contentKey(BookingTask task, {Iterable<String>? files}) => sha1
      .convert(utf8.encode(jsonEncode([task.title, task.description, task.date?.millisecondsSinceEpoch, task.price, task.workerId ?? '', ...files ?? task.files.map((f) => f.url)])))
      .toString();

  /// The id of a new task, the same on every attempt of adding this content.
  static String idOfNew(String bookingId, String content) => AttemptIds.of(_newScope(bookingId, content), () => newTaskId(bookingId));

  static String _newScope(String bookingId, String content) => 'task:new:$bookingId:$content';

  /// Adds [task] (its id from [idOfNew]), once. The first write makes the booking
  /// a task job.
  static Future<void> addTask(String bookingId, BookingTask task, {String? content, FutureOr<void> Function()? onLate}) async {
    final String scope = _newScope(bookingId, content ?? contentKey(task));
    await FireStoreUtils.settleOthers('task:new:$bookingId:', scope);
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    final DocumentReference<Map<String, dynamic>> taskRef = _tasks(bookingId).doc(task.id);
    await _send((transaction) async {
      final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
      if ((await transaction.get(taskRef)).exists) return;
      if (stored == null || !TaskJob.canChangeTasks(stored)) throw StateError('booking $bookingId takes no more tasks');
      transaction.set(taskRef, task.toJson());
      transaction.update(bookingRef, TaskJob.fieldsAfterWrite(stored, after: task));
    }, scope: scope, id: task.id, checks: [GuardCheck(taskPath(bookingId, task.id))], onLate: onLate);
  }

  /// On a task: the last edit saved, the proof of it after a lost connection.
  static const String lastEdit = 'lastEdit';

  /// Saves [task] over the stored one, unless that was done or paid meanwhile.
  static Future<void> updateTask(String bookingId, BookingTask task, {String? content, FutureOr<void> Function()? onLate}) async {
    final String scope = 'task:edit:${task.id}:${content ?? contentKey(task)}';
    await FireStoreUtils.settleOthers('task:edit:${task.id}:', scope);
    final String id = AttemptIds.of(scope, () => const Uuid().v4());
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    final DocumentReference<Map<String, dynamic>> taskRef = _tasks(bookingId).doc(task.id);
    await _send((transaction) async {
      final Map<String, dynamic> stored = (await transaction.get(bookingRef)).data() ?? const {};
      final Map<String, dynamic>? raw = (await transaction.get(taskRef)).data();
      if (raw == null) throw StateError('task ${task.id} not found');
      if (raw[lastEdit] == id) return;
      final BookingTask before = BookingTask.fromJson(raw, id: task.id);
      if (!before.canEdit || !TaskJob.canChangeTasks(stored)) throw StateError('task ${task.id} is done or paid');
      transaction.update(taskRef, {'title': task.title, 'description': task.description, 'date': task.date, 'price': task.price, 'files': task.files.map((f) => f.toJson()).toList(), 'workerId': task.workerId, 'updatedAt': Timestamp.now(), lastEdit: id});
      transaction.update(bookingRef, TaskJob.fieldsAfterWrite(stored, before: before, after: task.copyWith(status: before.status)));
    }, scope: scope, id: id, checks: [GuardCheck(taskPath(bookingId, task.id), field: lastEdit, values: [id])], onLate: onLate);
  }

  /// Removes a task not yet done or paid, with its comments. No document proves
  /// it (the task is gone): the live list shows it, and sent again it does nothing.
  static Future<void> removeTask(String bookingId, String taskId) async {
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    final DocumentReference<Map<String, dynamic>> taskRef = _tasks(bookingId).doc(taskId);
    final QuerySnapshot<Map<String, dynamic>> comments = await FireStoreUtils.beforeSending(() => taskRef.collection(TaskJob.comments).get());
    await _send((transaction) async {
      final Map<String, dynamic> stored = (await transaction.get(bookingRef)).data() ?? const {};
      final Map<String, dynamic>? raw = (await transaction.get(taskRef)).data();
      if (raw == null) return;
      final BookingTask before = BookingTask.fromJson(raw, id: taskId);
      if (!before.canEdit) throw StateError('task $taskId is done or paid');
      for (final doc in comments.docs) {
        transaction.delete(doc.reference);
      }
      transaction.delete(taskRef);
      transaction.update(bookingRef, TaskJob.fieldsAfterWrite(stored, before: before));
    }, scope: 'task:remove:$taskId', id: taskId, checks: const []);
  }

  /// Moves [taskId] to [status], with the booking's counts. A done task stays done.
  static Future<void> setStatus({required String bookingId, required String taskId, required String status, required String by, FutureOr<void> Function()? onLate}) {
    final DocumentReference<Map<String, dynamic>> bookingRef = _booking(bookingId);
    final DocumentReference<Map<String, dynamic>> taskRef = _tasks(bookingId).doc(taskId);
    return _send((transaction) async {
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
    }, scope: 'task:$status:$taskId', id: taskId, checks: [GuardCheck(taskPath(bookingId, taskId), field: 'status', values: [status, BookingTask.done])], onLate: onLate);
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

  /// Adds [files] to a task, even a done one: photos of the finished work.
  static Future<void> addFiles({required String bookingId, required String taskId, required List<TaskFile> files}) {
    return _tasks(bookingId).doc(taskId).update({'files': FieldValue.arrayUnion(files.map((f) => f.toJson()).toList()), 'updatedAt': Timestamp.now()}).timeout(TransactionGuard.firestoreLimit);
  }

  /// A worker's name for a task's card, read once per worker.
  static Future<String> workerName(String workerId) => worker(workerId).then((worker) => worker?.fullName() ?? '');

  /// A worker's record for a task's card (name, and `isDocumentVerify` for the
  /// client point 111 badge), read once per worker; null when it could not be
  /// read.
  static Future<User?> worker(String workerId) =>
      _workers[workerId] ??= FireStoreUtils.getWorker(workerId)!.then<User?>((worker) => worker).catchError((Object _) => null);
  static final Map<String, Future<User?>> _workers = {};

  static Future<void> addComment({required String bookingId, required String taskId, required String userId, required String text}) {
    final DocumentReference<Map<String, dynamic>> ref = _tasks(bookingId).doc(taskId).collection(TaskJob.comments).doc();
    return ref.set({'id': ref.id, 'userId': userId, 'role': TaskJob.roleProvider, 'text': text, 'createdAt': FieldValue.serverTimestamp()});
  }
}
