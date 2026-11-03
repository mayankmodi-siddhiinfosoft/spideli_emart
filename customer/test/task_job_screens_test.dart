import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/screen_ui/on_demand_service/task_detail_screen.dart';
import 'package:customer/screen_ui/on_demand_service/task_job_section.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/task_job_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// What the customer sees of a job over several days (client point 88): the
/// progress, the tasks, comments and paying. No way to approve or change a task.
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> booking({String mode = TaskJob.payPerTask, String status = 'Order Ongoing'}) => {
    'id': 'b1',
    'status': status,
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 1,
    'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1'},
    'paymentStatus': false,
    TaskJob.hasTasks: true,
    TaskJob.taskPayment: mode,
    TaskJob.tasksTotal: 300.0,
    TaskJob.tasksCount: 2,
    TaskJob.tasksDone: 1,
    TaskJob.tasksPaid: 200.0,
  };

  Future<void> seed(Map<String, dynamic> data) async {
    final ref = db.collection('provider_orders').doc('b1');
    await ref.set(data);
    await ref.collection(TaskJob.tasks).doc('a').set(BookingTask(id: 'a', title: 'Walls', description: 'Two coats', price: 100, status: BookingTask.done, date: Timestamp.fromDate(DateTime(2026, 11, 5)), files: const [TaskFile(url: 'https://x/plan.pdf', name: 'plan.pdf', type: TaskFile.document)]).toJson());
    await ref.collection(TaskJob.tasks).doc('b').set(const BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, paid: true, status: BookingTask.done).toJson());
    await ref.collection(TaskJob.tasks).doc('a').collection(TaskJob.comments).doc('c1').set({'id': 'c1', 'userId': 'w1', 'role': 'worker', 'text': 'First coat is on', 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 5))});
  }

  Widget host(Widget home) => GetMaterialApp(
    theme: DsTheme.light(),
    translationsKeys: const {'en_US': enUS},
    locale: const Locale('en', 'US'),
    home: Scaffold(body: home),
  );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  testWidgets('an ordinary booking shows nothing new', (tester) async {
    await phone(tester);
    await tester.pumpWidget(host(TaskJobSection(order: OnProviderOrderModel.fromJson(<String, dynamic>{'id': 'b1'}))));
    expect(find.text('Tasks'), findsNothing);
  });

  testWidgets('the booking shows the progress and each task', (tester) async {
    await phone(tester);
    await seed(booking());
    await tester.pumpWidget(host(SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(booking())))));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('1 of 2 tasks done'), findsOneWidget);
    expect(find.text('You pay task by task'), findsOneWidget);
    expect(find.text('Walls'), findsOneWidget);
    expect(find.text('Doors'), findsOneWidget);
    expect(find.text('To pay'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);
  });

  testWidgets('paid at the end says so; both tasks done, the rest can be paid', (tester) async {
    await phone(tester);
    await seed(booking(mode: TaskJob.payAtEnd));
    await tester.pumpWidget(host(SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(booking(mode: TaskJob.payAtEnd))))));
    await settle(tester);
    expect(find.text('You pay at the end'), findsOneWidget);
    expect(find.text('To pay'), findsOneWidget);
    expect(find.textContaining('Pay tasks: 100'), findsOneWidget);
  });

  testWidgets('task by task: the button pays what is done and not paid', (tester) async {
    await phone(tester);
    await seed(booking());
    await tester.pumpWidget(host(SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(booking())))));
    await settle(tester);
    expect(find.textContaining('Pay tasks: 100'), findsOneWidget);
  });

  testWidgets('before the job is accepted there is nothing to pay yet', (tester) async {
    await phone(tester);
    await seed(booking(status: 'Order Placed'));
    await tester.pumpWidget(host(SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(booking(status: 'Order Placed'))))));
    await settle(tester);
    expect(find.textContaining('Pay tasks'), findsNothing);
  });

  testWidgets('a completed job has nothing to pay', (tester) async {
    await phone(tester);
    await seed(booking(status: 'Order Completed'));
    await tester.pumpWidget(host(SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(booking(status: 'Order Completed'))))));
    await settle(tester);
    expect(find.textContaining('Pay tasks'), findsNothing);
  });

  testWidgets('a task: what it is, its files and comments, and nothing to approve', (tester) async {
    await phone(tester);
    await seed(booking());
    await tester.pumpWidget(host(const TaskDetailScreen(bookingId: 'b1', taskId: 'a')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Walls'), findsOneWidget);
    expect(find.text('Two coats'), findsOneWidget);
    expect(find.text('plan.pdf'), findsOneWidget);
    expect(find.text('First coat is on'), findsOneWidget);
    expect(find.text('Worker'), findsOneWidget);
    expect(find.text('To pay'), findsOneWidget);
    expect(find.text('Add a comment'), findsOneWidget);
    expect(find.textContaining('Approve'), findsNothing);
  });

  testWidgets('a paid task says so', (tester) async {
    await phone(tester);
    await seed(booking());
    await tester.pumpWidget(host(const TaskDetailScreen(bookingId: 'b1', taskId: 'b')));
    await settle(tester);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('To pay'), findsNothing);
  });

  testWidgets('a task removed meanwhile says so', (tester) async {
    await phone(tester);
    await seed(booking());
    await tester.pumpWidget(host(const TaskDetailScreen(bookingId: 'b1', taskId: 'gone')));
    await settle(tester);
    expect(find.text('This task is no longer available.'), findsOneWidget);
  });
}
