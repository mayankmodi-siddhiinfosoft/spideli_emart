import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';

/// An On Demand job over several days, made of tasks (client point 88) - the
/// same rules in the Customer, Provider and Worker apps (this file is mirrored
/// in each of them; keep the copies identical). No Firebase calls, so it is unit
/// tested; the writes are in each app's `TaskJobService`.
///
/// A service uses tasks when its provider says so (`tasksEnabled`). Its bookings
/// have `hasTasks`, from when they are placed or from the provider's first task.
/// Tasks are `provider_orders/{id}/tasks/{taskId}`, their comments a
/// sub-collection of each. A booking without `hasTasks` is an ordinary booking.
///
/// * The provider creates the tasks and chooses how the customer pays them: at
///   the end, or task by task. The customer does not approve anything.
/// * The tasks' total is added to the service's price, which is paid as ever: at
///   booking, or with Pay Now for an hourly service. The tasks are paid
///   separately, at their price.
/// * The provider is credited what was paid for them when the job completes
///   ([TaskSettlement]), with no current admin commission, as for extra charges.
abstract final class TaskJob {
  /// On a service: its bookings use tasks.
  static const String tasksEnabled = 'tasksEnabled';

  // Fields on the booking.
  static const String hasTasks = 'hasTasks';
  static const String taskPayment = 'taskPayment';
  static const String tasksTotal = 'tasksTotal';
  static const String tasksDone = 'tasksDone';
  static const String tasksCount = 'tasksCount';

  /// The sum of the paid tasks' price.
  static const String tasksPaid = 'tasksPaid';

  /// The completed job's paid tasks have been credited to the provider.
  static const String tasksCredited = 'tasksCredited';

  /// Sub-collections.
  static const String tasks = 'tasks';
  static const String comments = 'comments';

  /// `taskPayment`.
  static const String payAtEnd = 'end';
  static const String payPerTask = 'per_task';

  /// Pushes (`dynamic_notification` templates of the same name).
  static const String eventTaskAdded = 'task_added';

  /// A task moved to in progress (client point 71, 23 Dec 2026).
  static const String eventTaskStarted = 'task_started';
  static const String eventTaskDone = 'task_done';
  static const String eventTaskComment = 'task_comment';
  static const String eventTaskPaymentDue = 'task_payment_due';

  /// Comment roles.
  static const String roleCustomer = 'customer';
  static const String roleProvider = 'provider';
  static const String roleWorker = 'worker';
  static const String roleAdmin = 'admin';

  /// The wallet row of a wallet payment for tasks.
  static const String debitedNote = 'Booking tasks debited';

  /// The provider's wallet row when the job's tasks are credited.
  static const String creditedNote = 'Booking tasks';

  static const int maxFilesPerTask = 10;

  /// Below this, two amounts are the same (they are worked out in doubles).
  static const double epsilon = 0.01;

  static const Set<String> _changeableStatuses = {'Order Placed', 'Order Accepted', 'Order Assigned', 'Order Ongoing'};
  static const Set<String> _payableStatuses = {'Order Accepted', 'Order Assigned', 'Order Ongoing'};

  static double number(Object? value) => double.tryParse('${value ?? ''}') ?? 0;

  static int count(Object? value) => number(value).toInt();

  static bool isTaskJob(Map<dynamic, dynamic>? booking) => booking?[hasTasks] == true;

  static bool isPerTask(Map<dynamic, dynamic>? booking) => booking?[taskPayment] == payPerTask;

  /// Whether tasks can change now. A completed, cancelled or rejected booking
  /// shows its tasks read only.
  static bool canChangeTasks(Map<dynamic, dynamic> booking) => _changeableStatuses.contains(booking['status']);

  /// How the customer pays is chosen while the job is open, until a task is paid.
  static bool canChoosePayment(Map<dynamic, dynamic> booking) => canChangeTasks(booking) && number(booking[tasksPaid]) <= 0;

  /// The folder of a task's files: the panels' `images` path in Storage.
  static String storageFolder(String bookingId, String taskId) => 'images/tasks/$bookingId/$taskId';

  /// The booking's fields after a task is added ([after] alone), changed
  /// ([before] and [after]) or removed ([before] alone), in the same transaction.
  static Map<String, dynamic> fieldsAfterWrite(Map<dynamic, dynamic> stored, {BookingTask? before, BookingTask? after}) {
    final int nextCount = count(stored[tasksCount]) + (after != null ? 1 : 0) - (before != null ? 1 : 0);
    final double total = number(stored[tasksTotal]) + (after?.price ?? 0) - (before?.price ?? 0);
    final int done = count(stored[tasksDone]) + (after?.isDone == true ? 1 : 0) - (before?.isDone == true ? 1 : 0);
    return {
      hasTasks: true,
      taskPayment: stored[taskPayment] ?? payAtEnd,
      tasksTotal: math.max(total, 0.0),
      tasksDone: math.max(done, 0),
      tasksCount: math.max(nextCount, 0),
      tasksPaid: number(stored[tasksPaid]),
    };
  }

