import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/task_detail_screen.dart';
import 'package:spideliprovider/ui/booking_list/task_form_screen.dart';
import 'package:spideliprovider/ui/booking_list/task_job_section.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';

/// What the provider does with a job over several days (client point 88).
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> booking({String unit = 'Hourly', String method = '', bool paid = true, String status = 'Order Accepted', bool usesTasks = false, Map<String, dynamic> extra = const {}}) => {
    'id': 'b1',
    'status': status,
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
    'quantity': 1,
    'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': unit, 'author': 'p1', if (usesTasks) 'tasksEnabled': true},
    'payment_method': method,
    'paymentStatus': paid,
    ...extra,
  };

  Map<String, dynamic> job({String status = 'Order Ongoing', double paid = 0}) => booking(status: status, extra: {TaskJob.hasTasks: true, TaskJob.taskPayment: TaskJob.payPerTask, TaskJob.tasksTotal: 300.0, TaskJob.tasksCount: 2, TaskJob.tasksDone: 1, TaskJob.tasksPaid: paid});

  Future<void> seedTasks(Map<String, dynamic> data) async {
    final ref = db.collection('provider_orders').doc('b1');
    await ref.set(data);
    await ref.collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', price: 100).toJson());
    await ref.collection(TaskJob.tasks).doc('b').set(const BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, status: BookingTask.done).toJson());
  }

  Widget host(Widget home) => ChangeNotifierProvider(
    create: (_) => DarkThemeProvider(),
    child: GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      builder: EasyLoading.init(),
      home: home,
    ),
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
    SharedPreferences.setMockInitialValues({});
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
  });

  Widget section(Map<String, dynamic> data) => host(Scaffold(body: SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(data)))));

  group('the section on the booking', () {
    testWidgets('a booking of a service without tasks shows nothing', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section(booking()));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Tasks'), findsNothing);
      expect(find.text('Add task'), findsNothing);
    });

    testWidgets('a booking of a task service shows it before any task, with the payment choice', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section(booking(usesTasks: true)));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Add task'), findsOneWidget);
      expect(find.text('0 of 0 tasks done'), findsOneWidget);
      expect(find.text('Pay at the end'), findsOneWidget);
      expect(find.text('Pay task by task'), findsOneWidget);
    });

    testWidgets('so does one placed before its service was switched on', (tester) async {
      await phone(tester);
      await db.collection('providers_services').doc('s1').set({'tasksEnabled': true});
      await tester.pumpWidget(section(booking()));
      await settle(tester);
      expect(find.text('Add task'), findsOneWidget);
    });

    testWidgets('the choice is saved on the booking', (tester) async {
      await phone(tester);
      await db.collection('provider_orders').doc('b1').set(booking(usesTasks: true));
      await tester.pumpWidget(section(booking(usesTasks: true)));
      await settle(tester);
      await tester.tap(find.text('Pay task by task'));
      await settle(tester);
      final Map<String, dynamic> stored = (await db.collection('provider_orders').doc('b1').get()).data()!;
      expect(stored[TaskJob.taskPayment], TaskJob.payPerTask);
      expect(stored[TaskJob.hasTasks], isTrue);
    });

    testWidgets('a task job shows its progress, totals and tasks, and takes more while it is on', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await tester.pumpWidget(section(job()));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('1 of 2 tasks done'), findsOneWidget);
      expect(find.textContaining('Tasks total:'), findsOneWidget);
      expect(find.text('Walls'), findsOneWidget);
      expect(find.text('Doors'), findsOneWidget);
      expect(find.text('Add task'), findsOneWidget);
      expect(find.text('Pay at the end'), findsOneWidget, reason: 'nothing paid yet, it can still change');
    });

    testWidgets('once a task is paid the choice is locked', (tester) async {
      await phone(tester);
      await seedTasks(job(paid: 200));
      await tester.pumpWidget(section(job(paid: 200)));
      await settle(tester);
      expect(find.text('The customer pays task by task'), findsOneWidget);
      expect(find.text('Pay at the end'), findsNothing);
    });

    testWidgets('each task names its worker', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'firstName': 'Sam', 'lastName': 'Painter'});
      await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').update({'workerId': 'w1'});
      await tester.pumpWidget(section(job()));
      await settle(tester);
      expect(find.text('Sam Painter'), findsOneWidget);
    });

    testWidgets('a finished booking shows its tasks read only', (tester) async {
      await phone(tester);
      await seedTasks(job(status: 'Order Completed'));
      await tester.pumpWidget(section(job(status: 'Order Completed')));
      await settle(tester);
      expect(find.text('Walls'), findsOneWidget);
      expect(find.text('Add task'), findsNothing);
      expect(find.text('Pay at the end'), findsNothing);
    });

    testWidgets('tasks can be added from when it is placed', (tester) async {
      await phone(tester);
      await tester.pumpWidget(section(booking(usesTasks: true, status: 'Order Placed')));
      await settle(tester);
      expect(find.text('Add task'), findsOneWidget);
    });
  });

  group('the form', () {
    testWidgets('it asks for the worker, not how the customer pays', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(TaskFormScreen(order: OnProviderOrderModel.fromJson(booking(usesTasks: true)))));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Worker'), findsOneWidget);
      expect(find.text('No worker yet'), findsOneWidget);
      expect(find.text('Pay at the end'), findsNothing);
      expect(find.text('Pay task by task'), findsNothing);
    });

    testWidgets('choosing a worker does not bring the keyboard back over Save', (tester) async {
      await phone(tester);
      MyAppState.currentUser = User(id: 'p1');
      addTearDown(() => MyAppState.currentUser = null);
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'providerId': 'p1', 'firstName': 'Sam', 'lastName': 'Painter'});
      await tester.pumpWidget(host(TaskFormScreen(order: OnProviderOrderModel.fromJson(booking(usesTasks: true)))));
      await settle(tester);
      await tester.tap(find.byType(TextField).first);
      await settle(tester);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.ensureVisible(find.text('No worker yet'));
      await tester.tap(find.text('No worker yet'));
      await settle(tester);
      await tester.tap(find.text('Sam Painter').last);
      await settle(tester);
      expect(find.text('Sam Painter'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('an edit keeps the task\'s worker, also before the list is read', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await tester.pumpWidget(host(TaskFormScreen(order: OnProviderOrderModel.fromJson(job()), task: const BookingTask(id: 'a', title: 'Walls', price: 100, workerId: 'w9'))));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect((await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').get()).data()!['workerId'], 'w9');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a task needs a title and a price', (tester) async {
      await phone(tester);
      await db.collection('provider_orders').doc('b1').set(booking());
      await tester.pumpWidget(host(TaskFormScreen(order: OnProviderOrderModel.fromJson(booking()))));
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.text('Please enter a title for the task.'), findsOneWidget);
      expect((await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).get()).docs, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });

  group('the task', () {
    testWidgets('while it is open: start, done, edit and remove', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'a')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Start task'), findsOneWidget);
      expect(find.text('Mark as done'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Add a comment'), findsOneWidget);
    });

    testWidgets('done: no more edits or status changes', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'b')));
      await settle(tester);
      expect(find.text('Start task'), findsNothing);
      expect(find.text('Mark as done'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Remove'), findsNothing);
      expect(find.text('Add file'), findsOneWidget, reason: 'photos of the finished work');
    });

    testWidgets('on a cancelled booking it can no longer be changed', (tester) async {
      await phone(tester);
      await seedTasks(job(status: 'Order Cancelled'));
      await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job(status: 'Order Cancelled')), taskId: 'a')));
      await settle(tester);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Remove'), findsNothing);
      expect(find.text('Mark as done'), findsNothing);
    });

    testWidgets('it can be changed and marked from when the booking is placed', (tester) async {
      await phone(tester);
      await seedTasks(job(status: 'Order Placed'));
      await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job(status: 'Order Placed')), taskId: 'a')));
      await settle(tester);
      expect(find.text('Mark as done'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
    });

    testWidgets('a paid task: no more edits', (tester) async {
      await phone(tester);
      await seedTasks(job());
      await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').update({'paid': true});
      await tester.pumpWidget(host(TaskDetailScreen(order: OnProviderOrderModel.fromJson(job()), taskId: 'a')));
      await settle(tester);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Remove'), findsNothing);
    });
  });
}
