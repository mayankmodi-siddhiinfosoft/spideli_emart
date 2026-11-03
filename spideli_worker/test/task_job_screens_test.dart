import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/lang/app_en.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/currency_model.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/task_detail_screen.dart';
import 'package:spideliworker/ui/booking_list/task_job_section.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/task_job_rules.dart';

/// What the worker does with a job over several days (client point 88): sees the
/// tasks, marks their own, adds files and comments. Creating them is the provider's.
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> job({String status = 'Order Ongoing', String worker = 'w1'}) => {
    'id': 'b1',
    'status': status,
    'workerId': worker,
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 1,
    'provider': {'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
    TaskJob.hasTasks: true,
    TaskJob.taskPayment: TaskJob.payAtEnd,
    TaskJob.tasksTotal: 300.0,
    TaskJob.tasksCount: 2,
    TaskJob.tasksDone: 1,
  };

  Future<void> seedTasks(Map<String, dynamic> data) async {
    final ref = db.collection('provider_orders').doc('b1');
    await ref.set(data);
    await ref.collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', description: 'Two coats', price: 100).toJson());
    await ref.collection(TaskJob.tasks).doc('b').set(const BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, status: BookingTask.done).toJson());
  }

  Widget host(Widget home) => ChangeNotifierProvider(
    create: (_) => DarkThemeProvider(),
    child: GetMaterialApp(debugShowCheckedModeBanner: false, theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), home: home),
  );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    currencyData = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    MyAppState.currentUser = User(id: 'w1');
  });

  tearDown(() => MyAppState.currentUser = null);

  Future<void> nameWorker(String taskId, String workerId) => db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc(taskId).update({'workerId': workerId});

  testWidgets('the job shows its progress and tasks, with no way to add one', (tester) async {
    await phone(tester);
    await seedTasks(job());
    await tester.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(job()))))));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('1 of 2 tasks done'), findsOneWidget);
    expect(find.text('Walls'), findsOneWidget);
    expect(find.text('Doors'), findsOneWidget);
    expect(find.text('Add task'), findsNothing);
  });

  testWidgets('an open task while the job is on: start, done, files and comments', (tester) async {
    await phone(tester);
    await seedTasks(job());
    await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'a')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Two coats'), findsOneWidget);
    expect(find.text('Start task'), findsOneWidget);
    expect(find.text('Mark as done'), findsOneWidget);
    expect(find.text('Add file'), findsOneWidget);
    expect(find.text('Add a comment'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('a done task: files and comments only', (tester) async {
    await phone(tester);
    await seedTasks(job());
    await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'b')));
    await settle(tester);
    expect(find.text('Mark as done'), findsNothing);
    expect(find.text('Add file'), findsOneWidget);
  });

  testWidgets('another worker\'s task: to see and comment on, not to mark', (tester) async {
    await phone(tester);
    await seedTasks(job());
    await nameWorker('a', 'w2');
    await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'a')));
    await settle(tester);
    expect(find.text('Walls'), findsWidgets);
    expect(find.text('Start task'), findsNothing);
    expect(find.text('Mark as done'), findsNothing);
    expect(find.text('Add file'), findsNothing);
    expect(find.text('Add a comment'), findsOneWidget);
  });

  testWidgets('their own task on a job of another worker', (tester) async {
    await phone(tester);
    await seedTasks(job(worker: 'w2'));
    await nameWorker('a', 'w1');
    await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job(worker: 'w2')), taskId: 'a')));
    await settle(tester);
    expect(find.text('Mark as done'), findsOneWidget);
  });

  testWidgets('the list says which tasks are theirs', (tester) async {
    await phone(tester);
    await seedTasks(job(worker: 'w2'));
    await nameWorker('a', 'w1');
    await tester.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(job(worker: 'w2')))))));
    await settle(tester);
    expect(find.text('Your task'), findsOneWidget);
  });

  testWidgets('a finished job: read only', (tester) async {
    await phone(tester);
    await seedTasks(job(status: 'Order Completed'));
    await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job(status: 'Order Completed')), taskId: 'a')));
    await settle(tester);
    expect(find.text('Mark as done'), findsNothing);
    expect(find.text('Add file'), findsNothing);
  });
}