  /// The next `order` of a task: after the ones the booking has.
  static int nextOrder(List<BookingTask> tasks) => tasks.fold<int>(0, (highest, t) => math.max(highest, t.order + 1));

  /// What the tasks still cost the customer.
  static double leftToPay(Map<dynamic, dynamic>? booking) => math.max(number(booking?[tasksTotal]) - number(booking?[tasksPaid]), 0);

  /// Why the job cannot be completed yet (a language-file key), or null.
  static String? completionProblem(Map<dynamic, dynamic> booking) => isTaskJob(booking) && leftToPay(booking) > epsilon ? 'Payment is pending.' : null;

  /// What the customer can pay now: task by task, every task done and not paid;
  /// at the end, every unpaid task once all of them are done.
  static List<BookingTask> payable(Map<dynamic, dynamic> booking, List<BookingTask> tasks) {
    if (!isTaskJob(booking) || !_payableStatuses.contains(booking['status'])) return const [];
    if (isPerTask(booking)) return tasks.where((t) => t.isDone && !t.paid).toList();
    if (tasks.isEmpty || tasks.any((t) => !t.isDone)) return const [];
    return tasks.where((t) => !t.paid).toList();
  }

  static double priceOf(Iterable<BookingTask> tasks) => tasks.fold<double>(0, (total, t) => total + t.price);

  /// A task's fields once paid by [method].
  static Map<String, dynamic> taskPaidFields({required String method, required Timestamp at}) => {'paid': true, 'paidAt': at, 'paidMethod': method, 'updatedAt': at};

  /// What cancelling gives back for [tasks]: what came through the app. Cash
  /// stays with the provider.
  static double refundOf(Iterable<BookingTask> tasks) => priceOf(tasks.where((t) => t.paid && !t.paidInCash));

  /// Whether [uid] (a worker) acts on [task]: its worker, or the booking's when
  /// the task names none.
  static bool isWorkersTask(Map<dynamic, dynamic> booking, BookingTask task, String uid) =>
      uid.isNotEmpty && (task.workerId == uid || ((task.workerId ?? '').isEmpty && booking['workerId'] == uid));
}

/// What a completed job's tasks earn the provider: the paid tasks' price, less
/// those paid in cash, which the provider already has. The Admin Product &
/// Service Commission is on the price of all of them.
class TaskSettlement {
  const TaskSettlement({required this.credit, required this.commissionBase});

  final double credit;
  final double commissionBase;

  factory TaskSettlement.of(List<BookingTask> tasks) {
    final Iterable<BookingTask> paid = tasks.where((t) => t.paid);
    return TaskSettlement(credit: TaskJob.priceOf(paid.where((t) => !t.paidInCash)), commissionBase: TaskJob.priceOf(paid));
  }
}

/// One file of a task: `{ url, name, type: image | document }`.
class TaskFile {
  const TaskFile({required this.url, this.name = '', this.type = image});

  static const String image = 'image';
  static const String document = 'document';

  final String url;
  final String name;
  final String type;

  bool get isImage => type == image;

  /// What a provider or worker can attach as a document, besides photos.
  static const List<String> documentExtensions = ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'txt'];

  static String _extension(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

  /// [image] or [document], from a file's name.
  static String typeOf(String name) => documentExtensions.contains(_extension(name)) ? document : image;

  /// The content type a file is uploaded with, so it opens where it is viewed.
  static String contentTypeOf(String name) => switch (_extension(name)) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'txt' => 'text/plain',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };

  static TaskFile? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final String url = '${raw['url'] ?? ''}'.trim();
    if (url.isEmpty) return null;
    return TaskFile(url: url, name: '${raw['name'] ?? ''}', type: raw['type'] == document ? document : image);
  }

  Map<String, dynamic> toJson() => {'url': url, 'name': name, 'type': type};
}

/// `provider_orders/{bookingId}/tasks/{taskId}`.
class BookingTask {
  const BookingTask({
    required this.id,
    this.title = '',
    this.description = '',
    this.date,
    this.price = 0,
    this.files = const [],
    this.order = 0,
    this.workerId,
    this.status = pending,
    this.doneAt,
    this.doneBy,
    this.paid = false,
    this.paidAt,
    this.paidMethod = '',
    this.createdBy = '',
    this.createdAt,
    this.updatedAt,
  });

  static const String pending = 'pending';
  static const String inProgress = 'in_progress';
  static const String done = 'done';

  final String id;
  final String title;
  final String description;

  /// The day planned.
  final Timestamp? date;
  final double price;
  final List<TaskFile> files;

  /// Display order.
  final int order;

  /// Who does this task; different tasks may have different workers.
  final String? workerId;
  final String status;
  final Timestamp? doneAt;
  final String? doneBy;
  final bool paid;
  final Timestamp? paidAt;

  /// How it was paid, when an app paid it; a panel records none.
  final String paidMethod;
  final String createdBy;
  final Timestamp? createdAt;
  final Timestamp? updatedAt;

  bool get isDone => status == done;

  bool get isInProgress => status == inProgress;

  bool get paidInCash => paidMethod.toLowerCase() == 'cod';

  /// The provider edits or removes a task only while it is neither done nor paid.
  bool get canEdit => !isDone && !paid;

  factory BookingTask.fromJson(Map<String, dynamic> json, {String? id}) => BookingTask(
    id: id ?? '${json['id'] ?? ''}',
    title: '${json['title'] ?? ''}',
    description: '${json['description'] ?? ''}',
    date: json['date'] is Timestamp ? json['date'] as Timestamp : null,
    price: TaskJob.number(json['price']),
    files: json['files'] is List ? (json['files'] as List).map(TaskFile.tryParse).whereType<TaskFile>().toList() : const [],
    order: TaskJob.count(json['order']),
    workerId: json['workerId']?.toString(),
    status: json['status'] == inProgress || json['status'] == done ? json['status'] as String : pending,
    doneAt: json['doneAt'] is Timestamp ? json['doneAt'] as Timestamp : null,
    doneBy: json['doneBy']?.toString(),
    paid: json['paid'] == true,
    paidAt: json['paidAt'] is Timestamp ? json['paidAt'] as Timestamp : null,
    paidMethod: '${json['paidMethod'] ?? ''}',
    createdBy: '${json['createdBy'] ?? ''}',
    createdAt: json['createdAt'] is Timestamp ? json['createdAt'] as Timestamp : null,
    updatedAt: json['updatedAt'] is Timestamp ? json['updatedAt'] as Timestamp : null,
  );

  /// [workerId] empty clears the task's worker.
  BookingTask copyWith({String? title, String? description, Timestamp? date, double? price, List<TaskFile>? files, String? workerId, String? status, Timestamp? doneAt, String? doneBy}) => BookingTask(
    id: id,
    title: title ?? this.title,
    description: description ?? this.description,
    date: date ?? this.date,
    price: price ?? this.price,
    files: files ?? this.files,
    order: order,
    workerId: workerId == null ? this.workerId : (workerId.isEmpty ? null : workerId),
    status: status ?? this.status,
    doneAt: doneAt ?? this.doneAt,
    doneBy: doneBy ?? this.doneBy,
    paid: paid,
    paidAt: paidAt,
    paidMethod: paidMethod,
    createdBy: createdBy,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'date': date,
    'price': price,
    'files': files.map((f) => f.toJson()).toList(),
    'order': order,
    'workerId': workerId,
    'status': status,
    'doneAt': doneAt,
    'doneBy': doneBy,
    'paid': paid,
    'paidAt': paidAt,
    if (paidMethod.isNotEmpty) 'paidMethod': paidMethod,
    'createdBy': createdBy,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };
}

/// `provider_orders/{bookingId}/tasks/{taskId}/comments/{commentId}`.
class TaskComment {
  const TaskComment({required this.id, required this.userId, required this.role, required this.text, this.createdAt});

  final String id;
  final String userId;
  final String role;
  final String text;
  final Timestamp? createdAt;

  /// The label of [role] (a language-file key).
  String get roleLabel => switch (role) {
    TaskJob.roleCustomer => 'Customer',
    TaskJob.roleProvider => 'Provider',
    TaskJob.roleWorker => 'Worker',
    _ => 'Admin',
  };

  factory TaskComment.fromJson(Map<String, dynamic> json, {String? id}) => TaskComment(
    id: id ?? '${json['id'] ?? ''}',
    userId: '${json['userId'] ?? ''}',
    role: '${json['role'] ?? ''}',
    text: '${json['text'] ?? ''}',
    createdAt: json['createdAt'] is Timestamp ? json['createdAt'] as Timestamp : null,
  );

  Map<String, dynamic> toJson() => {'id': id, 'userId': userId, 'role': role, 'text': text, 'createdAt': createdAt};
}
